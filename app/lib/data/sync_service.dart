import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:docuveil_engine/docuveil_engine.dart';
import 'package:docuveil_engine/relay.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'audit_rows.dart' show docTitle;
import 'pin_lock.dart' show MemoryPinStore, PinStore;
import 'reminders.dart';
import 'vault.dart';

/// Names one paper across devices, whatever the bytes of each copy: its type
/// plus its own number. Limitation: an edit to that number itself makes the
/// copy look like a different paper, so it is not reported by sync.
String paperKey(ExtractedDoc d) {
  for (final k in const ['id_number', 'policy_number', 'seat_number', 'name']) {
    final v = d.fields[k];
    if (v != null && v.trim().isNotEmpty) {
      return '${d.type.name}|${normalizeField(k, v)}';
    }
  }
  return '${d.type.name}|${d.id}';
}

class SyncResult {
  const SyncResult(this.pushed, this.alerts);

  final int pushed;
  final List<DivergenceAlert> alerts;
}

/// This device's link to the owner's other devices through the relay. Only
/// keyed fingerprints leave the device (see engine fingerprint.dart).
class SyncService {
  SyncService({PinStore? store, this.client})
    : _store = store ?? MemoryPinStore();

  static const _keySecret = 'docuveil_pairing';
  static const _keyDevice = 'docuveil_device_id';
  static const _keyRelay = 'docuveil_relay_url';
  static const _keyToken = 'docuveil_account_token';
  static const _keyEmail = 'docuveil_account_email';

  /// The app's instance; start-up replaces it with one on secure storage.
  static SyncService instance = SyncService();

  final PinStore _store;

  @visibleForTesting
  PinStore get storeForTest => _store;
  final http.Client? client;

  PairingSecret? secret;
  String deviceId = '';
  String relayUrl = '';
  int _since = 0;
  final Map<String, RemoteEntry> _seen = {};

  /// What was last sent for each paper, so unchanged papers are not resent.
  final Map<String, String> _pushed = {};

  /// Newest alerts, for the Alerts screen. Doc tag -> vault paper id is in
  /// [paperIds].
  final alerts = ValueNotifier<List<DivergenceAlert>>(const []);
  final paperIds = <String, String>{};

  bool get isPaired => secret != null;

  /// The account signed in on the relay (a hosted relay needs one).
  String? accountToken;
  final accountEmail = ValueNotifier<String?>(null);

  /// The relay said it needs an account and none is signed in (or the
  /// sign-in ended): the Devices screen asks the owner to sign in.
  final needsSignIn = ValueNotifier<bool>(false);

  Future<void> load() async {
    final code = await _store.read(_keySecret);
    secret = code == null || code.isEmpty ? null : PairingSecret.decode(code);
    relayUrl = await _store.read(_keyRelay) ?? '';
    accountToken = await _store.read(_keyToken);
    if (accountToken?.isEmpty ?? false) accountToken = null;
    final email = await _store.read(_keyEmail);
    accountEmail.value = email == null || email.isEmpty ? null : email;
    deviceId = await _store.read(_keyDevice) ?? '';
    if (deviceId.isEmpty) {
      // Random, so the relay does not learn a name like "Asha's phone".
      final r = Random.secure();
      deviceId =
          'dev-${List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join()}';
      await _store.write(_keyDevice, deviceId);
    }
  }

  /// The secret to show as a QR code, created the first time.
  Future<PairingSecret> secretOrCreate() async {
    final existing = secret;
    if (existing != null) return existing;
    final s = PairingSecret.generate();
    await _store.write(_keySecret, s.encode());
    return secret = s;
  }

  /// Text for the pairing QR code: the code, then the relay address when one
  /// is set, so the other device is ready to sync as soon as it scans.
  String pairingText() =>
      relayUrl.isEmpty ? secret!.encode() : '${secret!.encode()}|$relayUrl';

  /// Join the owner's other devices with a code from one of them (with or
  /// without a relay address after it). Throws [FormatException] for a
  /// damaged code.
  Future<void> join(String text) async {
    final parts = text.trim().split('|');
    final s = PairingSecret.decode(parts.first);
    await _store.write(_keySecret, s.encode());
    secret = s;
    _since = 0;
    _pushed.clear();
    _seen.clear();
    if (parts.length > 1 && parts[1].startsWith(RegExp('https?://'))) {
      await setRelayUrl(parts[1]);
    }
  }

  // --- automatic sync -------------------------------------------------------

  /// What the last automatic sync did, for the Devices screen.
  final status = ValueNotifier<String?>(null);
  Timer? _auto;
  bool _syncing = false;

  /// Sync now and then every [every], while the app is open, whenever this
  /// device is linked and has a relay address. Failures are shown, not thrown.
  void startAuto(
    List<VaultDoc> Function() docs, {
    Duration every = const Duration(seconds: 30),
  }) {
    _auto?.cancel();
    _auto = Timer.periodic(every, (_) => autoTick(docs()));
    autoTick(docs());
  }

  void stopAuto() {
    _auto?.cancel();
    _auto = null;
  }

  Future<void> autoTick(List<VaultDoc> docs) async {
    if (!isPaired || relayUrl.isEmpty || _syncing) return;
    // Waiting for the owner to sign in: no point asking the relay again.
    if (needsSignIn.value && accountToken == null) return;
    _syncing = true;
    try {
      final r = await syncNow(docs);
      await _notifyNew(r.alerts);
      final t = DateTime.now();
      final at =
          '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
      status.value = r.alerts.isEmpty
          ? 'Checked with your other devices at $at: they agree.'
          : 'Checked at $at: ${r.alerts.length} paper${r.alerts.length == 1 ? '' : 's'} differ.';
    } on RelayException catch (e) {
      if (e.statusCode == 401) {
        needsSignIn.value = true;
        status.value = 'Sign in to sync with your other devices.';
      } else if (e.statusCode == 403) {
        status.value = 'These devices are linked to another account. Sign in with that account.';
      } else {
        status.value = 'The relay refused the sync (${e.statusCode}).';
      }
    } catch (e) {
      status.value = 'Could not reach the relay at $relayUrl.';
    } finally {
      _syncing = false;
    }
  }

  /// Alerts already shown as a notification, so each is shown once.
  final _notified = <String>{};
  int _notifyId = 300000;

  /// A notification for each paper that newly differs on another device.
  /// Field names only, never values (it may show on a locked screen).
  Future<void> _notifyNew(List<DivergenceAlert> alerts) async {
    // Remembered across restarts, so the same difference is not announced
    // again every time the app starts.
    if (!_notifiedLoaded) {
      _notifiedLoaded = true;
      final saved = await Vault.readMeta('sync_notified');
      if (saved is List) _notified.addAll(saved.map((e) => '$e'));
    }
    var added = false;
    for (final a in alerts) {
      final key = '${a.docTag}|${a.changedFields.join(',')}';
      if (!_notified.add(key)) continue;
      added = true;
      final id = paperIds[a.docTag];
      final type = Vault.docs.value
          .where((v) => v.doc.id == id)
          .firstOrNull
          ?.doc
          .type;
      final title = type == null ? 'A paper' : 'Your ${docTitle(type)}';
      try {
        await Reminders.showNow(
          _notifyId++,
          'A copy differs on another device',
          '$title differs on another of your devices in: ${a.changedFields.map(fieldLabel).join(', ')}. Compare the two copies.',
        );
      } catch (e) {
        debugPrint('notification failed: $e');
      }
    }
    if (added) {
      // Newest 200 only, so the record stays small.
      final keep = _notified.toList();
      await Vault.saveMeta('sync_notified', keep.length > 200 ? keep.sublist(keep.length - 200) : keep);
    }
  }

  bool _notifiedLoaded = false;

  // --- account on the relay --------------------------------------------------

  Uri _accountUrl(String path) {
    final base = Uri.parse(relayUrl);
    return base.replace(path: '${base.path.replaceAll(RegExp(r'/$'), '')}/v1/account$path');
  }

  /// Whether the relay at [relayUrl] needs an account (it says so on /health).
  Future<bool> relayNeedsAccount() async {
    if (relayUrl.isEmpty) return false;
    final c = client ?? http.Client();
    try {
      final r = await c.get(Uri.parse(relayUrl).replace(path: '/health')).timeout(const Duration(seconds: 60));
      return r.statusCode == 200 && (jsonDecode(r.body) as Map)['login'] == true;
    } catch (_) {
      return false;
    } finally {
      if (client == null) c.close();
    }
  }

  /// Sign in, or with [create] make a new account. Returns null on success,
  /// else the relay's message for the owner.
  Future<String?> signIn(String email, String password, {bool create = false}) async {
    if (relayUrl.isEmpty) return 'Set the relay address first.';
    final c = client ?? http.Client();
    try {
      // A free hosted relay may be asleep: waking it takes up to a minute.
      final r = await c
          .post(
            _accountUrl(create ? '/register' : '/login'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({'email': email.trim(), 'password': password}),
          )
          .timeout(const Duration(seconds: 70));
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      if (r.statusCode != 200) {
        final d = body['detail'];
        return d is String ? d : 'Could not sign in (${r.statusCode}).';
      }
      accountToken = body['token'] as String;
      accountEmail.value = body['email'] as String;
      await _store.write(_keyToken, accountToken!);
      await _store.write(_keyEmail, accountEmail.value!);
      needsSignIn.value = false;
      return null;
    } catch (e) {
      return 'Could not reach the relay at $relayUrl.';
    } finally {
      if (client == null) c.close();
    }
  }

  Future<void> signOut() async {
    final token = accountToken;
    if (token != null && relayUrl.isNotEmpty) {
      final c = client ?? http.Client();
      try {
        await c
            .post(_accountUrl('/logout'), headers: {'authorization': 'Bearer $token'})
            .timeout(const Duration(seconds: 15));
      } catch (_) {
        // Signed out on this device either way.
      } finally {
        if (client == null) c.close();
      }
    }
    accountToken = null;
    accountEmail.value = null;
    await _store.write(_keyToken, '');
    await _store.write(_keyEmail, '');
  }

  /// Delete the account and everything its devices sent to the relay.
  /// Returns null on success, else a message.
  Future<String?> deleteAccount() async {
    final token = accountToken;
    if (token == null) return 'Not signed in.';
    final c = client ?? http.Client();
    try {
      final r = await c
          .delete(_accountUrl(''), headers: {'authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 70));
      if (r.statusCode != 200) return 'Could not delete the account (${r.statusCode}).';
      await signOut();
      return null;
    } catch (_) {
      return 'Could not reach the relay at $relayUrl.';
    } finally {
      if (client == null) c.close();
    }
  }

  /// This computer can run the relay (scripts/start-relay.ps1).
  static bool get canHostRelay =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// On the computer that runs the relay: when linked, make sure the relay
  /// runs and this device uses it, without the owner pressing anything.
  /// Starts scripts/start-relay.ps1 if the app runs from the project folder
  /// (the demo set-up) and no relay answers. Returns the address, or null.
  Future<String?> ensureLocalRelay() async {
    if (!canHostRelay || !isPaired) return null;
    final ip = await lanAddress();
    if (ip == null) return null;
    final url = 'http://$ip:8765';
    final usesOther = relayUrl.isNotEmpty && !relayUrl.contains(':8765');
    if (usesOther) return null; // the owner chose another relay
    if (!await relayAnswers(url)) {
      final script = _findRelayScript();
      if (script == null) return null;
      await Process.start('powershell', [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Minimized',
        '-File',
        script,
      ], mode: ProcessStartMode.detached);
      for (var i = 0; i < 30 && !await relayAnswers(url); i++) {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      if (!await relayAnswers(url)) return null;
    }
    if (relayUrl != url) await setRelayUrl(url);
    return url;
  }

  static String? _findRelayScript() {
    var dir = File(Platform.resolvedExecutable).parent;
    for (var i = 0; i < 8; i++) {
      final f = File(
        '${dir.path}${Platform.pathSeparator}scripts${Platform.pathSeparator}start-relay.ps1',
      );
      if (f.existsSync()) return f.path;
      if (dir.parent.path == dir.path) break;
      dir = dir.parent;
    }
    return null;
  }

  /// This computer's address on the local network, for using it as the relay.
  static Future<String?> lanAddress() async {
    final all = await NetworkInterface.list(type: InternetAddressType.IPv4);
    String? fallback;
    for (final i in all) {
      for (final a in i.addresses) {
        final ip = a.address;
        if (a.isLoopback || ip.startsWith('169.254.')) continue;
        if (ip.startsWith('192.168.') ||
            ip.startsWith('10.') ||
            RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip)) {
          return ip;
        }
        fallback ??= ip;
      }
    }
    return fallback;
  }

  /// True if a relay answers at [url].
  Future<bool> relayAnswers(String url) async {
    try {
      final c = client ?? http.Client();
      final r = await c
          .get(Uri.parse(url).replace(path: '/health'))
          .timeout(const Duration(seconds: 4));
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Unlink this device (part of erasing the vault).
  Future<void> forget() async {
    await _store.write(_keySecret, '');
    secret = null;
    _since = 0;
    _pushed.clear();
    _seen.clear();
    alerts.value = const [];
  }

  Future<void> setRelayUrl(String url) async {
    relayUrl = url.trim();
    await _store.write(_keyRelay, relayUrl);
  }

  /// Send this device's fingerprints, fetch the others', and compare.
  Future<SyncResult> syncNow(List<VaultDoc> docs) async {
    final s = secret;
    if (s == null) throw StateError('This device is not paired yet.');
    if (relayUrl.isEmpty) throw StateError('No relay address set.');
    final relay = RelayClient(Uri.parse(relayUrl), s, deviceId, client: client, authToken: accountToken);
    final local = <String, FingerprintSet>{};
    final fields = <String>{};
    final docOf = <String, VaultDoc>{};
    var pushed = 0;
    try {
      for (final v in docs.where((d) => !d.isDemo)) {
        final fp = fingerprint(
          s.key,
          ExtractedDoc(
            id: paperKey(v.doc),
            type: v.doc.type,
            fields: v.doc.fields,
          ),
        );
        local[fp.docTag] = fp;
        docOf[fp.docTag] = v;
        paperIds[fp.docTag] = v.doc.id;
        fields
          ..addAll(v.doc.fields.keys)
          ..addAll(expectedFields[v.doc.type] ?? const []);
        // Send a paper only when its fingerprint changed since the last time,
        // instead of every paper every 30 seconds.
        final sent = jsonEncode(fp.toJson());
        if (_pushed[fp.docTag] != sent) {
          await relay.push(fp);
          _pushed[fp.docTag] = sent;
          pushed++;
        }
      }
      for (final e in await relay.pull(since: _since)) {
        _since = max(_since, e.seq);
        _seen['${e.deviceId}|${e.fingerprint.docTag}'] = e;
      }
    } finally {
      if (client == null) relay.close();
    }
    final found = detectDivergence(
      s.key,
      local: local,
      remote: _seen.values,
      knownFields: fields,
      availability: (tag) => const AvailabilityInput(copies: 2),
    );
    alerts.value = found;
    return SyncResult(pushed, found);
  }
}

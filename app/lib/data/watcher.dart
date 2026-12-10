import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' as hash;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'auto_intake.dart' show StorageAccess;
import 'folder_events.dart';
import 'intake.dart';
import 'ocr_service.dart';
import 'profile.dart';
import 'vault.dart';

/// A file the watcher could not find where it was added from.
class MissingFile {
  const MissingFile(this.doc, this.path);

  final VaultDoc doc;
  final String path;
}

/// Re-checks the files papers were added from: on desktop, and on Android
/// for files found in Download/Documents once "All files access" is allowed
/// (a file picked by hand is only a temporary copy there). Runs at start-up,
/// every [interval] while the app is open, and when a watched folder changes.
/// It does not run while the app is closed.
class Watcher {
  Watcher._();

  static const interval = Duration(minutes: 15);

  static final ValueNotifier<List<MissingFile>> missing = ValueNotifier(const []);
  static final ValueNotifier<DateTime?> lastCheck = ValueNotifier(null);

  /// Files checked in the last run, and new copies it recorded.
  static int lastChecked = 0;
  static int lastChanged = 0;

  static Timer? _timer;
  static final _subs = <StreamSubscription<FileSystemEvent>>[];
  static Timer? _debounce;
  static bool _running = false;

  /// Size and times of each file when it last matched its saved hash. A file
  /// that still has them is not read again on the quick checks; every
  /// [fullEvery]th run (and the first for each file) reads and hashes all of
  /// them, so an edit that kept size and times is still found.
  static final _verified = <String, String>{};
  static int _runs = 0;
  static const fullEvery = 4;

  static String? _statKey(File f) {
    try {
      final st = f.statSync();
      return '${st.size}|${st.modified.microsecondsSinceEpoch}|${st.changed.microsecondsSinceEpoch}';
    } catch (_) {
      return null;
    }
  }

  static bool get supported =>
      !kIsWeb &&
      (const {
            TargetPlatform.windows,
            TargetPlatform.linux,
            TargetPlatform.macOS,
          }.contains(defaultTargetPlatform) ||
          (defaultTargetPlatform == TargetPlatform.android && StorageAccess.granted));

  /// The newest record for each watched file, so a file already re-checked
  /// is compared from its latest version and not reported twice.
  static Map<String, VaultDoc> watched() {
    final latest = <String, VaultDoc>{};
    for (final v in Vault.docs.value) {
      final path = v.sourcePath;
      if (path == null || v.sha256 == null || v.isDemo) continue;
      final key = p.normalize(path).toLowerCase();
      final cur = latest[key];
      final t = v.addedAt ?? DateTime(0);
      if (cur == null || t.isAfter(cur.addedAt ?? DateTime(0))) latest[key] = v;
    }
    return latest;
  }

  /// Check every watched file once. Returns how many changed.
  static Future<int> checkNow({OcrEngine? ocr, bool full = false}) async {
    if (_running || Vault.unreadable) return 0;
    _running = true;
    final readAll = full || _runs++ % fullEvery == 0;
    final engine = ocr ?? OcrEngine.forPlatform();
    final gone = <MissingFile>[];
    var changed = 0, checked = 0;
    try {
      for (final v in watched().values) {
        final file = File(v.sourcePath!);
        if (!file.existsSync()) {
          gone.add(MissingFile(v, v.sourcePath!));
          continue;
        }
        checked++;
        final stat = _statKey(file);
        if (!readAll && stat != null && _verified[v.sourcePath!] == '${v.sha256}|$stat') continue;
        final bytes = await file.readAsBytes();
        // Hashing a big file would freeze the screen on this isolate.
        final sha = await Isolate.run(() => hash.sha256.convert(bytes).toString());
        if (sha == v.sha256) {
          if (stat != null) _verified[v.sourcePath!] = '${v.sha256}|$stat';
          continue;
        }
        // Changed on disk: read it again and keep it as a copy of the
        // original, so it is compared field by field like any other copy.
        final originalId = v.copyOf ?? v.doc.id;
        final name = p.basename(file.path);
        final ext = p.extension(name).replaceFirst('.', '').toLowerCase();
        final draft = await Intake.readBytes(v.doc.type, name, ext, bytes, engine);
        draft
          ..copyOf = originalId
          ..sourcePath = file.path;
        await Intake.save(draft, location: Profile.deviceName);
        changed++;
      }
    } finally {
      missing.value = gone;
      lastChecked = checked;
      lastChanged = changed;
      lastCheck.value = DateTime.now();
      _running = false;
    }
    return changed;
  }

  /// Start checking: now, on a timer, and when a watched folder changes.
  static Future<void> start() async {
    if (!supported) return;
    stop();
    await checkNow();
    _timer = Timer.periodic(interval, (_) => checkNow());
    _watchFolders();
  }

  /// Watch again after papers were added from new folders.
  static void refreshFolders() {
    if (supported && _timer != null) _watchFolders();
  }

  static void _watchFolders() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    final folders = {for (final v in watched().values) p.dirname(v.sourcePath!)};
    for (final dir in folders) {
      if (!Directory(dir).existsSync()) continue;
      _subs.add(
        FolderEvents.of(Directory(dir)).listen((_) {
          // Saving a file fires several events; check once they settle.
          _debounce?.cancel();
          _debounce = Timer(const Duration(seconds: 2), checkNow);
        }),
      );
    }
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    _debounce?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
  }
}

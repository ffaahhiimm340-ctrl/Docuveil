import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' as hash;
import 'package:docuveil_engine/docuveil_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'audit_rows.dart' show docTitle;
import 'folder_activity.dart';
import 'folder_events.dart';
import 'intake.dart';
import 'ocr_service.dart';
import 'profile.dart';
import 'reminders.dart';
import 'safety_center.dart';
import 'vault.dart';

/// What the app did with one new file it found.
class FoundFile {
  const FoundFile({
    required this.at,
    required this.name,
    required this.path,
    required this.outcome,
    this.bad = false,
    this.paperId,
  });

  final DateTime at;
  final String name;
  final String path;

  /// One sentence for the owner, e.g. "Filed as a new PAN-style card".
  final String outcome;

  /// Needs the owner's attention (tampering, hidden code).
  final bool bad;

  /// The paper it was filed as, to open it.
  final String? paperId;

  Map<String, Object?> toJson() => {
    'at': at.toIso8601String(),
    'name': name,
    'path': path,
    'outcome': outcome,
    'bad': bad,
    'paper': paperId,
  };

  static FoundFile fromJson(Map<String, Object?> j) => FoundFile(
    at: DateTime.parse(j['at'] as String),
    name: j['name'] as String,
    path: j['path'] as String,
    outcome: j['outcome'] as String,
    bad: j['bad'] == true,
    paperId: j['paper'] as String?,
  );
}

/// On Android, reading Downloads and Documents needs "All files access",
/// which only the owner can switch on in system settings.
class StorageAccess {
  StorageAccess._();

  static const _channel = MethodChannel('docuveil/storage');
  static bool granted = false;

  static bool get needed => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<bool> check() async {
    if (!needed) return granted = true;
    try {
      return granted = await _channel.invokeMethod<bool>('granted') ?? false;
    } catch (_) {
      return granted = false;
    }
  }

  /// Opens the system page where the owner allows it.
  static Future<void> request() async {
    if (needed) await _channel.invokeMethod('request');
  }
}

/// Finds files that appear in the owner's usual folders (downloaded, saved,
/// scanned) and checks each one without being asked: a safety scan for every
/// file; for one of the owner's paper types, it is read, its type worked out,
/// and it is filed as a new paper or as a copy of one already kept (compared
/// field by field). The owner is told by a notification and in the list.
///
/// Only files that appear after this was switched on are handled, so the
/// owner's whole Documents folder is not read on the first start. Only the
/// top level of each folder, not sub-folders. While the app is open.
class AutoIntake {
  AutoIntake._();

  static const _keyPrefs = 'auto_intake';
  static const _keyLog = 'auto_intake_log';
  static const maxBytes = 25 * 1024 * 1024;
  static const interval = Duration(minutes: 5);

  /// Office and other files that get only the safety scan.
  static const scanOnly = {'doc', 'docx', 'docm', 'xls', 'xlsx', 'xlsm', 'ppt', 'pptx', 'pptm', 'rtf'};

  static bool enabled = true;

  /// Files changed before this time are left alone.
  static DateTime? since;

  static final ValueNotifier<List<FoundFile>> found = ValueNotifier(const []);

  /// Path -> SHA-256 of files already handled.
  static final Map<String, String> _seen = {};

  /// Size and times of each file when it was last read, so a file that has
  /// not changed is not read and hashed again on every check. Kept in memory:
  /// each file is read once per run of the app, then only when it changes.
  static final Map<String, String> _statSeen = {};

  /// While a scan runs: files done and files to do, for a progress bar.
  /// Null when no scan is running.
  static final ValueNotifier<(int, int)?> progress = ValueNotifier(null);
  static final _subs = <StreamSubscription<FileSystemEvent>>[];
  static final Map<String, Timer> _waiting = {};
  static Timer? _timer;
  static Future<void> _queue = Future.value();
  static int _notifyId = 200000;

  static bool get supported =>
      !kIsWeb &&
      const {TargetPlatform.windows, TargetPlatform.android}.contains(defaultTargetPlatform);

  /// Folders to watch instead of the owner's, in tests.
  @visibleForTesting
  static List<Directory>? testFolders;

  /// The folders watched for new files.
  static List<Directory> folders() {
    if (testFolders != null) return testFolders!;
    if (defaultTargetPlatform == TargetPlatform.android) {
      if (!StorageAccess.granted) return const [];
      // Harmful files don't only come through Download: also the folders
      // chat apps save received files to (readable with All files access;
      // Android/data stays closed to every app).
      const root = '/storage/emulated/0';
      return [
        for (final d in [
          '$root/Download',
          '$root/Documents',
          '$root/Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Documents',
          '$root/Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Images',
          '$root/Android/media/com.whatsapp.w4b/WhatsApp Business/Media/WhatsApp Business Documents',
          '$root/Android/media/com.whatsapp.w4b/WhatsApp Business/Media/WhatsApp Business Images',
          '$root/Android/media/org.telegram.messenger/Telegram/Telegram Documents',
          '$root/Android/media/org.telegram.messenger/Telegram/Telegram Images',
          '$root/Telegram/Telegram Documents',
          '$root/Telegram/Telegram Images',
          '$root/Pictures',
          '$root/DCIM/Camera',
        ])
          if (Directory(d).existsSync()) Directory(d),
      ];
    }
    final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
    if (home == null) return const [];
    final out = <Directory>[];
    for (final name in ['Downloads', 'Documents', 'Desktop', 'OneDrive/Documents', 'OneDrive/Desktop']) {
      final d = Directory(p.join(home, name));
      if (d.existsSync()) out.add(d);
    }
    return out;
  }

  /// [root] and the folders inside it (not hidden ones like WhatsApp's
  /// .Statuses), at most [maxDepth] levels down and [maxFolders] in all.
  static List<Directory> subfolders(Directory root, {int maxDepth = 3, int maxFolders = 60}) {
    final out = <Directory>[root];
    var level = [root];
    for (var depth = 0; depth < maxDepth && out.length < maxFolders; depth++) {
      final next = <Directory>[];
      for (final d in level) {
        try {
          for (final e in d.listSync(followLinks: false).whereType<Directory>()) {
            if (p.basename(e.path).startsWith('.')) continue;
            next.add(e);
            if (out.length + next.length >= maxFolders) break;
          }
        } catch (_) {}
        if (out.length + next.length >= maxFolders) break;
      }
      out.addAll(next);
      level = next;
    }
    return out;
  }

  static Future<void> load() async {
    final prefs = await Vault.readMeta(_keyPrefs);
    if (prefs is Map) {
      enabled = prefs['enabled'] != false;
      final s = prefs['since'];
      since = s is String ? DateTime.tryParse(s) : null;
      final seen = prefs['seen'];
      if (seen is Map) _seen.addAll(seen.map((k, v) => MapEntry('$k', '$v')));
    }
    final log = await Vault.readMeta(_keyLog);
    if (log is List) {
      found.value = [
        for (final j in log)
          if (j is Map) FoundFile.fromJson(Map<String, Object?>.from(j)),
      ];
    }
  }

  static Future<void> _save() async {
    // Keep the newest entries only, so the record stays small.
    final seen = _seen.entries.toList();
    if (seen.length > 3000) {
      _seen
        ..clear()
        ..addEntries(seen.sublist(seen.length - 3000));
    }
    await Vault.saveMeta(_keyPrefs, {
      'enabled': enabled,
      'since': since?.toIso8601String(),
      'seen': _seen,
    });
    await Vault.saveMeta(_keyLog, [for (final f in found.value.take(100)) f.toJson()]);
  }

  static Future<void> setEnabled(bool on) async {
    enabled = on;
    if (on) {
      since ??= DateTime.now();
      await start();
    } else {
      stop();
    }
    await _save();
  }

  /// Start watching (when switched on): check what appeared while the app
  /// was closed, then on every folder change and every [interval].
  static Future<void> start() async {
    if (!supported || !enabled || Vault.unreadable) return;
    await StorageAccess.check();
    stop();
    if (since == null) {
      since = DateTime.now();
      await _save();
    }
    unawaited(scanNow());
    _timer = Timer.periodic(interval, (_) => scanNow());
    for (final dir in [for (final f in folders()) ...subfolders(f)]) {
      _subs.add(
        FolderEvents.of(dir).listen((e) {
          if (e.type == FileSystemEvent.delete) return;
          final path = e is FileSystemMoveEvent ? (e.destination ?? e.path) : e.path;
          // Downloads and saves write in pieces: wait until the file settles.
          _waiting[path]?.cancel();
          _waiting[path] = Timer(const Duration(seconds: 3), () {
            _waiting.remove(path);
            _enqueue(File(path));
          });
        }, onError: (_) {}),
      );
    }
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    for (final t in _waiting.values) {
      t.cancel();
    }
    _waiting.clear();
  }

  /// Check every new file in the folders. With [existing], also files from
  /// before watching started (the owner asked for it).
  static Future<int> scanNow({bool existing = false}) async {
    var handled = 0, filed = 0, bad = 0;
    _quiet = existing;
    try {
      // List first, so the progress bar knows how many files there are.
      final todo = <File>[];
      for (final dir in [for (final f in folders()) ...subfolders(f)]) {
        try {
          todo.addAll(dir.listSync().whereType<File>().where((f) => wanted(f.path)));
        } catch (_) {
          continue;
        }
      }
      var done = 0;
      progress.value = (0, todo.length);
      for (final f in todo) {
        final r = await _enqueue(f, existing: existing);
        progress.value = (++done, todo.length);
        if (r != null) {
          handled++;
          if (r.paperId != null) filed++;
          if (r.bad) bad++;
        }
        // Let the screen draw between files.
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
    } finally {
      _quiet = false;
      progress.value = null;
    }
    if (existing && handled > 0) {
      await _notify(
        'Files checked',
        '$handled checked, $filed paper${filed == 1 ? '' : 's'} filed${bad == 0 ? '' : ', $bad need${bad == 1 ? 's' : ''} your attention'}.',
      );
    }
    return handled;
  }

  /// No notification per file (a summary is shown instead).
  static bool _quiet = false;

  static Future<FoundFile?> _enqueue(File f, {bool existing = false}) {
    final done = _queue.then((_) => handle(f, existing: existing));
    _queue = done.then((_) {}, onError: (_) {});
    return done;
  }

  /// True for files this looks at: right kind, settled, not the app's own.
  static bool wanted(String path) {
    final name = p.basename(path).toLowerCase();
    if (name.startsWith('.') || name.startsWith('~\$')) return false;
    final ext = p.extension(name).replaceFirst('.', '');
    return Intake.readable.contains(ext) || scanOnly.contains(ext);
  }

  /// Check one file. Returns what was done, or null when it was skipped
  /// (not a kind of file we read, already handled, older than [since]).
  static Future<FoundFile?> handle(File file, {bool existing = false, OcrEngine? ocr}) async {
    if (!enabled || Vault.unreadable || !wanted(file.path)) return null;
    final FileStat stat;
    try {
      stat = file.statSync();
    } catch (_) {
      return null;
    }
    if (stat.type != FileSystemEntityType.file || stat.size == 0 || stat.size > maxBytes) return null;
    // A copied file keeps its old modified time; on Windows `changed` is when
    // the file was created here, so take whichever is later.
    final arrived = stat.changed.isAfter(stat.modified) ? stat.changed : stat.modified;
    if (!existing && since != null && arrived.isBefore(since!)) return null;

    final path = file.path;
    final key = p.normalize(path).toLowerCase();
    // A file a paper was added from belongs to the watcher.
    if (Vault.docs.value.any((v) => v.sourcePath != null && p.normalize(v.sourcePath!).toLowerCase() == key)) {
      return null;
    }
    // Same size and times as when it was last read and handled: nothing new.
    final statKey = '${stat.size}|${stat.modified.microsecondsSinceEpoch}|${stat.changed.microsecondsSinceEpoch}';
    if (_seen.containsKey(key) && _statSeen[key] == statKey) return null;
    // Folder activity (Android): files that arrived, also while the app was closed.
    unawaited(FolderActivity.recordFound(path, arrived));
    final Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (_) {
      return null; // still being written, or locked: the next event retries
    }
    final sha = await Isolate.run(() => hash.sha256.convert(bytes).toString());
    _statSeen[key] = statKey;
    if (_seen[key] == sha) return null;
    _seen[key] = sha;
    if (Vault.docs.value.any((v) => v.sha256 == sha)) {
      await _save();
      return null; // the very same file is already kept
    }

    final name = p.basename(path);
    final ext = p.extension(name).replaceFirst('.', '').toLowerCase();
    // A password-protected or damaged PDF throws here. It must not stop the
    // whole scan: the file is still safety-checked and listed as unreadable.
    var unreadable = false;
    FileText text = const FileText('');
    if (Intake.readable.contains(ext)) {
      try {
        text = await Intake.readText(ext, bytes, ocr ?? OcrEngine.forPlatform(), maxPages: 4);
      } catch (e) {
        debugPrint('Could not read $name: $e');
        unreadable = true;
      }
    }
    final safety = await SafetyLog.checkInBackground(name, path, bytes, text.text);

    FoundFile result;
    final guess = detectType(text.text);
    if (guess.confident && guess.type != DocType.passport) {
      result = await _file(guess.type!, name, path, bytes, text);
    } else {
      result = FoundFile(
        at: DateTime.now(),
        name: name,
        path: path,
        outcome: safety.scripts.isEmpty
            ? (unreadable
                  ? 'Could not be read (password-protected or damaged), so it was not filed. Nothing unsafe found.'
                  : 'Checked: not one of your paper types, nothing unsafe found.')
            : '',
      );
    }
    if (safety.scripts.isNotEmpty) {
      final what = safety.scripts.map((s) => s.what).join('; ');
      result = FoundFile(
        at: result.at,
        name: name,
        path: path,
        outcome: [
          'Contains hidden code ($what). Do not open it unless you trust the sender.',
          if (result.outcome.isNotEmpty) result.outcome,
        ].join(' '),
        bad: true,
        paperId: result.paperId,
      );
      await _notify('A new file contains hidden code', '$name: do not open it unless you trust the sender.');
    }
    found.value = [result, ...found.value];
    await _save();
    return result;
  }

  /// File a paper: as a copy of the original with the same document number,
  /// else as a new original. Values are kept out of notifications, which
  /// can show on a locked screen.
  static Future<FoundFile> _file(DocType type, String name, String path, Uint8List bytes, FileText text) async {
    final draft = Intake.draftFor(type, name, bytes, text)..sourcePath = path;
    final original = Intake.likelyOriginal(draft);
    final title = docTitle(type);
    if (original == null) {
      draft.copyOf = null;
      final saved = await Intake.save(draft, location: Profile.deviceName);
      final unread = draft.unread.map(fieldLabel).join(', ');
      await _notify('New paper filed', 'A $title was found in ${p.basename(p.dirname(path))} and filed.');
      return FoundFile(
        at: DateTime.now(),
        name: name,
        path: path,
        paperId: saved.doc.id,
        outcome: [
          'Filed as a new $title.',
          if (draft.fromScan) 'Read from a scan: check its details once.',
          if (unread.isNotEmpty) 'Could not read: $unread.',
        ].join(' '),
      );
    }
    draft.copyOf = original.doc.id;
    final report = Intake.compareWith(original, draft);
    final saved = await Intake.save(draft, location: Profile.deviceName);
    final fields = report.changes.map((c) => fieldLabel(c.field)).join(', ');
    final (outcome, bad) = switch (report.verdict) {
      Verdict.harmless || Verdict.unchanged => ('Filed as a copy of your $title. It matches your original.', false),
      Verdict.review => ('Filed as a copy of your $title. Some details may differ ($fields): please compare.', false),
      Verdict.tampered => ('Filed as a copy of your $title. $fields changed: this looks like tampering.', true),
    };
    await _notify(
      switch (report.verdict) {
        Verdict.harmless || Verdict.unchanged => 'Copy checked: matches',
        Verdict.review => 'Copy checked: please compare',
        Verdict.tampered => 'Copy checked: looks tampered',
      },
      'A copy of your $title was found. ${{Verdict.harmless, Verdict.unchanged}.contains(report.verdict) ? 'It matches your original.' : 'Changed: $fields.'}',
    );
    return FoundFile(at: DateTime.now(), name: name, path: path, paperId: saved.doc.id, outcome: outcome, bad: bad);
  }

  static Future<void> _notify(String title, String body) async {
    if (_quiet && title != 'Files checked') return;
    try {
      await Reminders.showNow(_notifyId++, title, body);
    } catch (e) {
      debugPrint('notification failed: $e');
    }
  }
}

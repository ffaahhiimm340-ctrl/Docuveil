import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'auto_intake.dart';
import 'folder_events.dart';
import 'lockdown.dart';
import 'vault.dart';

/// One use of one file by one program.
class FileUse {
  FileUse({
    required this.at,
    required this.path,
    required this.action,
    this.app = '',
    this.held,
    this.written = 0,
    this.likely = false,
  });

  /// When it started.
  final DateTime at;
  final String path;

  /// used, wrote, created, deleted, renamed (Windows); added, changed,
  /// deleted, moved (Android, where the program is only "likely").
  final String action;

  /// Program path (Windows) or package name (Android); empty when unknown.
  String app;

  /// How long the file was kept open (Windows only).
  final Duration? held;
  final int written;

  /// [app] is a guess from what was on screen at the time (Android).
  bool likely;

  Map<String, Object?> toJson() => {
        't': at.millisecondsSinceEpoch,
        'p': path,
        'a': action,
        if (app.isNotEmpty) 'app': app,
        if (held != null) 'h': held!.inMilliseconds,
        if (written > 0) 'w': written,
        if (likely) 'l': 1,
      };

  static FileUse fromJson(Map<String, Object?> j) => FileUse(
        at: DateTime.fromMillisecondsSinceEpoch((j['t'] as num).toInt()),
        path: j['p'] as String,
        action: j['a'] as String,
        app: (j['app'] as String?) ?? '',
        held: j['h'] == null ? null : Duration(milliseconds: (j['h'] as num).toInt()),
        written: (j['w'] as num?)?.toInt() ?? 0,
        likely: j['l'] == 1,
      );
}

/// A file a program has open right now (Windows).
class OpenNow {
  OpenNow(this.app, this.path, this.since);
  final String app;
  final String path;
  final DateTime since;
}

/// One program's use of one folder.
class AppUse {
  AppUse(this.app);
  final String app;
  int uses = 0;
  int writes = 0;
  int deletes = 0;
  Duration held = Duration.zero;
  DateTime? first;
  DateTime? last;
  bool inUseNow = false;
  bool likely = false;
  final files = <String>{};

  String get name => FolderActivity.appName(app);
}

/// What happened in one folder over a period.
class FolderSummary {
  FolderSummary(this.folder);
  final String folder;
  final List<FileUse> uses = [];
  final Map<String, AppUse> apps = {};
  final List<OpenNow> openNow = [];
  DateTime? last;

  /// Uses per hour of day (0..23), for the chart.
  final hours = List<int>.filled(24, 0);

  List<AppUse> get byApp => apps.values.toList()
    ..sort((a, b) => (b.inUseNow ? 1 : 0) - (a.inUseNow ? 1 : 0) != 0
        ? (b.inUseNow ? 1 : 0) - (a.inUseNow ? 1 : 0)
        : b.uses.compareTo(a.uses));

  String get name => p.basename(folder);
}

/// "Folder activity": which programs used which files in the owner's
/// folders, when, how long, and whether they still have them open.
///
/// Windows: an admin helper (windows/trace_helper) reads the system's file
/// activity log and writes what it saw; it is set up once (one admin prompt)
/// as a scheduled task and started with the app.
/// Android: no app may see which other app opened a file, so we record what
/// happened in each folder and match it to the app on screen at that moment
/// (Usage access), shown as "likely".
class FolderActivity {
  static const _keyPrefs = 'folder_activity_prefs';
  static const _keyLog = 'folder_activity_log';
  static const _task = 'DocuveilFileActivity';
  static const maxEvents = 6000;
  static const keepFor = Duration(days: 14);

  static final enabled = ValueNotifier<bool>(false);
  static final events = ValueNotifier<List<FileUse>>(const []);
  static final openNow = ValueNotifier<List<OpenNow>>(const []);

  /// A problem the owner should see (helper not running, access missing).
  static final problem = ValueNotifier<String?>(null);

  /// Windows: the helper is not (fully) set up yet, so it would not start
  /// after a restart; the screen offers "Finish setup" (one admin prompt).
  static final needsSetup = ValueNotifier<bool>(false);

  static Timer? _timer;
  static final _subs = <StreamSubscription<FileSystemEvent>>[];
  static final Map<String, DateTime> _recent = {};
  static bool _dirty = false;
  static const _usage = MethodChannel('docuveil/usage');

  static bool get supported =>
      !kIsWeb && const {TargetPlatform.windows, TargetPlatform.android}.contains(defaultTargetPlatform);
  static bool get _windows => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  // --- folders ------------------------------------------------------------

  /// The folders followed: the automatic-check folders plus the folders
  /// the owner's papers came from.
  static List<String> folders() {
    final out = <String>{};
    for (final d in AutoIntake.folders()) {
      out.add(p.normalize(d.path));
    }
    for (final v in Vault.docs.value) {
      final s = v.sourcePath;
      if (s != null && !v.isDemo) out.add(p.normalize(p.dirname(s)));
    }
    // A folder inside another followed folder is covered by it.
    final list = out.toList()..sort((a, b) => a.length.compareTo(b.length));
    final kept = <String>[];
    for (final f in list) {
      final lf = f.toLowerCase();
      if (!kept.any((k) => lf.startsWith('${k.toLowerCase()}${p.separator}'))) kept.add(f);
    }
    return kept;
  }

  static String? folderOf(String path) {
    final lp = path.toLowerCase();
    String? best;
    for (final f in folders()) {
      final lf = f.toLowerCase();
      if (lp.startsWith('$lf${p.separator}') && (best == null || f.length > best.length)) best = f;
    }
    return best;
  }

  // --- start and stop -----------------------------------------------------

  static Future<void> load() async {
    final prefs = await Vault.readMeta(_keyPrefs);
    if (prefs is Map) enabled.value = prefs['enabled'] == true;
    final log = await Vault.readMeta(_keyLog);
    if (log is List) {
      events.value = [
        for (final j in log)
          if (j is Map) FileUse.fromJson(Map<String, Object?>.from(j)),
      ];
    }
  }

  static Future<void> _savePrefs() => Vault.saveMeta(_keyPrefs, {'enabled': enabled.value});

  static Future<void> _saveLog() async {
    if (!_dirty) return;
    _dirty = false;
    await Vault.saveMeta(_keyLog, [for (final e in events.value) e.toJson()]);
  }

  /// After the vault opens.
  static Future<void> start() async {
    if (!supported || !enabled.value || Vault.unreadable) return;
    stop();
    if (_windows) {
      await _startHelper();
      _timer = Timer.periodic(const Duration(seconds: 3), (_) => collect());
    } else {
      if (!await StorageAccess.check()) {
        problem.value = 'Docuveil cannot see your folders: allow "All files access" for it in the phone settings, then reopen Docuveil.';
        return;
      }
      problem.value = null;
      _watchAndroid();
      _timer = Timer.periodic(const Duration(seconds: 30), (_) => _saveLog());
    }
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
  }

  /// Switch on. On Windows this asks once for administrator rights.
  static Future<String?> enable() async {
    if (_windows) {
      // Set up once; later switch-ons need no admin prompt. A task from
      // before it also started at sign-in is set up again.
      final setUp = await _taskSetUp();
      if (!setUp) {
        final err = await _installTask();
        if (err != null) return err;
      }
    } else {
      // Without All files access Android hides the folders' files, so
      // nothing could be recorded. One settings page at a time.
      if (!await StorageAccess.check()) {
        await StorageAccess.request();
        return 'Allow "All files access" for Docuveil, come back, and tap Switch on again.';
      }
      final ok = await hasUsageAccess();
      if (!ok) await requestUsageAccess();
    }
    enabled.value = true;
    await _savePrefs();
    await start();
    return null;
  }

  static Future<void> disable() async {
    enabled.value = false;
    await _savePrefs();
    stop();
    if (_windows) {
      try {
        final dir = await _dir();
        await File(p.join(dir.path, 'trace-stop')).writeAsString('stop');
      } catch (_) {}
    }
    openNow.value = const [];
    await _saveLog();
  }

  static Future<void> clear() async {
    events.value = const [];
    _dirty = true;
    await _saveLog();
  }

  // --- Windows helper -----------------------------------------------------

  static Future<Directory> _dir() async {
    final d = Directory(p.join((await getApplicationSupportDirectory()).path, 'activity'));
    await d.create(recursive: true);
    return d;
  }

  static String get _helperExe => p.join(p.dirname(Platform.resolvedExecutable), 'docuveil_trace.exe');

  static String _ps(String s) => "'${s.replaceAll("'", "''")}'";

  /// Registers the helper as a scheduled task that runs with administrator
  /// rights: one admin prompt now, none when the app starts later.
  static Future<String?> _installTask() async {
    if (!File(_helperExe).existsSync()) return 'The activity helper is missing next to Docuveil.';
    final dir = await _dir();
    await _writeConfig(dir);
    final script = File(p.join(dir.path, 'install-task.ps1'));
    await script.writeAsString('''
\$ErrorActionPreference = 'Stop'
\$log = ${_ps(p.join(dir.path, 'install-log.txt'))}
trap { "failed: \$_" | Out-File -Encoding utf8 -Append \$log; exit 1 }
"started \$(Get-Date)" | Out-File -Encoding utf8 \$log
\$user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
\$a = New-ScheduledTaskAction -Execute ${_ps(_helperExe)} -Argument ${_ps('"${dir.path}"')}
\$p = New-ScheduledTaskPrincipal -UserId \$user -LogonType Interactive -RunLevel Highest
\$s = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit 0 -MultipleInstances IgnoreNew
\$t = New-ScheduledTaskTrigger -AtLogOn -User \$user
Register-ScheduledTask -TaskName ${_ps(_task)} -Action \$a -Principal \$p -Settings \$s -Trigger \$t -Force | Out-Null
Start-ScheduledTask -TaskName ${_ps(_task)}
"registered" | Out-File -Encoding utf8 -Append \$log
''');
    final r = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      "try { \$p = Start-Process powershell -Verb RunAs -Wait -PassThru -WindowStyle Hidden "
          "-ArgumentList '-NoProfile -ExecutionPolicy Bypass -File \"${script.path}\"'; exit \$p.ExitCode } catch { exit 1223 }",
    ]);
    try {
      script.deleteSync();
      File(p.join(dir.path, 'install-log.txt'))
          .writeAsStringSync('app: exit ${r.exitCode} ${r.stderr}\n', mode: FileMode.append);
    } catch (_) {}
    if (r.exitCode == 1223) return 'Administrator permission was not given.';
    if (r.exitCode != 0) return 'Could not set up the activity helper (${r.exitCode}).';
    return null;
  }

  static Future<void> _writeConfig(Directory dir) async {
    // "=file": the vault's own files, guarded by the failsafe.
    final guard = [for (final g in Lockdown.guardedFiles()) '=$g'];
    await File(p.join(dir.path, 'trace-config.txt')).writeAsString(['$pid', ...folders(), ...guard].join('\r\n'));
  }

  static Future<void> _startHelper() async {
    try {
      final dir = await _dir();
      final stop = File(p.join(dir.path, 'trace-stop'));
      if (stop.existsSync()) stop.deleteSync();
      await _writeConfig(dir);
      needsSetup.value = !await _taskSetUp();
      final r = await Process.run('schtasks', ['/Run', '/TN', _task]);
      problem.value = r.exitCode == 0
          ? null
          : 'The activity helper is not set up on this computer. Switch Folder activity off and on again.';
    } catch (e) {
      problem.value = 'Could not start the activity helper.';
    }
  }

  /// The scheduled task exists and starts the helper at sign-in.
  static Future<bool> _taskSetUp() async {
    try {
      final q = await Process.run('schtasks', ['/Query', '/TN', _task, '/XML']);
      return q.exitCode == 0 && '${q.stdout}'.contains('LogonTrigger');
    } catch (_) {
      return false;
    }
  }

  /// Sets the helper up again (one admin prompt) and restarts it.
  static Future<String?> finishSetup() async {
    final err = await _installTask();
    if (err != null) return err;
    needsSetup.value = !await _taskSetUp();
    return needsSetup.value ? 'The setup did not finish. Try again.' : null;
  }

  /// Reads what the helper wrote since last time (Windows).
  static Future<void> collect() async {
    final Directory dir;
    try {
      dir = await _dir();
    } catch (_) {
      return;
    }
    final added = <FileUse>[];
    final evDir = Directory(p.join(dir.path, 'events'));
    if (evDir.existsSync()) {
      final files = evDir.listSync().whereType<File>().where((f) => f.path.endsWith('.jsonl')).toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      for (final f in files) {
        try {
          for (final line in await f.readAsLines()) {
            if (line.trim().isEmpty) continue;
            final j = jsonDecode(line) as Map<String, dynamic>;
            added.add(FileUse(
              at: DateTime.fromMillisecondsSinceEpoch((j['t'] as num).toInt()),
              path: j['path'] as String,
              action: j['op'] as String,
              app: (j['app'] as String?) ?? '',
              held: j['held_ms'] == null ? null : Duration(milliseconds: (j['held_ms'] as num).toInt()),
              written: (j['written'] as num?)?.toInt() ?? 0,
            ));
          }
          f.deleteSync();
        } catch (_) {
          // Being written: next time.
        }
      }
    }
    final err = File(p.join(dir.path, 'trace-error.txt'));
    if (err.existsSync()) problem.value = 'The activity helper could not start: ${err.readAsStringSync()}';
    final open = File(p.join(dir.path, 'open-now.json'));
    if (open.existsSync()) {
      try {
        final list = jsonDecode(open.readAsStringSync()) as List;
        openNow.value = [
          for (final o in list.cast<Map<String, dynamic>>())
            OpenNow(o['app'] as String, o['path'] as String,
                DateTime.fromMillisecondsSinceEpoch((o['since'] as num).toInt())),
        ];
        problem.value = null;
      } catch (_) {}
    }
    // The vault's files go to the failsafe, not to the activity log.
    for (final u in added.where((u) => Lockdown.isGuarded(u.path)).toList()) {
      Lockdown.vaultTouched(u.app, u.action);
      added.remove(u);
    }
    if (added.isNotEmpty) add(added);
    await _saveLog();
  }

  /// Adds uses (newest kept, at most [maxEvents], none older than [keepFor]).
  static void add(List<FileUse> uses) {
    final cutoff = DateTime.now().subtract(keepFor);
    final all = [...events.value, ...uses]..removeWhere((e) => e.at.isBefore(cutoff));
    all.sort((a, b) => a.at.compareTo(b.at));
    events.value = all.length > maxEvents ? all.sublist(all.length - maxEvents) : all;
    _dirty = true;
  }

  // --- Android ------------------------------------------------------------

  static void _watchAndroid() {
    for (final root in AutoIntake.folders()) {
      for (final dir in AutoIntake.subfolders(root)) {
        _subs.add(FolderEvents.of(dir).listen(_onAndroidEvent, onError: (_) {}));
      }
    }
  }

  static void _onAndroidEvent(FileSystemEvent e) {
    if (e.isDirectory) return;
    final name = p.basename(e.path);
    if (name.startsWith('.') || name.endsWith('.tmp') || name.endsWith('.pending')) return;
    final action = switch (e.type) {
      FileSystemEvent.create => 'added',
      FileSystemEvent.delete => 'deleted',
      FileSystemEvent.move => 'moved',
      _ => 'changed',
    };
    // One entry per file and action within 5 seconds (writes come in pieces).
    final key = '$action|${e.path}';
    final now = DateTime.now();
    final last = _recent[key];
    if (last != null && now.difference(last) < const Duration(seconds: 5)) return;
    _recent[key] = now;
    if (_recent.length > 500) _recent.clear();
    add([FileUse(at: now, path: e.path, action: action)]);
  }

  /// Also called by the background job and automatic checks for files they
  /// find (Android), so activity while the app was closed is not lost.
  static Future<void> recordFound(String path, DateTime at) async {
    if (!enabled.value || _windows) return;
    if (events.value.any((e) => e.path == path && e.action == 'added' && e.at.difference(at).inSeconds.abs() < 60)) {
      return;
    }
    add([FileUse(at: at, path: path, action: 'added')]);
    await _saveLog();
  }

  static Future<bool> hasUsageAccess() async {
    if (_windows) return true;
    try {
      return await _usage.invokeMethod<bool>('granted') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> requestUsageAccess() async {
    try {
      await _usage.invokeMethod('request');
    } catch (_) {}
  }

  /// Android: name the app that was on screen when each unknown event
  /// happened ("likely"), from the system's app usage history.
  static Future<void> attribute() async {
    if (_windows) return;
    final unknown = events.value.where((e) => e.app.isEmpty).toList();
    if (unknown.isEmpty || !await hasUsageAccess()) return;
    final from = unknown.first.at.subtract(const Duration(minutes: 1));
    List<dynamic> spans;
    try {
      spans = await _usage.invokeMethod<List<dynamic>>('spans', {
            'from': from.millisecondsSinceEpoch,
            'to': DateTime.now().millisecondsSinceEpoch,
          }) ??
          const [];
    } catch (_) {
      return;
    }
    final parsed = [
      for (final s in spans.cast<Map<dynamic, dynamic>>())
        (pkg: s['pkg'] as String, start: (s['start'] as num).toInt(), end: (s['end'] as num).toInt()),
    ];
    var changed = false;
    for (final e in unknown) {
      final t = e.at.millisecondsSinceEpoch;
      for (final s in parsed) {
        if (t >= s.start - 3000 && t <= s.end + 3000 && s.pkg != 'com.docuveil.docuveil') {
          e.app = s.pkg;
          e.likely = true;
          changed = true;
          break;
        }
      }
    }
    if (changed) {
      _dirty = true;
      events.value = [...events.value];
      await _saveLog();
    }
  }

  // --- summaries ----------------------------------------------------------

  static List<FolderSummary> summaries({Duration period = const Duration(days: 1)}) {
    final since = DateTime.now().subtract(period);
    final out = <String, FolderSummary>{for (final f in folders()) f: FolderSummary(f)};
    for (final e in events.value) {
      if (e.at.isBefore(since)) continue;
      final f = folderOf(e.path);
      if (f == null) continue;
      final s = out[f]!;
      s.uses.add(e);
      s.hours[e.at.hour]++;
      if (s.last == null || e.at.isAfter(s.last!)) s.last = e.at;
      final a = s.apps.putIfAbsent(e.app, () => AppUse(e.app));
      a.uses++;
      if (e.action == 'wrote' || e.action == 'changed' || e.action == 'created' || e.action == 'added') a.writes++;
      if (e.action == 'deleted') a.deletes++;
      if (e.held != null) a.held += e.held!;
      a.files.add(e.path);
      a.likely = a.likely || e.likely;
      if (a.first == null || e.at.isBefore(a.first!)) a.first = e.at;
      final end = e.held == null ? e.at : e.at.add(e.held!);
      if (a.last == null || end.isAfter(a.last!)) a.last = end;
    }
    for (final o in openNow.value) {
      final f = folderOf(o.path);
      if (f == null) continue;
      final s = out[f]!;
      s.openNow.add(o);
      final a = s.apps.putIfAbsent(o.app, () => AppUse(o.app));
      a.inUseNow = true;
      a.files.add(o.path);
      a.first ??= o.since;
      a.last = DateTime.now();
      s.last = DateTime.now();
    }
    return out.values.toList()
      ..sort((a, b) => (b.last ?? DateTime(0)).compareTo(a.last ?? DateTime(0)));
  }

  /// A readable name for a program path or Android package.
  static String appName(String app) {
    if (app.isEmpty) return 'Unknown app';
    final known = {
      'chrome': 'Google Chrome',
      'msedge': 'Microsoft Edge',
      'firefox': 'Firefox',
      'explorer': 'File Explorer',
      'msmpeng': 'Microsoft Defender (virus scan)',
      'mpdefendercoreservice': 'Microsoft Defender',
      'searchprotocolhost': 'Windows Search (indexing)',
      'searchindexer': 'Windows Search (indexing)',
      'searchfilterhost': 'Windows Search (indexing)',
      'docuveil': 'Docuveil (checking your papers)',
      'docuveil_trace': 'Docuveil activity helper',
      'winword': 'Microsoft Word',
      'excel': 'Microsoft Excel',
      'powerpnt': 'Microsoft PowerPoint',
      'acrord32': 'Adobe Acrobat Reader',
      'acrobat': 'Adobe Acrobat',
      'notepad': 'Notepad',
      'code': 'Visual Studio Code',
      'whatsapp': 'WhatsApp',
      'whatsapp.root': 'WhatsApp',
      'onedrive': 'OneDrive',
      'dropbox': 'Dropbox',
      'photos': 'Photos',
      'mspaint': 'Paint',
      'system': 'Windows (system)',
      'com.whatsapp': 'WhatsApp',
      'com.whatsapp.w4b': 'WhatsApp Business',
      'org.telegram.messenger': 'Telegram',
      'com.android.chrome': 'Google Chrome',
      'com.google.android.gm': 'Gmail',
      'com.google.android.apps.docs': 'Google Drive',
      'com.google.android.documentsui': 'Files',
      'com.coloros.filemanager': 'File Manager',
      'com.mi.android.globalfileexplorer': 'File Manager',
      'com.google.android.apps.photos': 'Google Photos',
      'com.coloros.gallery3d': 'Gallery',
      'com.oplus.camera': 'Camera',
      'com.instagram.android': 'Instagram',
      'com.microsoft.office.outlook': 'Outlook',
      'com.adobe.reader': 'Adobe Acrobat Reader',
    };
    final lower = app.toLowerCase();
    if (known.containsKey(lower)) return known[lower]!;
    if (app.contains('\\') || app.contains('/')) {
      final base = p.basenameWithoutExtension(app).toLowerCase();
      if (known.containsKey(base)) return known[base]!;
      final b = p.basenameWithoutExtension(app);
      return b.isEmpty ? app : b[0].toUpperCase() + b.substring(1);
    }
    if (app.startsWith('pid ')) return 'Program (ended)';
    // com.example.someapp -> Someapp
    final last = app.split('.').last;
    return last.isEmpty ? app : last[0].toUpperCase() + last.substring(1);
  }

  static String actionText(String action) => switch (action) {
        'used' => 'opened',
        'wrote' => 'changed',
        'created' => 'created',
        'deleted' => 'deleted',
        'renamed' => 'renamed',
        'added' => 'added',
        'changed' => 'changed',
        'moved' => 'moved',
        _ => action,
      };
}

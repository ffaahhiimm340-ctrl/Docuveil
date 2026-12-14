import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'pin_lock.dart';
import 'reminders.dart';
import 'vault.dart';

/// One time the failsafe locked the app.
class LockdownEvent {
  LockdownEvent(this.at, this.reason);
  final DateTime at;
  final String reason;

  Map<String, Object?> toJson() => {'t': at.millisecondsSinceEpoch, 'r': reason};
  static LockdownEvent fromJson(Map<String, Object?> j) =>
      LockdownEvent(DateTime.fromMillisecondsSinceEpoch((j['t'] as num).toInt()), j['r'] as String);
}

/// The failsafe: when something outside Docuveil reaches for the owner's
/// papers, lock everything until the owner's PIN is entered.
///
/// Triggers:
/// - Windows: another program opens the vault's files (seen by the Folder
///   activity helper, which guards them).
/// - A debugger attaches to Docuveil.
/// - The PIN is entered wrong [PinLock.freeTries] times in a row.
/// - The owner presses "Lock now" (to try it).
///
/// What it does: locks the app (PIN screen), stops sync, the automatic
/// checks, the folder scan and Folder activity, closes the vault and drops
/// the decrypted papers and the key from memory, and notifies the owner.
/// Nothing is deleted. The right PIN opens the vault again and resumes.
class Lockdown {
  static const _keyLog = 'lockdown_log';
  static final active = ValueNotifier<bool>(false);
  static String reason = '';
  static final history = ValueNotifier<List<LockdownEvent>>(const []);

  /// Set at start-up: stop every service / open the vault and start again.
  static Future<void> Function()? pauseAll;
  static Future<void> Function()? resumeAll;

  /// Shows the PIN screen (set by the app).
  static void Function()? showLock;

  static Timer? _debuggerTimer;
  static const _channel = MethodChannel('docuveil/guard');

  /// Programs allowed to touch the vault's files: Docuveil itself and the
  /// parts of Windows that scan or back up every file.
  static const _allowed = {
    'docuveil', 'docuveil_trace', 'msmpeng', 'mpdefendercoreservice', 'system', 'svchost', 'searchindexer',
    'searchprotocolhost', 'mssense', 'nissrv',
  };

  static Future<void> load() async {
    final log = await Vault.readMeta(_keyLog);
    if (log is List) {
      history.value = [
        for (final j in log)
          if (j is Map) LockdownEvent.fromJson(Map<String, Object?>.from(j)),
      ];
    }
  }

  /// Start watching for a debugger (every 15 s).
  static void start() {
    _debuggerTimer?.cancel();
    _debuggerTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (await debuggerAttached()) unawaited(trigger('A debugger was attached to Docuveil.'));
    });
  }

  /// The files a program other than Docuveil must not open (Windows).
  static List<String> guardedFiles() {
    final db = Vault.dbPath;
    if (db == null) return const [];
    return [db, p.join(p.dirname(db), 'flutter_secure_storage.dat')];
  }

  static bool isGuarded(String path) {
    final lp = path.toLowerCase();
    for (final g in guardedFiles()) {
      final lg = g.toLowerCase();
      if (lp == lg || lp.startsWith('$lg-')) return true;
    }
    return false;
  }

  /// A program opened a guarded file (from the activity helper).
  static void vaultTouched(String app, String action) {
    final base = p.basenameWithoutExtension(app).toLowerCase();
    if (_allowed.contains(base)) return;
    final who = app.isEmpty || app.startsWith('pid ') ? 'A program that has since closed' : p.basename(app);
    unawaited(trigger('$who ${action == 'used' ? 'opened' : action} Docuveil\'s locked vault files.'));
  }

  /// Lock everything now.
  static Future<void> trigger(String why) async {
    if (active.value) return;
    active.value = true;
    reason = why;
    final ev = LockdownEvent(DateTime.now(), why);
    history.value = [...history.value, ev];
    try {
      // Written before the vault is closed.
      await Vault.saveMeta(_keyLog, [for (final e in history.value.reversed.take(50).toList().reversed) e.toJson()]);
    } catch (_) {}
    _diag('locked: $why');
    PinLock.lock();
    try {
      showLock?.call();
      _diag('lock screen shown');
    } catch (e) {
      _diag('lock screen failed: ${e.runtimeType}');
    }
    try {
      await pauseAll?.call();
      _diag('paused');
    } catch (e) {
      _diag('pausing failed: ${e.runtimeType} $e');
    }
    unawaited(Reminders.showNow(
      7700,
      'Docuveil locked itself',
      'Something tried to reach your papers. Everything is paused until you enter your PIN.',
    ).catchError((_) {}));
  }

  /// The right PIN was entered: open the vault and resume.
  /// Throws (and stays locked) when the vault cannot be opened again.
  static Future<void> release() async {
    if (!active.value) return;
    _diag('resuming');
    try {
      await resumeAll?.call();
    } catch (e) {
      _diag('resume failed: ${e.runtimeType} $e');
      PinLock.lock();
      reason = 'Docuveil could not open your vault again ($e). Close Docuveil fully and open it again.';
      active.value = false;
      active.value = true;
      rethrow;
    }
    _diag('resumed');
    active.value = false;
    reason = '';
  }

  /// A short local log of what the failsafe did (no document data), next
  /// to the vault, for checking that it works.
  static void _diag(String line) {
    final db = Vault.dbPath;
    if (db == null) return;
    try {
      File(p.join(p.dirname(db), 'failsafe-log.txt'))
          .writeAsStringSync('${DateTime.now().toIso8601String()} $line\n', mode: FileMode.append);
    } catch (_) {}
  }

  // --- debugger check -----------------------------------------------------

  static Future<bool> debuggerAttached() async {
    if (kIsWeb) return false;
    try {
      if (Platform.isWindows) return _windowsDebugger();
      if (Platform.isAndroid) return await _channel.invokeMethod<bool>('debugger') ?? false;
    } catch (_) {}
    return false;
  }

  static bool _windowsDebugger() {
    final k = DynamicLibrary.open('kernel32.dll');
    final present = k.lookupFunction<Int32 Function(), int Function()>('IsDebuggerPresent');
    return present() != 0;
  }

  // --- screen protection (Android) ----------------------------------------

  /// Stop other apps from recording or capturing Docuveil's screen.
  static Future<void> setScreenProtection(bool on) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('secureScreen', {'on': on});
    } catch (_) {}
  }
}

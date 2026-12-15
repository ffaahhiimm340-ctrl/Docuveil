import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';

import 'auto_intake.dart';
import 'folder_activity.dart';
import 'library.dart';
import 'profile.dart';
import 'pin_lock.dart';
import 'reminders.dart';
import 'sync_service.dart';
import 'vault.dart';
import 'vault_cipher.dart';
import 'watcher.dart';

/// Runs in a background isolate started by Android (WorkManager), with the
/// app closed: no screens, only the checks.
@pragma('vm:entry-point')
void androidBackgroundDispatcher() {
  Workmanager().executeTask((task, input) async {
    try {
      await AndroidBackground.runOnce();
    } catch (e) {
      debugPrint('Background check failed: $e');
    }
    return true;
  });
}

/// Keeps Docuveil checking on Android when the app is closed. Android lets an
/// app run a short job about every 15 minutes (later when the battery is low
/// or the phone is idle); each job checks new files in the watched folders,
/// re-checks papers whose files changed, and syncs with linked devices.
class AndroidBackground {
  static const _task = 'docuveil.checks';
  static const _keyPrefs = 'background';
  static const every = Duration(minutes: 15);

  /// The app was in front this recently: it does the checks itself.
  static const _busyFor = Duration(minutes: 3);

  static final keepRunning = ValueNotifier<bool>(true);
  static Timer? _heartbeat;

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// After the vault is open (app start): register or cancel the job.
  static Future<void> start() async {
    if (!supported) return;
    final prefs = await Vault.readMeta(_keyPrefs);
    if (prefs is Map) keepRunning.value = prefs['keep_running'] != false;
    _beat();
    _heartbeat ??= Timer.periodic(const Duration(minutes: 1), (_) => _beat());
    await Workmanager().initialize(androidBackgroundDispatcher);
    await _apply();
  }

  static Future<void> setKeepRunning(bool on) async {
    keepRunning.value = on;
    await Vault.saveMeta(_keyPrefs, {'keep_running': on});
    await _apply();
  }

  static Future<void> _apply() async {
    if (keepRunning.value) {
      await Workmanager().registerPeriodicTask(
        _task,
        _task,
        frequency: every,
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      );
    } else {
      await Workmanager().cancelByUniqueName(_task);
    }
  }

  static Future<File> _beatFile() async =>
      File(p.join((await getApplicationSupportDirectory()).path, 'foreground.beat'));

  static Future<void> _beat() async {
    try {
      await (await _beatFile()).writeAsString(DateTime.now().toIso8601String());
    } catch (_) {}
  }

  /// One background job. Skipped while the app is open (it checks by itself,
  /// and two copies writing the vault at once could clash).
  static Future<void> runOnce() async {
    WidgetsFlutterBinding.ensureInitialized();
    final beat = await _beatFile();
    if (beat.existsSync() && DateTime.now().difference(beat.lastModifiedSync()) < _busyFor) return;

    final dir = await getApplicationSupportDirectory();
    final store = await SqliteVaultStore.open(
      SqliteVaultStore.pathIn(dir.path),
      cipher: await VaultCipher.loadOrCreate(SecurePinStore()),
    );
    try {
      await Vault.attach(store);
      await Vault.loadSamplesChoice();
      final prefs = await Vault.readMeta(_keyPrefs);
      if (prefs is Map && prefs['keep_running'] == false) return;
      await Reminders.init();
      SyncService.instance = SyncService(store: SecurePinStore());
      await SyncService.instance.load();

      // The app's own channel for "All files access" is not there in the
      // background: if the shared folders can be listed, access was given.
      try {
        await StorageAccess.check();
      } catch (_) {
        StorageAccess.granted = _canList('/storage/emulated/0/Download');
      }

      await _step('new files', () async {
        await FolderActivity.load();
        await AutoIntake.load();
        if (AutoIntake.enabled && StorageAccess.granted) await AutoIntake.scanNow();
      });
      await _step('sorted documents', () async {
        await Profile.load();
        await Library.load();
        if (StorageAccess.granted) await Library.scan(limit: 25, pause: const Duration(milliseconds: 300));
      });
      await _step('watched files', () async {
        if (Watcher.supported) await Watcher.checkNow();
      });
      await _step('sync', () => SyncService.instance.autoTick(Vault.originals));
    } finally {
      Vault.detach();
      await store.close();
    }
  }

  static bool _canList(String path) {
    try {
      Directory(path).listSync();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _step(String what, Future<void> Function() run) async {
    try {
      await run();
    } catch (e) {
      debugPrint('Background step "$what" failed: $e');
    }
  }
}

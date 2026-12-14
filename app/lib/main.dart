import 'dart:async';

import 'package:cryptography/cryptography.dart' show SecretBoxAuthenticationError;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'data/android_background.dart';
import 'data/auto_intake.dart';
import 'data/folder_activity.dart';
import 'data/library.dart';
import 'data/lockdown.dart';
import 'data/desktop_background.dart';
import 'data/audit_rows.dart' show loadDoneSteps;
import 'data/derived_state.dart';
import 'data/pin_lock.dart';
import 'data/profile.dart';
import 'data/reminders.dart';
import 'data/safety_center.dart';
import 'data/sync_service.dart';
import 'data/vault.dart';
import 'data/vault_cipher.dart';
import 'data/watcher.dart';
import 'router.dart';
import 'state/app_state.dart';
import 'theme/app_colors.dart';
import 'theme/app_theme.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await DesktopBackground.init(args);
  await _loadPin();
  // Needed because Add opens PDFs directly, without a pdfrx viewer widget.
  pdfrxFlutterInitialize();
  runApp(const DocuveilApp());
  unawaited(_openVault());
}

/// Read the PIN record before the router decides where to start.
Future<void> _loadPin() async {
  try {
    await PinLock.load(SecurePinStore());
    SyncService.instance = SyncService(store: SecurePinStore());
    await SyncService.instance.load();
  } catch (e) {
    debugPrint('Secure storage not available: $e');
  }
}

Future<void> _openStore() async {
  final store = await SqliteVaultStore.open(
    Vault.dbPath!,
    cipher: await VaultCipher.loadOrCreate(SecurePinStore()),
  );
  await Vault.attach(store);
}

/// Attach the on-device SQLite vault. The app already runs on the demo papers,
/// so a failure here is logged instead of blocking start-up.
Future<void> _openVault() async {
  if (kIsWeb) return;
  try {
    final desktop = const {
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
    }.contains(defaultTargetPlatform);
    if (desktop) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final dir = await getApplicationSupportDirectory();
    Vault.dbPath = SqliteVaultStore.pathIn(dir.path);
    Vault.reopen = _openStore;
    final store = await SqliteVaultStore.open(
      Vault.dbPath!,
      cipher: await VaultCipher.loadOrCreate(SecurePinStore()),
    );
    try {
      await Vault.attach(store);
    } on SecretBoxAuthenticationError {
      // The key cannot open these records: leave the file untouched and let
      // the owner restore a backup or erase.
      Vault.unreadable = true;
      await store.close();
      return;
    }
  } catch (e) {
    debugPrint('Vault database not available: $e');
    return;
  }
  // Each step on its own: one that fails (say, notifications) must not stop
  // the others, as a failure once stopped sync from ever starting.
  Future<void> step(String what, Future<void> Function() run) async {
    try {
      await run();
    } catch (e) {
      debugPrint('Start-up step "$what" failed: $e');
    }
  }

  await step('appearance', AppState.loadThemeMode);
  await step('samples', Vault.loadSamplesChoice);
  await step('profile', Profile.load);
  await step('fix steps', loadDoneSteps);
  await step('safety log', SafetyLog.load);
  await step('reminder choices', ReminderPrefs.load);
  await step('reminders', () async {
    await Reminders.init();
    await Reminders.reschedule();
  });
  await step('file access', StorageAccess.check);
  unawaited(step('watcher', Watcher.start));
  unawaited(step('relay', SyncService.instance.ensureLocalRelay));
  SyncService.instance.startAuto(() => Vault.originals);
  await step('tray', DesktopBackground.start);
  await step('background job', AndroidBackground.start);
  await step('folder activity', () async {
    await FolderActivity.load();
    unawaited(FolderActivity.start());
  });
  await step('automatic checks', () async {
    await AutoIntake.load();
    unawaited(AutoIntake.start());
  });
  await step('sorted documents', () async {
    await Library.load();
    Library.start();
  });
  await step('failsafe', () async {
    await Lockdown.load();
    Lockdown.pauseAll = _pauseAll;
    Lockdown.resumeAll = _resumeAll;
    Lockdown.showLock = () => appRouter.go('/unlock');
    Lockdown.start();
    await AppState.loadScreenProtection();
    await Lockdown.setScreenProtection(AppState.screenProtection);
  });
}

/// Failsafe: stop everything that reads or sends the owner's papers, then
/// close the vault (its key and the decrypted papers leave memory).
Future<void> _pauseAll() async {
  Library.stop();
  AutoIntake.stop();
  Watcher.stop();
  FolderActivity.stop();
  SyncService.instance.stopAuto();
  Library.items.value = const [];
  FolderActivity.events.value = const [];
  await Vault.seal();
}

/// The owner's PIN was entered after a lockdown: open the vault and start
/// everything again.
Future<void> _resumeAll() async {
  await _openStore();
  await Library.load();
  await FolderActivity.load();
  await AutoIntake.load();
  unawaited(Watcher.start());
  SyncService.instance.startAuto(() => Vault.originals);
  unawaited(FolderActivity.start());
  unawaited(AutoIntake.start());
  Library.start();
}

class DocuveilApp extends StatefulWidget {
  const DocuveilApp({super.key});

  @override
  State<DocuveilApp> createState() => _DocuveilAppState();
}

class _DocuveilAppState extends State<DocuveilApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Derived.instance.bind();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The Android background job writes the vault while the app is away:
    // read it again so its findings (and their alerts) show up.
    if (state == AppLifecycleState.resumed) {
      unawaited(Vault.refresh().catchError((Object e) => debugPrint('Refresh failed: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([AppState.textScale, AppState.themeMode]),
      builder: (context, _) {
        final scale = AppState.textScale.value;
        return MaterialApp.router(
          title: 'Docuveil',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: AppState.themeMode.value,
          routerConfig: appRouter,
          builder: (context, child) {
            // Widgets read colours from AppColors, so tell it which palette is
            // on and rebuild the pages when that changes.
            final dark = Theme.of(context).brightness == Brightness.dark;
            AppColors.dark = dark;
            // Honour the person's own text size on top of the system setting.
            final media = MediaQuery.of(context);
            return DerivedScope(
              notifier: Derived.instance,
              child: MediaQuery(
                data: media.copyWith(
                  textScaler: TextScaler.linear(
                    media.textScaler.scale(1) * scale,
                  ),
                ),
                child: KeyedSubtree(
                  key: ValueKey(dark),
                  child: child ?? const SizedBox.shrink(),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

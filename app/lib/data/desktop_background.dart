import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'vault.dart';

/// Keeps Docuveil working on Windows when its window is closed: the window
/// hides to the system tray and the checks (watched files, new files, sync)
/// carry on. "Quit" in the tray menu stops it. Optionally it starts, hidden,
/// when the owner signs in to Windows.
class DesktopBackground with WindowListener, TrayListener {
  DesktopBackground._();

  static final instance = DesktopBackground._();

  static const _keyPrefs = 'background';
  static const _runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const _runName = 'Docuveil';

  /// Started with `--background` by Windows at sign-in: stay hidden.
  static bool startedHidden = false;

  /// Close hides to the tray instead of quitting.
  static final keepRunning = ValueNotifier<bool>(true);

  /// Start (hidden) when the owner signs in to Windows.
  static final startWithWindows = ValueNotifier<bool>(false);

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// Before runApp: set up the window, hidden if Windows started us.
  static Future<void> init(List<String> args) async {
    if (!supported) return;
    startedHidden = args.contains('--background');
    await windowManager.ensureInitialized();
    windowManager.addListener(instance);
    await windowManager.setPreventClose(true);
    if (startedHidden) {
      await windowManager.waitUntilReadyToShow(null, () => windowManager.hide());
    }
  }

  /// After the vault is open: load the owner's choices and show the tray icon.
  static Future<void> start() async {
    if (!supported) return;
    final prefs = await Vault.readMeta(_keyPrefs);
    if (prefs is Map) {
      keepRunning.value = prefs['keep_running'] != false;
    }
    startWithWindows.value = await _isRegistered();
    trayManager.addListener(instance);
    await trayManager.setIcon('assets/tray_icon.ico');
    await trayManager.setToolTip('Docuveil is checking your papers');
    await trayManager.setContextMenu(Menu(items: [
      MenuItem(key: 'open', label: 'Open Docuveil'),
      MenuItem.separator(),
      MenuItem(key: 'quit', label: 'Quit (stop checking)'),
    ]));
  }

  static Future<void> setKeepRunning(bool on) async {
    keepRunning.value = on;
    await Vault.saveMeta(_keyPrefs, {'keep_running': on});
  }

  /// Adds or removes the "start when I sign in" entry for this user only
  /// (HKCU Run key), pointing at this exe with `--background`.
  static Future<bool> setStartWithWindows(bool on) async {
    final exe = Platform.resolvedExecutable;
    final r = on
        ? await Process.run('reg', ['add', _runKey, '/v', _runName, '/t', 'REG_SZ', '/d', '"$exe" --background', '/f'])
        : await Process.run('reg', ['delete', _runKey, '/v', _runName, '/f']);
    startWithWindows.value = await _isRegistered();
    return r.exitCode == 0;
  }

  static Future<bool> _isRegistered() async {
    try {
      final r = await Process.run('reg', ['query', _runKey, '/v', _runName]);
      return r.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  static Future<void> show() async {
    await windowManager.show();
    await windowManager.focus();
  }

  static Future<void> quit() async {
    await trayManager.destroy();
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
  }

  // --- listeners ------------------------------------------------------------

  @override
  void onWindowClose() async {
    if (keepRunning.value) {
      await windowManager.hide();
    } else {
      await quit();
    }
  }

  @override
  void onTrayIconMouseDown() => show();

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'open':
        show();
      case 'quit':
        quit();
    }
  }
}

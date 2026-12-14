import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;

import '../data/vault.dart';

/// App-wide settings that every screen reads. Kept tiny on purpose until the
/// local encrypted database exists; then these move into stored settings.
class AppState {
  AppState._();

  /// Text size multiplier: 0.9 small, 1.0 normal (default), 1.25 large.
  static final ValueNotifier<double> textScale = ValueNotifier<double>(1.0);

  /// Light, dark, or follow the system (default).
  static final ValueNotifier<ThemeMode> themeMode = ValueNotifier<ThemeMode>(ThemeMode.system);

  static const small = 0.9;
  static const normal = 1.0;
  static const large = 1.25;

  static Future<void> loadThemeMode() async {
    final v = await Vault.readMeta('theme_mode');
    themeMode.value = ThemeMode.values.asNameMap()[v] ?? ThemeMode.system;
  }

  static Future<void> setThemeMode(ThemeMode mode) async {
    themeMode.value = mode;
    await Vault.saveMeta('theme_mode', mode.name);
  }

  /// Android: other apps cannot record or capture Docuveil's screen. On by
  /// default (the failsafe); the owner can switch it off to take screenshots.
  static bool screenProtection = true;

  static Future<void> loadScreenProtection() async {
    final v = await Vault.readMeta('screen_protection');
    screenProtection = v is bool ? v : true;
  }

  static Future<void> setScreenProtection(bool on) async {
    screenProtection = on;
    await Vault.saveMeta('screen_protection', on);
  }
}

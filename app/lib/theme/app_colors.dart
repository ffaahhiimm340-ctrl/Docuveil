import 'package:flutter/material.dart';

/// Design A palette (see docs/design), with a matching dark palette.
/// Every status colour is always paired with an icon shape and a word, so
/// colour is never the only signal.
///
/// The colours are getters that read [dark]. The app sets it from the active
/// theme brightness and rebuilds its tree when it changes (see main.dart), so
/// widgets keep writing `AppColors.ink` and get the right one.
class AppColors {
  AppColors._();

  /// True while the dark theme is showing.
  static bool dark = false;

  static Color _p(Color light, Color darkColor) => dark ? darkColor : light;

  static Color get ink => _p(const Color(0xFF10213A), const Color(0xFFEAF0F8));
  static Color get ink2 => _p(const Color(0xFF44546A), const Color(0xFFA9B7CA));
  static Color get line => _p(const Color(0xFFD5DEE8), const Color(0xFF2C3B53));
  static Color get bg => _p(const Color(0xFFEEF2F6), const Color(0xFF0D1420));
  static Color get card => _p(Colors.white, const Color(0xFF172133));

  /// Slightly raised surface (inputs, pills) on top of [card] or [bg].
  static Color get surface => _p(Colors.white, const Color(0xFF1D2A40));

  static Color get brand => _p(const Color(0xFF2D3FA0), const Color(0xFF8E9CFF));
  static Color get onBrand => _p(Colors.white, const Color(0xFF0D1420));
  static Color get brandTint => _p(const Color(0xFFE8EAFB), const Color(0xFF242E5C));

  static Color get safe => _p(const Color(0xFF0B7A5A), const Color(0xFF4FD6A5));
  static Color get safeTint => _p(const Color(0xFFDDF3EA), const Color(0xFF123A2F));

  static Color get warn => _p(const Color(0xFF8A5A00), const Color(0xFFF2BB55));
  static Color get warnTint => _p(const Color(0xFFFCEFD0), const Color(0xFF3B2E12));
  static Color get warnRing => _p(const Color(0xFFB7791F), const Color(0xFFE3A53A));
  static Color get warnBorder => _p(const Color(0xFFE5C77A), const Color(0xFF6E5522));

  static Color get bad => _p(const Color(0xFFB3261E), const Color(0xFFFF8B80));
  static Color get badTint => _p(const Color(0xFFFBE3E0), const Color(0xFF431F1D));
}

/// Meaning of a chip, tile or line. Used everywhere instead of raw colours.
enum Tone { ok, look, bad, brand, gray }

extension ToneColors on Tone {
  Color get fg => switch (this) {
    Tone.ok => AppColors.safe,
    Tone.look => AppColors.warn,
    Tone.bad => AppColors.bad,
    Tone.brand => AppColors.brand,
    Tone.gray => AppColors.ink2,
  };

  Color get bg => switch (this) {
    Tone.ok => AppColors.safeTint,
    Tone.look => AppColors.warnTint,
    Tone.bad => AppColors.badTint,
    Tone.brand => AppColors.brandTint,
    Tone.gray => AppColors.bg,
  };

  IconData get icon => switch (this) {
    Tone.ok => Icons.check_circle_outline_rounded,
    Tone.look => Icons.warning_amber_rounded,
    Tone.bad => Icons.dangerous_outlined,
    Tone.brand => Icons.info_outline_rounded,
    Tone.gray => Icons.info_outline_rounded,
  };
}

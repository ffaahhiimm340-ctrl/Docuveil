import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'app_colors.dart';
import 'app_text.dart';

class AppTheme {
  AppTheme._();

  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  /// Builds the theme with [AppColors] switched to match, so the colours that
  /// go into it and the ones widgets read directly always agree.
  static ThemeData _build(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final previous = AppColors.dark;
    AppColors.dark = isDark;
    try {
      return _theme(brightness);
    } finally {
      AppColors.dark = previous;
    }
  }

  static ThemeData _theme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF2D3FA0),
          brightness: brightness,
        ).copyWith(
          primary: AppColors.brand,
          onPrimary: AppColors.onBrand,
          surface: AppColors.card,
          onSurface: AppColors.ink,
          error: AppColors.bad,
        );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.bg,
      canvasColor: AppColors.bg,
      cardColor: AppColors.card,
      dialogTheme: DialogThemeData(backgroundColor: AppColors.card),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? AppColors.surface : AppColors.ink,
        contentTextStyle: TextStyle(color: isDark ? AppColors.ink : Colors.white, fontSize: 16),
      ),
      textTheme: (isDark ? ThemeData.dark() : ThemeData.light()).textTheme.apply(
        fontFamily: GoogleFonts.atkinsonHyperlegible().fontFamily,
        bodyColor: AppColors.ink,
        displayColor: AppColors.ink,
      ),
      dividerColor: AppColors.line,
      splashFactory: InkRipple.splashFactory,
      // Minimum 48px touch targets everywhere.
      materialTapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      switchTheme: SwitchThemeData(
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? AppColors.brand
              : isDark ? const Color(0xFF4A5A74) : const Color(0xFF9AA7B8),
        ),
        thumbColor: WidgetStatePropertyAll(isDark ? AppColors.onBrand : Colors.white),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        hintStyle: AppText.body.copyWith(color: AppColors.ink2),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: AppColors.line, width: 2),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: AppColors.line, width: 2),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: AppColors.brand, width: 2),
        ),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
        },
      ),
    );
  }
}

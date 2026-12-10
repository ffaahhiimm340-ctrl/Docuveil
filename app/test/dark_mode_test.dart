import 'dart:math';

import 'package:docuveil/theme/app_colors.dart';
import 'package:docuveil/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double _lum(Color c) {
  double ch(double v) => v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

/// WCAG contrast ratio between two opaque colours.
double contrast(Color a, Color b) {
  final x = _lum(a), y = _lum(b);
  return (max(x, y) + 0.05) / (min(x, y) + 0.05);
}

void main() {
  tearDown(() => AppColors.dark = false);

  for (final dark in [false, true]) {
    final mode = dark ? 'dark' : 'light';

    test('$mode: text colours are readable on every surface (WCAG AA, 4.5:1)', () {
      AppColors.dark = dark;
      final surfaces = {'bg': AppColors.bg, 'card': AppColors.card, 'surface': AppColors.surface};
      final texts = {'ink': AppColors.ink, 'ink2': AppColors.ink2};
      for (final s in surfaces.entries) {
        for (final t in texts.entries) {
          expect(contrast(t.value, s.value), greaterThanOrEqualTo(4.5), reason: '${t.key} on ${s.key}');
        }
      }
    });

    test('$mode: each status tone is readable on its own tint and on the card', () {
      AppColors.dark = dark;
      for (final tone in Tone.values) {
        expect(contrast(tone.fg, tone.bg), greaterThanOrEqualTo(4.5), reason: '${tone.name} on its tint');
        if (tone != Tone.gray) {
          expect(contrast(tone.fg, AppColors.card), greaterThanOrEqualTo(4.5), reason: '${tone.name} on card');
        }
      }
    });

    test('$mode: buttons, badges and the warning ring are readable', () {
      AppColors.dark = dark;
      expect(contrast(AppColors.onBrand, AppColors.brand), greaterThanOrEqualTo(4.5), reason: 'text on brand button');
      expect(contrast(AppColors.onBrand, AppColors.bad), greaterThanOrEqualTo(4.5), reason: 'text on the alert badge');
      expect(contrast(AppColors.brand, AppColors.brandTint), greaterThanOrEqualTo(4.5), reason: 'selected pill');
      // Lines and rings are not text: 3:1 is the bar for graphics.
      expect(contrast(AppColors.warnRing, AppColors.card), greaterThanOrEqualTo(3), reason: 'warning ring');
      expect(contrast(AppColors.line, AppColors.bg), greaterThanOrEqualTo(1.2), reason: 'dividers stay visible');
    });
  }

  test('the theme carries the right palette and does not leak it', () {
    AppColors.dark = false;
    final d = AppTheme.dark();
    expect(AppColors.dark, isFalse, reason: 'building the dark theme must not switch the palette');
    expect(d.brightness, Brightness.dark);
    expect(d.scaffoldBackgroundColor, const Color(0xFF0D1420));
    final l = AppTheme.light();
    expect(l.brightness, Brightness.light);
    expect(l.scaffoldBackgroundColor, const Color(0xFFEEF2F6));
    // Inputs follow the theme too.
    expect(d.inputDecorationTheme.fillColor, isNot(Colors.white));
  });
}

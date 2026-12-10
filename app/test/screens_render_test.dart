import 'dart:io';
import 'dart:ui' as ui;

import 'package:docuveil/data/vault.dart';
import 'package:docuveil/data/watcher.dart';
import 'package:docuveil/screens/alerts_screen.dart';
import 'package:docuveil/screens/audit_screen.dart';
import 'package:docuveil/screens/backup_screen.dart';
import 'package:docuveil/screens/changed_screen.dart';
import 'package:docuveil/screens/devices_screen.dart';
import 'package:docuveil/screens/home_screen.dart';
import 'package:docuveil/screens/locations_screen.dart';
import 'package:docuveil/screens/paper_detail_screen.dart';
import 'package:docuveil/screens/papers_screen.dart';
import 'package:docuveil/screens/renewals_screen.dart';
import 'package:docuveil/screens/safety_screen.dart';
import 'package:docuveil/screens/search_screen.dart';
import 'package:docuveil/screens/settings_screen.dart';
import 'package:docuveil/theme/app_colors.dart';
import 'package:docuveil/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

/// Renders the main screens in light and dark, on a phone and a desktop
/// window, and fails on any layout exception (an overflow, a bad constraint).
/// Set DOCUVEIL_SHOTS to a folder to also write each screen as a PNG, for
/// looking at by eye.
void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    // A real font in place of the test default (blocks as wide as they are
    // tall), so line widths and the shots are realistic. google_fonts names
    // its fonts "<Family>_<variant>"; Roboto stands in for each.
    const dir = 'C:/flutter/bin/cache/artifacts/material_fonts';
    Future<void> load(String family, String file) async {
      final f = File('$dir/$file');
      if (!f.existsSync()) return;
      final loader = FontLoader(family)..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
      await loader.load();
    }

    await load('Roboto', 'roboto-regular.ttf');
    for (final v in ['regular', '400']) {
      await load('AtkinsonHyperlegible_$v', 'roboto-regular.ttf');
    }
    for (final v in ['700', '600']) {
      await load('AtkinsonHyperlegible_$v', 'roboto-bold.ttf');
      await load('Lexend_$v', 'roboto-bold.ttf');
    }
    await load('Lexend_regular', 'roboto-regular.ttf');
    await load('MaterialIcons', 'materialicons-regular.otf');
  });

  final screens = <String, Widget Function()>{
    'home': () => const HomeScreen(),
    'papers': () => const PapersScreen(),
    'paper': () => const PaperDetailScreen(paperId: 'marksheet'),
    'changed': () => const ChangedScreen(paperId: 'marksheet'),
    'alerts': () => const AlertsScreen(),
    'locations': () => const LocationsScreen(),
    'audit': () => const AuditScreen(),
    'renewals': () => const RenewalsScreen(),
    'search': () => const SearchScreen(),
    'settings': () => const SettingsScreen(),
    'devices': () => const DevicesScreen(),
    'safety': () => const SafetyScreen(),
    'backup': () => const BackupScreen(),
  };

  final shots = Platform.environment['DOCUVEIL_SHOTS'];

  for (final dark in [true, false]) {
    for (final (label, size) in const [('phone', Size(412, 900)), ('desktop', Size(1280, 900))]) {
      for (final e in screens.entries) {
        testWidgets('${dark ? 'dark' : 'light'} $label: ${e.key} renders without layout errors', (tester) async {
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          Vault.detach();
          Vault.unreadable = false;
          Vault.samplesChoice = true;
          Vault.docs.value = demoDocs();
          Watcher.missing.value = const [];
          final key = GlobalKey();
          final details = <String>[];
          final previous = FlutterError.onError;
          FlutterError.onError = (d) => details.add(d.toString());
          addTearDown(() => FlutterError.onError = previous);
          AppColors.dark = dark;
          addTearDown(() => AppColors.dark = false);
          await tester.pumpWidget(
            RepaintBoundary(
              key: key,
              child: MaterialApp.router(
                debugShowCheckedModeBanner: false,
                theme: AppTheme.light(),
                darkTheme: AppTheme.dark(),
                themeMode: dark ? ThemeMode.dark : ThemeMode.light,
                routerConfig: GoRouter(routes: [GoRoute(path: '/', builder: (_, _) => e.value())]),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 600));
          tester.takeException();
          FlutterError.onError = previous;
          expect(details, isEmpty, reason: details.join('\n---\n'));
          if (shots != null) {
            await tester.runAsync(() async {
              final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
              final image = await boundary.toImage(pixelRatio: 1);
              final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
              final file = File('$shots/${dark ? 'dark' : 'light'}_${label}_${e.key}.png');
              file.parent.createSync(recursive: true);
              file.writeAsBytesSync(bytes!.buffer.asUint8List());
            });
          }
        });
      }
    }
  }
}

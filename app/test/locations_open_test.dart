import 'dart:io';

import 'package:docuveil/data/open_file.dart';
import 'package:docuveil/data/vault.dart';
import 'package:docuveil/data/watcher.dart';
import 'package:docuveil/screens/alerts_screen.dart';
import 'package:docuveil/screens/locations_screen.dart';
import 'package:docuveil_engine/docuveil_engine.dart' show DocType, ExtractedDoc;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path/path.dart' as p;

VaultDoc own(int i, {String? sourcePath, String? fileName, String place = 'Laptop'}) => VaultDoc(
  ExtractedDoc(id: 'own-$i', type: DocType.pan, fields: {'name': 'ASHA RAJESH VERMA $i'}),
  place,
  sourcePath: sourcePath,
  fileName: fileName,
  sha256: 'sha$i',
  addedAt: DateTime(2026, 12, 1),
);

Widget app(Widget home) => MaterialApp.router(
  routerConfig: GoRouter(
    initialLocation: '/page',
    routes: [
      GoRoute(path: '/page', builder: (_, _) => home),
      GoRoute(path: '/papers/:id', builder: (_, s) => Scaffold(body: Text('DETAILS ${s.pathParameters['id']}'))),
      GoRoute(path: '/papers/:id/changed', builder: (_, s) => Scaffold(body: Text('CHANGED ${s.pathParameters['id']}'))),
      GoRoute(path: '/devices', builder: (_, _) => const Scaffold(body: Text('DEVICES'))),
      GoRoute(path: '/add', builder: (_, _) => const Scaffold(body: Text('ADD'))),
      GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('HOME'))),
    ],
  ),
);

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  late Directory tmp;
  late List<String> opened;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('docuveil_loc');
    opened = [];
    FileOpener.launcherForTest = (path) async {
      opened.add(path);
      return const OpenResult(OpenOutcome.opened, 'Opened.');
    };
    Vault.detach();
    Vault.unreadable = false;
    Vault.samplesChoice = null;
    Watcher.missing.value = const [];
  });

  tearDown(() {
    FileOpener.launcherForTest = null;
    tmp.deleteSync(recursive: true);
  });

  Future<void> show(WidgetTester tester, List<VaultDoc> docs, {Size size = const Size(1200, 900)}) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Vault.docs.value = docs;
    await tester.pumpWidget(app(const LocationsScreen()));
    await tester.pumpAndSettle();
  }

  testWidgets('tapping a copy opens its file, not the details page', (tester) async {
    final f = File(p.join(tmp.path, 'PAN_card.pdf'))..writeAsStringSync('x');
    await show(tester, [own(1, sourcePath: f.path)]);

    await tester.tap(find.text(f.path));
    await tester.pumpAndSettle();

    expect(opened, [f.path]);
    expect(find.textContaining('DETAILS'), findsNothing);
  });

  testWidgets('the details arrow opens the paper, separately from the file', (tester) async {
    final f = File(p.join(tmp.path, 'PAN_card.pdf'))..writeAsStringSync('x');
    await show(tester, [own(1, sourcePath: f.path)]);

    await tester.tap(find.byTooltip('Details for PAN'));
    await tester.pumpAndSettle();

    expect(find.text('DETAILS own-1'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('a missing file says where it was and that it may have moved', (tester) async {
    final gone = p.join(tmp.path, 'gone.pdf');
    await show(tester, [own(1, sourcePath: gone)]);

    await tester.tap(find.text(gone));
    await tester.pumpAndSettle();

    expect(find.textContaining('no longer at'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('a copy with no file on this device explains why it cannot open', (tester) async {
    await show(tester, [own(1, fileName: 'PAN_scan.jpg')]);

    await tester.tap(find.text('PAN_scan.jpg'));
    await tester.pumpAndSettle();

    expect(find.textContaining('no file on this device'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('no compatible viewer and denied access are reported in plain words', (tester) async {
    final f = File(p.join(tmp.path, 'a.xyz'))..writeAsStringSync('x');
    FileOpener.launcherForTest = (_) async =>
        const OpenResult(OpenOutcome.noApp, 'No program is set to open this kind of file.');
    await show(tester, [own(1, sourcePath: f.path)]);

    await tester.tap(find.text(f.path));
    await tester.pumpAndSettle();

    expect(find.textContaining('No program is set to open'), findsOneWidget);
  });

  testWidgets('the By paper view opens a file from a copy row and details from the title', (tester) async {
    final f = File(p.join(tmp.path, 'PAN_card.pdf'))..writeAsStringSync('x');
    await show(tester, [own(1, sourcePath: f.path)]);
    await tester.tap(find.text('By paper'));
    await tester.pumpAndSettle();

    await tester.tap(find.text(f.path));
    await tester.pumpAndSettle();
    expect(opened, [f.path]);

    await tester.tap(find.byIcon(Icons.chevron_right_rounded).first);
    await tester.pumpAndSettle();
    expect(find.text('DETAILS own-1'), findsOneWidget);
  });

  group('long lists', () {
    testWidgets('a place card with many copies shows a page, then more on request', (tester) async {
      await show(tester, [for (var i = 0; i < 40; i++) own(i, fileName: 'PAN_$i.pdf')]);

      expect(find.textContaining('PAN_'), findsNWidgets(15));
      expect(find.text('Show more (25 left)'), findsOneWidget);

      await tester.ensureVisible(find.text('Show more (25 left)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show more (25 left)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('PAN_'), findsNWidgets(30));
      expect(find.text('Show more (10 left)'), findsOneWidget);
    });

    testWidgets('the alerts list builds only the cards near the screen', (tester) async {
      // 150 single-copy papers give 150 "only one copy" alerts.
      await show(
        tester,
        [for (var i = 0; i < 150; i++) own(i, fileName: 'PAN_$i.pdf')],
        size: const Size(420, 700),
      );
      await tester.pumpWidget(app(const AlertsScreen()));
      await tester.pumpAndSettle();

      expect(find.text('To check 150'), findsOneWidget);
      final built = find.textContaining('has only one copy').evaluate().length;
      expect(built, greaterThan(0));
      expect(built, lessThan(40), reason: 'only cards near the viewport should exist');
    });
  });
}

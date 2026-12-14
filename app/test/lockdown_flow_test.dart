import 'package:docuveil/data/lockdown.dart';
import 'package:docuveil/data/pin_lock.dart';
import 'package:docuveil/main.dart';
import 'package:docuveil/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

Future<void> enter(WidgetTester t, String pin) async {
  for (final d in pin.split('')) {
    await t.tap(find.text(d));
    await t.pump();
  }
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('the failsafe shows the PIN screen with its reason, the PIN resumes', (t) async {
    await t.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    PinLock.reset();
    var paused = 0, resumed = 0;
    Lockdown.pauseAll = () async => paused++;
    Lockdown.resumeAll = () async => resumed++;
    Lockdown.showLock = () => appRouter.go('/unlock');
    await t.pumpWidget(const DocuveilApp());
    await t.pumpAndSettle();
    await t.runAsync(() => PinLock.setPin('123456', rounds: 1000));
    PinLock.unlocked = true;
    appRouter.go('/settings');
    await t.pumpAndSettle();
    expect(find.text('Enter your PIN to open your vault.'), findsNothing);

    await t.runAsync(() => Lockdown.trigger('powershell.exe opened the vault.'));
    await t.pumpAndSettle();
    expect(paused, 1);
    expect(find.text('Docuveil locked itself'), findsOneWidget);
    expect(find.text('powershell.exe opened the vault.'), findsOneWidget);

    await t.runAsync(() async {
      await enter(t, '123456');
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await t.pumpAndSettle();
    expect(resumed, 1);
    expect(Lockdown.active.value, isFalse);
    expect(find.text('Docuveil locked itself'), findsNothing);
  });
}

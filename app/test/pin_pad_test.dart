import 'package:docuveil/screens/onboarding/pin_pad.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the PIN can be typed on a keyboard, with Backspace', (tester) async {
    String? got;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: PinPad(onComplete: (p) => got = p))),
    ));
    await tester.pump();
    for (final k in [
      LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit9,
      LogicalKeyboardKey.backspace, LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.numpad4, LogicalKeyboardKey.digit5, LogicalKeyboardKey.digit6,
    ]) {
      await tester.sendKeyEvent(k);
    }
    await tester.pump();
    expect(got, '123456');
  });
}

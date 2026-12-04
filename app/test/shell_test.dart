import 'package:docuveil/widgets/shell.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Back goes one level up, and only Home leaves the app', () {
    expect(AppShell.backFrom('/'), isNull);
    expect(AppShell.backFrom('/alerts'), '/');
    expect(AppShell.backFrom('/papers/abc'), '/papers');
    expect(AppShell.backFrom('/papers/abc/changed'), '/papers/abc');
    expect(AppShell.backFrom('/settings/places'), '/settings');
  });
}

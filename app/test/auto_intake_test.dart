import 'dart:io';

import 'package:docuveil/data/auto_intake.dart';
import 'package:docuveil/data/sample_data.dart';
import 'package:docuveil/data/vault.dart';
import 'package:docuveil_engine/docuveil_engine.dart' show DocType;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const marksheet = '''
SYNTHETIC UNIVERSITY OF PUNE
Statement of Marks
Name of the Student : Asha Rajesh Verma
Seat No. : S482913
Semester : II
Date of Birth : 14/07/2001
CGPA : 8.74''';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('docuveil_auto');
    Vault.detach();
    Vault.unreadable = false;
    Vault.docs.value = demoDocs();
    AutoIntake.enabled = true;
    AutoIntake.since = DateTime.now().subtract(const Duration(minutes: 1));
    AutoIntake.found.value = const [];
  });

  tearDown(() {
    AutoIntake.stop();
    tmp.deleteSync(recursive: true);
  });

  File write(String name, String text) => File(p.join(tmp.path, name))..writeAsStringSync(text);
  List<VaultDoc> mine() => Vault.docs.value.where((v) => !v.isDemo).toList();

  test('a new paper is read, its type worked out, and filed as an original', () async {
    final r = await AutoIntake.handle(write('marks.txt', marksheet));
    expect(r, isNotNull);
    expect(r!.outcome, contains('new Marksheet'));
    final saved = mine().single;
    expect(saved.doc.type, DocType.marksheet);
    expect(saved.doc.fields['cgpa'], '8.74');
    expect(saved.copyOf, isNull);
    expect(saved.sourcePath, endsWith('marks.txt'));
    expect(r.paperId, saved.doc.id);
  });

  test('an edited copy is filed as a copy and called tampering, naming the field', () async {
    await AutoIntake.handle(write('marks.txt', marksheet));
    final r = await AutoIntake.handle(write('marks (1).txt', marksheet.replaceFirst('8.74', '9.40')));
    expect(r!.bad, isTrue);
    expect(r.outcome, contains('CGPA'));
    expect(r.outcome, contains('tampering'));
    final copy = mine().singleWhere((v) => v.copyOf != null);
    expect(copy.copyOf, mine().singleWhere((v) => v.copyOf == null).doc.id);
  });

  test('an identical file saved again is not filed twice', () async {
    await AutoIntake.handle(write('marks.txt', marksheet));
    expect(await AutoIntake.handle(write('marks copy.txt', marksheet)), isNull);
    expect(mine(), hasLength(1));
  });

  test('ordinary files are checked but not filed', () async {
    final r = await AutoIntake.handle(write('invoice.txt', 'TAX INVOICE\nInvoice No: INV-20391\nTotal Rs. 469.64'));
    expect(r!.paperId, isNull);
    expect(r.outcome, contains('not one of your paper types'));
    expect(mine(), isEmpty);
  });

  test('an Office file with a macro is flagged', () async {
    final f = File(p.join(tmp.path, 'offer.docm'))
      ..writeAsBytesSync([0x50, 0x4B, 3, 4, ...List.filled(26, 0), ...'word/vbaProject.bin'.codeUnits, ...List.filled(64, 0)]);
    final r = await AutoIntake.handle(f);
    expect(r!.bad, isTrue);
    expect(r.outcome, contains('hidden code'));
  });

  test('files from before watching started, partial downloads and other kinds are skipped', () async {
    final old = write('old.txt', marksheet);
    AutoIntake.since = DateTime.now().add(const Duration(minutes: 1)); // watching started after it
    expect(await AutoIntake.handle(old), isNull);
    expect(await AutoIntake.handle(write('big.crdownload', marksheet)), isNull);
    expect(await AutoIntake.handle(write('song.mp3', 'x')), isNull);
    // The owner can ask for files already there.
    expect(await AutoIntake.handle(old, existing: true), isNotNull);
  });

  test('switched off: nothing is looked at', () async {
    AutoIntake.enabled = false;
    expect(await AutoIntake.handle(write('marks.txt', marksheet)), isNull);
    expect(mine(), isEmpty);
  });
}

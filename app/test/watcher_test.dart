import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:docuveil/data/intake.dart';
import 'package:docuveil/data/sample_data.dart';
import 'package:docuveil/data/vault.dart';
import 'package:docuveil/data/watcher.dart';
import 'package:docuveil/models/models.dart';
import 'package:docuveil_engine/docuveil_engine.dart' show DocType;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const marksheet = '''
SYNTHETIC UNIVERSITY OF PUNE
Name of the Student : Asha Rajesh Verma
Seat No. : S482913
Semester : II
Date of Birth : 14/07/2001
CGPA : 8.74''';

void main() {
  late Directory tmp;
  late File file;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('docuveil_watch');
    file = File(p.join(tmp.path, 'marks.txt'))..writeAsStringSync(marksheet);
    Vault.detach();
    Vault.unreadable = false;
    Vault.docs.value = demoDocs();
    // Add the paper the way the Add flow does, remembering the file.
    final bytes = Uint8List.fromList(utf8.encode(marksheet));
    final d = draftFromText(DocType.marksheet, 'marks.txt', bytes, marksheet)
      ..sourcePath = file.path;
    await Intake.save(d);
  });

  tearDown(() {
    Watcher.stop();
    tmp.deleteSync(recursive: true);
  });

  String originalId() => Vault.docs.value.firstWhere((v) => !v.isDemo && v.copyOf == null).doc.id;

  test('an unchanged file is checked and nothing is recorded', () async {
    expect(Watcher.watched(), hasLength(1));
    expect(await Watcher.checkNow(), 0);
    expect(Watcher.lastChecked, 1);
    expect(Vault.docs.value.where((v) => v.copyOf != null), isEmpty);
    expect(Watcher.missing.value, isEmpty);
  });

  test('an edited file becomes a changed copy, with old and new values', () async {
    file.writeAsStringSync(marksheet.replaceFirst('8.74', '9.40'));
    expect(await Watcher.checkNow(), 1);
    final paper = SampleData.paperById(originalId());
    expect(paper.status, PaperStatus.changed);
    final cgpa = paper.fields.firstWhere((f) => f.isChanged);
    expect(cgpa.was, '8.74');
    expect(cgpa.value, '9.40');
    // The alert for it comes from the paper, like any changed copy.
    expect(SampleData.alerts.where((a) => a.group == 'urgent' && a.paperId == originalId()), isNotEmpty);
  });

  test('the same change is not reported twice', () async {
    file.writeAsStringSync(marksheet.replaceFirst('8.74', '9.40'));
    expect(await Watcher.checkNow(), 1);
    expect(await Watcher.checkNow(), 0);
    expect(Vault.docs.value.where((v) => v.copyOf != null), hasLength(1));
    // A second edit is a new change.
    file.writeAsStringSync(marksheet.replaceFirst('8.74', '9.99'));
    expect(await Watcher.checkNow(), 1);
    expect(Vault.docs.value.where((v) => v.copyOf != null), hasLength(2));
  });

  test('a re-saved file with the same details is recorded as matching', () async {
    file.writeAsStringSync(marksheet.toUpperCase());
    expect(await Watcher.checkNow(), 1);
    expect(SampleData.paperById(originalId()).status, isNot(PaperStatus.changed));
  });

  test('a moved or deleted file is reported, with an alert', () async {
    file.deleteSync();
    expect(await Watcher.checkNow(), 0);
    expect(Watcher.missing.value.single.path, file.path);
    expect(SampleData.alerts.map((a) => a.title), contains('Marksheet file moved or deleted'));
  });

  test('nothing is checked while saved papers cannot be opened', () async {
    file.writeAsStringSync(marksheet.replaceFirst('8.74', '9.40'));
    Vault.unreadable = true;
    expect(await Watcher.checkNow(), 0);
    Vault.unreadable = false;
  });
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:docuveil/data/audit_rows.dart' show buildAuditView;
import 'package:docuveil/data/derived.dart';
import 'package:docuveil/data/intake.dart';
import 'package:docuveil/data/sample_data.dart';
import 'package:docuveil/data/vault.dart';
import 'package:docuveil/data/vault_cipher.dart';
import 'package:docuveil/models/models.dart';
import 'package:docuveil_engine/docuveil_engine.dart'
    show AuditPurpose, DocType, ExtractedDoc, Verdict;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const marksheet = '''
SYNTHETIC UNIVERSITY OF PUNE
Name of the Student : Asha Rajesh Verma
Seat No. : S482913
Semester : II
Date of Birth : 14/07/2001
CGPA : 8.74''';

IntakeDraft draft(String text) => draftFromText(
  DocType.marksheet,
  'marks.pdf',
  Uint8List.fromList(utf8.encode(text)),
  text,
);

void main() {
  sqfliteFfiInit();

  setUp(() => Vault.docs.value = demoDocs());

  test('a second file of the same paper is offered as a copy, a different one is not', () async {
    final original = await Intake.save(draft(marksheet));
    expect(original.copyOf, isNull);
    expect(original.addedAt, isNotNull);

    final same = draft(marksheet.replaceFirst('8.74', '9.40'));
    expect(Intake.likelyOriginal(same)?.doc.id, original.doc.id);
    expect(Intake.candidatesFor(same).first.doc.id, original.doc.id);

    final other = draft(marksheet.replaceFirst('S482913', 'S999999').replaceFirst('Asha Rajesh Verma', 'Ravi Kumar'));
    expect(Intake.likelyOriginal(other), isNull); // not guessed; still offered
    expect(Intake.candidatesFor(other), isNotEmpty);
  });

  test('an edited copy shows up as a change on the original, with old and new values', () async {
    final original = await Intake.save(draft(marksheet));
    final copy = draft(marksheet.replaceFirst('8.74', '9.40'));
    copy.copyOf = original.doc.id;
    expect(Intake.compareWith(original, copy).verdict, Verdict.tampered);
    await Intake.save(copy);

    final paper = SampleData.paperById(original.doc.id);
    expect(paper.id, original.doc.id);
    expect(paper.copies, hasLength(2));
    expect(paper.status, PaperStatus.changed);
    final cgpa = paper.fields.firstWhere((f) => f.isChanged);
    expect(cgpa.was, '8.74');
    expect(cgpa.value, '9.40');
    expect(paper.copies.every((c) => c.addedAt != null), isTrue);
    // The copy is not a paper of its own.
    expect(SampleData.papers.where((p) => p.id == copy.copyOf), hasLength(1));
  });

  test('a matching copy keeps the paper safe', () async {
    final original = await Intake.save(draft(marksheet));
    final copy = draft(marksheet.toUpperCase());
    copy.copyOf = original.doc.id;
    expect(Intake.compareWith(original, copy).verdict, isNot(Verdict.tampered));
    await Intake.save(copy);
    expect(SampleData.paperById(original.doc.id).status, isNot(PaperStatus.changed));
  });

  test('copies are left out of the audit and of the originals list', () async {
    final original = await Intake.save(draft(marksheet));
    final copy = draft(marksheet.replaceFirst('14/07/2001', '15/07/2001'));
    copy.copyOf = original.doc.id;
    await Intake.save(copy);
    expect(Vault.originals.where((v) => v.doc.id == original.doc.id), hasLength(1));
    expect(Vault.originals.where((v) => v.copyOf != null), isEmpty);
    final view = buildAuditView(
      [for (final v in Vault.originals) if (!v.isDemo) v],
      AuditPurpose.general,
    );
    expect(view.papers, ['Marksheet']); // one marksheet, not two
  });

  test('copy links and dates survive in the encrypted store', () async {
    final tmp = Directory.systemTemp.createTempSync('docuveil_copies');
    try {
      final key = VaultCipher.random();
      final path = p.join(tmp.path, 'vault.db');
      var s = await SqliteVaultStore.open(path, cipher: key, factory: databaseFactoryFfi);
      final at = DateTime(2026, 12, 2, 18, 5);
      await s.put(VaultDoc(
        const ExtractedDoc(id: 'copy-1', type: DocType.marksheet, fields: {'cgpa': '9.40'}),
        'This phone',
        fileName: 'copy.pdf',
        copyOf: 'orig-1',
        addedAt: at,
      ));
      await s.close();
      s = await SqliteVaultStore.open(path, cipher: key, factory: databaseFactoryFfi);
      final back = (await s.all()).single;
      expect(back.copyOf, 'orig-1');
      expect(back.addedAt, at);
      await s.close();
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('dates and places read naturally', () {
    expect(friendlyDate(DateTime(2026, 11, 4, 21, 12)), '4 Nov 2026, 9:12 pm');
    expect(friendlyDate(DateTime(2026, 11, 4, 0, 5)), '4 Nov 2026, 12:05 am');
    expect(placeKindOf('This phone'), PlaceKind.phone);
    expect(placeKindOf('Google Drive'), PlaceKind.cloud);
    expect(placeKindOf('This computer'), PlaceKind.laptop);
  });
}

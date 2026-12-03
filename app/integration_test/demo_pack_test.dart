import 'dart:io';

import 'package:docuveil/data/audit_rows.dart';
import 'package:docuveil/data/intake.dart';
import 'package:docuveil/data/ocr_service.dart';
import 'package:docuveil/data/vault.dart';
import 'package:docuveil_engine/docuveil_engine.dart' as e
    show AuditPurpose, DocType, Verdict, scanForHiddenScript;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pdfrx/pdfrx.dart';

/// Checks that each file in demo/ does what demo/README.md says, through
/// the app's real reading, OCR and checking code. Windows only (reads the
/// repo's demo folder):
///   flutter test integration_test/demo_pack_test.dart -d windows
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(pdfrxFlutterInitialize);

  Future<IntakeDraft> read(String file, e.DocType type) {
    final bytes = File('../demo/$file').readAsBytesSync();
    final ext = file.split('.').last;
    return Intake.readBytes(type, file, ext, bytes, OcrEngine.forPlatform());
  }

  testWidgets('step 1: the original marksheet is read', (_) async {
    final d = await read('1_marksheet_original.pdf', e.DocType.marksheet);
    expect(d.fields['cgpa'], '8.74');
    expect(d.fields['seat_number'], 'S482913');
    expect(d.unread, isEmpty);
  });

  testWidgets('step 2: the edited copy is tampering, CGPA 8.74 to 9.40', (_) async {
    Vault.docs.value = demoDocs();
    final original = await Intake.save(await read('1_marksheet_original.pdf', e.DocType.marksheet));
    final copy = await read('2_marksheet_edited.pdf', e.DocType.marksheet);
    expect(Intake.likelyOriginal(copy)?.doc.id, original.doc.id);
    final r = Intake.compareWith(original, copy);
    expect(r.verdict, e.Verdict.tampered);
    expect(r.changes.single.oldValue, '8.74');
    expect(r.changes.single.newValue, '9.40');
  });

  testWidgets('step 3: the photographed re-scan is not tampering', (_) async {
    Vault.docs.value = demoDocs();
    final original = await Intake.save(await read('1_marksheet_original.pdf', e.DocType.marksheet));
    final scan = await read('3_marksheet_rescan.jpg', e.DocType.marksheet);
    final r = Intake.compareWith(original, scan);
    // ignore: avoid_print
    print('re-scan verdict: ${r.verdict.name} ${r.summary()}');
    expect(r.verdict, isNot(e.Verdict.tampered));
  });

  testWidgets('step 5: the audit flags the marksheet DOB and the certificate surname', (_) async {
    Vault.docs.value = demoDocs();
    Vault.samplesChoice = false;
    for (final (f, t) in [
      ('4_aadhaar.pdf', e.DocType.aadhaar),
      ('5_pan.pdf', e.DocType.pan),
      ('6_marksheet_wrong_dob.pdf', e.DocType.marksheet),
      ('7_certificate_spelling.pdf', e.DocType.certificate),
    ]) {
      await Intake.save(await read(f, t));
    }
    final view = buildAuditView(Vault.originals, e.AuditPurpose.panAadhaarLink);
    final dob = view.rows.firstWhere((r) => r.field == 'dob');
    expect(dob.verdict, Verdict.fix);
    expect(view.papers[dob.oddIndex!], 'Marksheet');
    final name = view.rows.firstWhere((r) => r.field == 'name');
    expect(name.verdict, Verdict.look);
    expect(view.papers[name.oddIndex!], 'Certificate');
    Vault.samplesChoice = null;
  });

  testWidgets('step 7: the insurance policy has a renewal date', (_) async {
    final d = await read('8_insurance_expiring.pdf', e.DocType.insurance);
    expect(d.fields['expiry_date'], '20/12/2026');
  });

  testWidgets('step 8: the macro file is flagged', (_) async {
    final bytes = File('../demo/9_offer_letter_with_macro.docm').readAsBytesSync();
    final f = e.scanForHiddenScript('9_offer_letter_with_macro.docm', bytes);
    expect(f.single.what, contains('macro'));
  });
}

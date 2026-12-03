import 'package:docuveil_engine/docuveil_engine.dart';
import 'package:test/test.dart';

void main() {
  test('each paper type is recognised from its printed text', () {
    const papers = {
      DocType.aadhaar: 'GOVERNMENT OF INDIA\nAsha R. Verma\nDOB : 04/07/2001\nFEMALE\n2345 6789 0123',
      DocType.pan: 'INCOME TAX DEPARTMENT\nPermanent Account Number Card\nABCPV1234F\nName\nASHA RAJESH VERMA',
      DocType.marksheet: 'SYNTHETIC UNIVERSITY OF PUNE\nStatement of Marks\nSeat No. : S482913\nCGPA : 8.74',
      DocType.insurance: 'Sample General Insurance\nPolicy Schedule\nPolicy No. : POL48291355\nSum Insured : Rs. 5,00,000',
      DocType.certificate: 'FICTIONAL INSTITUTE OF TECHNOLOGY\nDEGREE CERTIFICATE\nThis is to certify that\nAsha Rajesh Varma',
    };
    for (final e in papers.entries) {
      final g = detectType(e.value);
      expect(g.type, e.key, reason: e.value);
      expect(g.confident, isTrue, reason: e.value);
    }
  });

  test('OCR letter confusions do not hide the type', () {
    final g = detectType('Imaginary Life lnsurance\nPo1icy Number: POL05078725\nSurn Insured: Rs. 500,000\nNorninee: Rohan Khan');
    expect(g.type, DocType.insurance);
    expect(g.confident, isTrue);
  });

  test('ordinary files are not filed as papers', () {
    for (final t in [
      '',
      'TAX INVOICE\nInvoice No: INV-20391\nTotal Rs. 469.64',
      'Offer of Employment\nWe are pleased to offer you the position of Software Engineer.',
      'Unit 3: Operating Systems\nExamination tip: practise numericals.',
    ]) {
      expect(detectType(t).confident, isFalse, reason: t);
    }
  });

  test('passports are recognised, so they are not filed as another type', () {
    final g = detectType('REPUBLIC OF INDIA\nType P Country Code IND\nPassport No. : B0252326\nDate of Expiry : 01/02/2034');
    expect(g.type, DocType.passport);
  });
}

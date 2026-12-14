import 'package:docuveil_engine/docuveil_engine.dart';
import 'package:test/test.dart';

// Synthetic texts only.
const _pan = 'INCOME TAX DEPARTMENT GOVT OF INDIA Permanent Account Number Card ABCDE1234F '
    "Name RAHUL SHARMA Father's Name SURESH SHARMA Date of Birth 05/03/1999";
const _bill = 'Electricity bill consumer number units consumed amount payable Rs 1,240 due date 10/01/2027';
const _rent = 'Rent agreement between landlord and tenant monthly rent Rs 15000 deposit';

void main() {
  group('DocLearner', () {
    test('keeps no digits and no excluded names', () {
      final f = DocLearner.features(_pan, exclude: ['Rahul Sharma', 'Suresh Sharma']);
      expect(f.any((w) => w.contains(RegExp(r'[0-9]'))), isFalse);
      expect(f, isNot(contains('rahul')));
      expect(f, isNot(contains('sharma')));
      expect(f, contains('#pancode'));
      expect(f, contains('income'));
    });

    test('learns labels from examples and predicts them', () {
      final l = DocLearner();
      for (var i = 0; i < 3; i++) {
        l.learn(DocLearner.features(_pan), 'pan');
        l.learn(DocLearner.features(_bill), 'other');
        l.learn(DocLearner.features(_rent), 'rent');
      }
      final g = l.predict(DocLearner.features('Electricity bill units consumed amount payable'))!;
      expect(g.label, 'other');
      expect(g.confident, isTrue);
      expect(l.predict(DocLearner.features('Permanent Account Number income tax'))!.label, 'pan');
    });

    test('unlearn and corrections; survives JSON', () {
      final l = DocLearner()
        ..learn(DocLearner.features(_pan), 'pan')
        ..learn(DocLearner.features(_bill), 'other');
      l.correct(DocLearner.features(_rent), 'rent', previous: null);
      expect(l.docs['rent'], 1);
      l.unlearn(DocLearner.features(_rent), 'rent');
      expect(l.docs.containsKey('rent'), isFalse);
      for (var i = 0; i < 5; i++) {
        l.correct(DocLearner.features(_bill), 'other');
      }
      // The first correction (a label it had never seen) was a miss.
      expect(l.recentAccuracy, closeTo(5 / 6, 1e-9));
      final back = DocLearner.fromJson(l.toJson());
      expect(back.docs, l.docs);
      expect(back.predict(DocLearner.features(_bill))!.label, 'other');
    });

    test('no guess with fewer than two labels', () {
      final l = DocLearner()..learn(DocLearner.features(_pan), 'pan');
      expect(l.predict(DocLearner.features(_pan)), isNull);
    });
  });

  group('classifyQr', () {
    test('UPI payment', () {
      final q = classifyQr('upi://pay?pa=shop@okbank&pn=Sharma%20Stores&am=100');
      expect(q.kind, QrKind.payment);
      expect(q.label, 'Sharma Stores');
    });
    test('Bharat QR merchant name', () {
      final q = classifyQr('00020101021126...5912Demo Traders6005Delhi');
      expect(q.isPayment, isTrue);
      expect(q.label, 'Demo Traders');
    });
    test('payment link', () => expect(classifyQr('https://paytm.me/abc').isPayment, isTrue));
    test('website', () {
      final q = classifyQr('https://www.example.org/page');
      expect(q.kind, QrKind.link);
      expect(q.label, 'example.org');
    });
    test('Wi-Fi keeps the name, not the password', () {
      final q = classifyQr('WIFI:T:WPA;S:HomeNet;P:secret123;;');
      expect(q.kind, QrKind.wifi);
      expect(q.label, 'HomeNet');
    });
    test('contact', () {
      final q = classifyQr('BEGIN:VCARD\nVERSION:3.0\nFN:Asha Rao\nEND:VCARD');
      expect(q.kind, QrKind.contact);
      expect(q.label, 'Asha Rao');
    });
    test('Aadhaar QR keeps nothing', () {
      final q = classifyQr('9' * 400);
      expect(q.kind, QrKind.aadhaar);
      expect(q.label, isEmpty);
    });
    test('plain text', () => expect(classifyQr('hello there').kind, QrKind.text));
  });
}

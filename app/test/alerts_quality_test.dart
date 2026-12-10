import 'package:docuveil/data/copy_check.dart';
import 'package:docuveil/data/derived.dart';
import 'package:docuveil/data/derived_state.dart';
import 'package:docuveil/data/sample_data.dart';
import 'package:docuveil/data/vault.dart';
import 'package:docuveil/data/watcher.dart';
import 'package:docuveil/models/models.dart';
import 'package:docuveil_engine/docuveil_engine.dart' show DocType, ExtractedDoc;
import 'package:flutter_test/flutter_test.dart';

CopySnapshot copy(
  Map<String, String> fields, {
  required bool original,
  String id = 'pan1',
  String place = 'My computer',
  String path = r'C:\Users\a\Downloads\PAN.pdf',
  String sha = 'a',
}) => CopySnapshot(
  kind: PlaceKind.laptop,
  placeName: place,
  path: path,
  sha256: sha,
  doc: ExtractedDoc(id: id, type: DocType.pan, fields: fields),
  original: original,
);

PaperSource pan(String id, List<CopySnapshot> copies) =>
    PaperSource(id: id, title: 'PAN card', shortTitle: 'PAN', copies: copies);

const full = {'name': 'ASHA RAJESH VERMA', 'dob': '04/07/2001', 'id_number': 'ABCPV1234F'};

void main() {
  group('alert wording', () {
    test('a confirmed change names the paper, field, old and new value, file and place', () {
      final src = pan('p', [
        copy(full, original: true, path: r'C:\Docs\PAN_original.pdf'),
        copy({...full, 'dob': '14/07/2001'}, original: false, place: 'Google Drive', path: 'My Drive/PAN_edit.pdf', sha: 'b'),
      ]);
      final a = alertsFrom([checkPaper(src)], const []).single;
      expect(a.group, 'urgent');
      expect(a.title, contains('PAN'));
      expect(a.title, contains('changed'));
      expect(a.text, contains('"04/07/2001"'));
      expect(a.text, contains('"14/07/2001"'));
      expect(a.text, contains('PAN_edit.pdf on Google Drive')); // where it changed
      expect(a.text, contains('PAN_original.pdf on My computer')); // the original
    });

    test('a detail that could not be read is "needs a check", never "changed"', () {
      final src = pan('p', [
        copy(full, original: true),
        // The name could not be read on the copy (a scan or a mis-read label).
        copy({'dob': '04/07/2001', 'id_number': 'ABCPV1234F'}, original: false, sha: 'b'),
      ]);
      final alerts = alertsFrom([checkPaper(src)], const []);
      final a = alerts.firstWhere((x) => x.paperId == 'p' && x.key!.contains('|review|'));
      expect(a.group, 'soon');
      expect(a.title, contains('needs a check'));
      expect(a.title, isNot(contains('changed')));
      expect(a.text, contains('could not be read'));
      expect(alerts.any((x) => x.group == 'urgent'), isFalse);
    });

    test('a field that was a whole label line is never shown as the new value', () {
      // The engine now leaves such a value out; if the copy has no name, the
      // alert must not invent text such as "of Assessee".
      final src = pan('p', [
        copy(full, original: true),
        copy({'dob': '04/07/2001', 'id_number': 'ABCPV1234F'}, original: false, sha: 'b'),
      ]);
      for (final a in alertsFrom([checkPaper(src)], const [])) {
        expect(a.text, isNot(contains('Assessee')));
      }
    });
  });

  group('duplicates and counts', () {
    setUp(() {
      Vault.detach();
      Vault.unreadable = false;
      Vault.samplesChoice = null;
      Vault.docs.value = demoDocs();
      Watcher.missing.value = const [];
      Derived.instance.bind();
    });

    test('two papers of the same type stay separate alerts', () {
      final a = pan('p1', [copy(full, original: true, id: 'p1'), copy({...full, 'dob': '14/07/2001'}, original: false, id: 'p1', sha: 'b')]);
      final b = pan('p2', [copy(full, original: true, id: 'p2'), copy({...full, 'dob': '15/07/2001'}, original: false, id: 'p2', sha: 'c')]);
      final alerts = alertsFrom([checkPaper(a), checkPaper(b)], const []);
      expect(alerts.where((x) => x.group == 'urgent').length, 2);
      expect(alerts.map((x) => x.key).toSet().length, alerts.length);
    });

    test('the same file reported twice for one paper is one alert', () {
      final doc = demoDocs().first;
      Watcher.missing.value = [
        MissingFile(doc, r'C:\gone\x.pdf'),
        MissingFile(doc, r'C:\GONE\x.pdf'),
      ];
      Vault.docs.value = [...Vault.docs.value];
      final missing = SampleData.alerts.where((a) => a.title.contains('moved or deleted'));
      expect(missing.length, 1);
    });

    test('urgent, to-check and reminder counts do not overlap', () {
      final today = DateTime(2026, 11, 4);
      PaperSource policy(String id, String expiry) => PaperSource(
        id: id,
        title: 'Policy',
        shortTitle: 'Policy',
        copies: [
          CopySnapshot(
            kind: PlaceKind.phone,
            placeName: 'Phone',
            path: 'x',
            sha256: id,
            doc: ExtractedDoc(id: id, type: DocType.insurance, fields: {'policy_number': 'P$id', 'expiry_date': expiry}),
            original: true,
          ),
        ],
      );
      final sources = [policy('a', '01/10/2026'), policy('b', '20/11/2026')];
      final alerts = alertsFrom([for (final s in sources) checkPaper(s)], renewalsFrom(sources, today));
      final urgent = alerts.where((a) => a.group == 'urgent');
      final check = alerts.where((a) => a.toCheck);
      final reminders = alerts.where((a) => a.group == 'soon' && a.reminder);
      expect(urgent.length, 1); // the expired one
      expect(reminders.length, 1); // the one coming up
      expect(check.length, 2); // each is a single copy
      expect(urgent.length + check.length + reminders.length, alerts.length);
    });
  });
}

// Scores detectType on rendered or OCR'd documents, plus ordinary texts that
// are none of the paper types (they must not be filed).
//
//   dart run bin/classify_eval.dart ../../dataset/generated/extraction.jsonl \
//       ../../dataset/generated/winocr_heldout/ocr.jsonl
import 'dart:convert';
import 'dart:io';

import 'package:docuveil_engine/docuveil_engine.dart';

/// Texts a person might download that are not one of the paper types.
const others = {
  'invoice': 'TAX INVOICE\nSample Electronics Pvt Ltd\nInvoice No: INV-20391\nDate: 12/03/2026\nItem Qty Rate Amount\nUSB cable 2 199 398\nGST 18% 71.64\nTotal Rs. 469.64',
  'bank statement': 'Account Statement\nSample Bank\nAccount No: XXXXXX4821\nDate Narration Debit Credit Balance\n01/11/2026 UPI/Grocery 540.00 12,410.00\n03/11/2026 Salary 45,000.00 57,410.00',
  'resume': 'Curriculum Vitae\nRiya Sharma\nEmail: riya@example.com\nEducation\nB.Tech, Sample Institute, 2024\nSkills: Python, SQL\nProjects: Weather app',
  'train ticket': 'ELECTRONIC RESERVATION SLIP\nPNR: 4521873610\nTrain No./Name 12127 / SAMPLE EXP\nFrom PUNE to MUMBAI\nPassenger 1 Female 24 CNF/D2/45\nTotal Fare Rs. 215.00',
  'offer letter': 'Offer of Employment\nDear Candidate,\nWe are pleased to offer you the position of Software Engineer.\nYour annual CTC will be Rs. 6,00,000.\nPlease sign and return this letter by 15 December 2026.',
  'lecture notes': 'Unit 3: Operating Systems\nProcess scheduling\nRound robin gives each process a time slice.\nExamination tip: practise numericals on waiting time.',
  'recipe': 'Masala chai\nIngredients: water, milk, tea leaves, ginger, cardamom, sugar\nBoil water with ginger, add tea, then milk. Strain and serve.',
  'electricity bill': 'Sample Electricity Board\nConsumer No: 170234519870\nBill Month: Nov 2026\nUnits consumed: 142\nAmount payable: Rs. 1,045\nDue date: 20/12/2026',
  'rent agreement': 'RENT AGREEMENT\nThis agreement is made between the Owner and the Tenant.\nMonthly rent Rs. 12,000. Security deposit Rs. 24,000.\nThe tenancy shall be for 11 months.',
  'blank photo': '',
};

void main(List<String> args) {
  var total = 0, right = 0, confidentRight = 0, confidentWrong = 0;
  final wrong = <String>[];
  for (final path in args) {
    for (final line in File(path).readAsLinesSync()) {
      if (line.trim().isEmpty) continue;
      final j = jsonDecode(line) as Map<String, dynamic>;
      if (j['doc_type'] == 'passport') continue;
      final want = DocType.values.byName(j['doc_type'] as String);
      final g = detectType(j['text'] as String);
      total++;
      if (g.type == want) right++;
      if (g.confident && g.type == want) confidentRight++;
      if (g.confident && g.type != want) {
        confidentWrong++;
        if (wrong.length < 5) wrong.add('${j['id']} -> ${g.type?.name}');
      }
    }
  }
  print('papers: $total');
  print('  top guess right: ${pct(right, total)}');
  print('  filed without asking, right type: ${pct(confidentRight, total)}');
  print('  filed without asking, WRONG type: ${pct(confidentWrong, total)} $wrong');
  print('  left for the owner to choose: ${pct(total - confidentRight - confidentWrong, total)}');
  var filed = 0;
  for (final e in others.entries) {
    final g = detectType(e.value);
    if (g.confident) {
      filed++;
      print('  other text filed as ${g.type!.name}: ${e.key}');
    }
  }
  print('other texts: ${others.length}, filed as a paper: $filed');
}

String pct(int a, int b) => b == 0 ? '-' : '${(100 * a / b).toStringAsFixed(1)}% ($a)';

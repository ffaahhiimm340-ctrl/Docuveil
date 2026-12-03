import 'dart:io';

import 'package:docuveil/data/auto_intake.dart';
import 'package:docuveil/data/sample_data.dart';
import 'package:docuveil/data/vault.dart';
import 'package:docuveil_engine/docuveil_engine.dart' show DocType;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

/// Live: files dropped into a watched folder are found, read (PDF text and
/// Windows OCR), typed, filed and compared, with nothing pressed. Uses a
/// temporary folder and an in-memory vault, not the owner's.
///   flutter test integration_test/auto_intake_test.dart -d windows
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(pdfrxFlutterInitialize);

  testWidgets('new files in a watched folder are filed by themselves', (_) async {
    final tmp = Directory.systemTemp.createTempSync('docuveil_live');
    Vault.detach();
    Vault.unreadable = false;
    Vault.docs.value = demoDocs();
    AutoIntake.testFolders = [tmp];
    AutoIntake.enabled = true;
    AutoIntake.since = DateTime.now();
    await AutoIntake.start();
    List<VaultDoc> mine() => Vault.docs.value.where((v) => !v.isDemo).toList();

    Future<void> drop(String demoFile, int expectPapers) async {
      File('../demo/$demoFile').copySync(p.join(tmp.path, demoFile));
      final sw = Stopwatch()..start();
      while (mine().length < expectPapers && sw.elapsed < const Duration(seconds: 40)) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      // ignore: avoid_print
      print('$demoFile: ${AutoIntake.found.value.first.outcome} (${sw.elapsedMilliseconds} ms)');
    }

    await drop('1_marksheet_original.pdf', 1);
    expect(mine().single.doc.type, DocType.marksheet);
    await drop('2_marksheet_edited.pdf', 2);
    final edited = AutoIntake.found.value.first;
    expect(edited.bad, isTrue);
    expect(edited.outcome, contains('CGPA'));
    await drop('3_marksheet_rescan.jpg', 3); // a photo: Windows OCR
    expect(AutoIntake.found.value.first.outcome, isNot(contains('tampering')));
    await drop('5_pan.pdf', 4);
    expect(mine().last.doc.type, DocType.pan);
    File('../demo/9_offer_letter_with_macro.docm').copySync(p.join(tmp.path, 'offer.docm'));
    final sw = Stopwatch()..start();
    while (!AutoIntake.found.value.first.name.endsWith('.docm') && sw.elapsed.inSeconds < 20) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    expect(AutoIntake.found.value.first.bad, isTrue);

    AutoIntake.stop();
    AutoIntake.testFolders = null;
    tmp.deleteSync(recursive: true);
  });
}

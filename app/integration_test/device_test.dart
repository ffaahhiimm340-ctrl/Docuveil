import 'dart:convert';
import 'dart:io';

import 'package:docuveil/data/intake.dart';
import 'package:docuveil/data/ocr_service.dart';
import 'package:docuveil/data/pin_lock.dart';
import 'package:docuveil/data/reminders.dart';
import 'package:docuveil/data/vault.dart';
import 'package:docuveil/data/vault_cipher.dart';
import 'package:docuveil/data/watcher.dart';
import 'package:docuveil_engine/docuveil_engine.dart'
    show DocType, ExtractedDoc, normalizeField;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'fixtures.dart';

/// Runs on a real device, with its real OCR, PDF engine, secure storage and
/// database. Synthetic data only.
///   flutter test integration_test/device_test.dart -d DEVICE_ID
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    pdfrxFlutterInitialize();
    if (defaultTargetPlatform == TargetPlatform.windows) {
      ffi.sqfliteFfiInit();
      databaseFactory = ffi.databaseFactoryFfi;
    }
    debugPrint('Testing on: $defaultTargetPlatform');
  });

  testWidgets('this platform has an OCR engine', (_) async {
    expect(OcrEngine.forPlatform(), isNotNull);
  });

  testWidgets('a PDF with a text layer is read', (_) async {
    final bytes = base64.decode(textPdf);
    final d = await Intake.readBytes(DocType.marksheet, 'a.pdf', 'pdf', bytes, OcrEngine.forPlatform());
    expect(d.fromScan, isFalse);
    expect(d.fields['seat_number'], 'S482913');
    expect(d.fields['cgpa'], '8.74');
    expect(d.unread, isEmpty);
  });

  testWidgets('a scanned photo is read by OCR', (_) async {
    final d = await Intake.readBytes(
      DocType.marksheet,
      'scan.jpg',
      'jpg',
      base64.decode(scanJpg),
      OcrEngine.forPlatform(),
    );
    debugPrint('OCR text:\n${d.text}');
    expect(d.problem, isNull);
    expect(d.fromScan, isTrue);
    expect(normalizeField('name', d.fields['name'] ?? ''), normalizeField('name', 'Asha Rajesh Verma'));
    expect(d.fields['seat_number'], 'S482913');
    expect(d.fields['cgpa'], '8.74');
  });

  testWidgets('a PDF that is only a picture falls back to OCR', (_) async {
    final bytes = base64.decode(scannedPdf);
    expect((await pdfText(bytes)).trim(), isEmpty);
    final d = await Intake.readBytes(DocType.marksheet, 's.pdf', 'pdf', bytes, OcrEngine.forPlatform());
    debugPrint('OCR text:\n${d.text}');
    expect(d.fromScan, isTrue);
    expect(d.fields['seat_number'], 'S482913');
    expect(d.fields['cgpa'], '8.74');
  });

  testWidgets('temporary copies of a scan are deleted', (_) async {
    final tmp = await getTemporaryDirectory();
    int scans() => tmp
        .listSync()
        .where((e) => p.basename(e.path).startsWith('docuveil_scan'))
        .length;
    final before = scans();
    await ocrBytes(OcrEngine.forPlatform()!, base64.decode(scanJpg), 'jpg');
    expect(scans(), before);
  });

  testWidgets('secure storage keeps a value', (_) async {
    final store = SecurePinStore();
    await store.write('docuveil_test_value', 'stored');
    expect(await store.read('docuveil_test_value'), 'stored');
    final pin = await VaultCipher.loadOrCreate(store);
    final again = await VaultCipher.loadOrCreate(store);
    expect(await again.open(await pin.seal('x', 'r'), 'r'), 'x');
  });

  testWidgets('reminders reach the system schedule', (_) async {
    await Reminders.init();
    final far = DateTime.now().add(const Duration(days: 200));
    await Vault.add(
      VaultDoc(
        ExtractedDoc(
          id: 'insurance-reminder-test',
          type: DocType.insurance,
          fields: {'expiry_date': '${far.day}/${far.month}/${far.year}'},
        ),
        'Test',
      ),
    );
    ReminderPrefs.days30 = true;
    ReminderPrefs.days7 = true;
    ReminderPrefs.days1 = false;
    final n = await Reminders.reschedule(askPermission: false);
    expect(n, 2);
    if (defaultTargetPlatform == TargetPlatform.android) {
      expect(await Reminders.pendingCount(), 2);
    }
    ReminderPrefs.days7 = false;
    expect(await Reminders.reschedule(askPermission: false), 1);
    // Leave the device as it was: nothing scheduled by this test.
    Vault.docs.value = demoDocs();
    expect(await Reminders.reschedule(askPermission: false), 0);
  });

  testWidgets('editing a watched file is noticed without pressing anything (desktop)', (_) async {
    if (!Watcher.supported) return; // phones cannot watch other apps' files
    final dir = await Directory.systemTemp.createTemp('docuveil_live');
    try {
      const text = 'Name of the Student : Asha Verma\nSeat No. : S482913\nCGPA : 8.74';
      final file = File(p.join(dir.path, 'marks.txt'))..writeAsStringSync(text);
      Vault.docs.value = demoDocs();
      final d = draftFromText(DocType.marksheet, 'marks.txt', utf8.encode(text), text)
        ..sourcePath = file.path;
      await Intake.save(d);
      await Watcher.start();
      file.writeAsStringSync(text.replaceFirst('8.74', '9.40'));
      var copies = 0;
      for (var i = 0; i < 20 && copies == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        copies = Vault.docs.value.where((v) => v.copyOf != null).length;
      }
      expect(copies, 1, reason: 'the folder watch should have triggered a check');
    } finally {
      Watcher.stop();
      Vault.docs.value = demoDocs();
      await dir.delete(recursive: true);
    }
  });

  testWidgets('the encrypted database works, and its file shows no plain text', (_) async {
    final base = await getTemporaryDirectory();
    final dir = await base.createTemp('docuveil_it');
    try {
      final path = p.join(dir.path, 'vault.db');
      final key = VaultCipher.random();
      final s = await SqliteVaultStore.open(path, cipher: key);
      await s.put(
        const VaultDoc(
          ExtractedDoc(
            id: 'aadhaar-x',
            type: DocType.aadhaar,
            fields: {'name': 'Asha Rajesh Verma'},
          ),
          'Phone',
        ),
      );
      await s.close();
      final raw = latin1.decode(File(path).readAsBytesSync(), allowInvalid: true);
      expect(raw.contains('Asha'), isFalse);
      final again = await SqliteVaultStore.open(path, cipher: key);
      expect((await again.all()).single.doc.fields['name'], 'Asha Rajesh Verma');
      await again.close();
    } finally {
      await dir.delete(recursive: true);
    }
  });
}

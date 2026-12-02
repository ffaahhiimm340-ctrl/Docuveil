import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:docuveil/data/backup.dart';
import 'package:docuveil/data/pin_lock.dart';
import 'package:docuveil/data/sync_service.dart';
import 'package:docuveil/data/vault.dart';
import 'package:docuveil/data/vault_cipher.dart';
import 'package:docuveil_engine/docuveil_engine.dart' show DocType, ExtractedDoc;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const rounds = 10; // real backups use 100,000; tests only check the logic

VaultDoc doc(String id, {String? copyOf, String cgpa = '8.74'}) => VaultDoc(
  ExtractedDoc(
    id: id,
    type: DocType.marksheet,
    fields: {'name': 'Asha Verma', 'cgpa': cgpa},
    text: 'MARKSHEET Asha Verma',
  ),
  'My phone',
  fileName: '$id.pdf',
  copyOf: copyOf,
  addedAt: DateTime(2026, 12, 2, 18),
);

void main() {
  sqfliteFfiInit();

  setUp(() async {
    PinLock.reset();
    SyncService.instance = SyncService(store: MemoryPinStore());
    await SyncService.instance.load();
    Vault.unreadable = false;
    Vault.detach();
    Vault.docs.value = demoDocs();
  });

  test('recovery codes are long, readable, and accepted however typed', () {
    final c = Backup.newRecoveryCode(Random(1));
    expect(c, matches(RegExp(r'^([A-Z2-9]{4}-){4}[A-Z2-9]{4}$')));
    expect(c.contains(RegExp('[01IOL]')), isFalse);
    expect(Backup.newRecoveryCode(), isNot(Backup.newRecoveryCode()));
  });

  test('a backup restores papers, copies, settings and the device link', () async {
    await Vault.add(doc('m1'));
    await Vault.add(doc('m1-copy', copyOf: 'm1', cgpa: '9.40'));
    await Vault.saveMeta('profile', {'name': 'Omkar', 'device': 'My phone'});
    final link = await SyncService.instance.secretOrCreate();
    final code = Backup.newRecoveryCode();
    final file = await Backup.create(code, rounds: rounds);

    // Nothing readable in the file.
    final raw = utf8.decode(file);
    for (final plain in ['Asha', 'm1-copy', '9.40', 'Omkar', link.encode()]) {
      expect(raw.contains(plain), isFalse, reason: plain);
    }

    // A fresh device: empty vault, no link.
    Vault.docs.value = demoDocs();
    SyncService.instance = SyncService(store: MemoryPinStore());
    await SyncService.instance.load();
    await Vault.saveMeta('profile', null);

    final r = await Backup.restore(file, code.toLowerCase().replaceAll('-', ' '));
    expect(r.papers, 1);
    expect(r.copies, 1);
    final copy = Vault.docs.value.firstWhere((d) => d.doc.id == 'm1-copy');
    expect(copy.copyOf, 'm1');
    expect(copy.doc.fields['cgpa'], '9.40');
    expect(copy.addedAt, DateTime(2026, 12, 2, 18));
    expect(await Vault.readMeta('profile'), {'name': 'Omkar', 'device': 'My phone'});
    expect(SyncService.instance.secret!.checkCode, link.checkCode);
  });

  test('a wrong code or a damaged file is refused, not half-restored', () async {
    await Vault.add(doc('m1'));
    final code = Backup.newRecoveryCode();
    final file = await Backup.create(code, rounds: rounds);
    Vault.docs.value = demoDocs();

    expect(
      () => Backup.restore(file, Backup.newRecoveryCode()),
      throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('wrong'))),
    );
    final outer = jsonDecode(utf8.decode(file)) as Map<String, dynamic>;
    final sealed = base64.decode(outer['sealed'] as String);
    sealed[sealed.length ~/ 2] ^= 1;
    outer['sealed'] = base64.encode(sealed);
    expect(
      () => Backup.restore(Uint8List.fromList(utf8.encode(jsonEncode(outer))), code),
      throwsFormatException,
    );
    expect(
      () => Backup.restore(Uint8List.fromList(utf8.encode('hello')), code),
      throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('not a Docuveil'))),
    );
    expect(Vault.docs.value.where((d) => !d.isDemo), isEmpty);
  });

  test('sample papers are not put in a backup', () async {
    final code = Backup.newRecoveryCode();
    final file = await Backup.create(code, rounds: rounds);
    final r = await Backup.restore(file, code);
    expect(r.papers + r.copies, 0);
  });

  test('erasing removes papers, settings, the PIN and the link', () async {
    final tmp = Directory.systemTemp.createTempSync('docuveil_erase');
    try {
      final path = p.join(tmp.path, 'vault.db');
      final s = await SqliteVaultStore.open(path, cipher: VaultCipher.random(), factory: databaseFactoryFfi);
      await Vault.attach(s);
      await Vault.add(doc('m1'));
      await Vault.saveMeta('profile', {'name': 'Omkar'});
      await PinLock.load(MemoryPinStore());
      await PinLock.setPin('123456', rounds: rounds);
      await SyncService.instance.secretOrCreate();

      await Vault.eraseAll();
      expect(Vault.docs.value.every((d) => d.isDemo), isTrue);
      expect(await s.all(), isEmpty);
      expect(await Vault.readMeta('profile'), isNull);
      expect(PinLock.isSet, isFalse);
      expect(SyncService.instance.isPaired, isFalse);
      await s.close();
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  test('a vault that cannot be opened refuses new papers until erased', () async {
    Vault.unreadable = true;
    expect(() => Vault.add(doc('m1')), throwsStateError);
    var reopened = false;
    Vault.reopen = () async => reopened = true;
    await Vault.eraseAll();
    expect(Vault.unreadable, isFalse);
    expect(reopened, isTrue);
    Vault.reopen = null;
  });
}

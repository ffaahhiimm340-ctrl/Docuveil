import 'package:docuveil/data/library.dart';
import 'package:docuveil/data/lockdown.dart';
import 'package:docuveil/data/profile.dart';
import 'package:docuveil/data/vault.dart';
import 'package:flutter_test/flutter_test.dart';

// Synthetic names only.
void main() {
  tearDown(() {
    Profile.name = '';
    Vault.dbPath = null;
  });

  test('a library item survives JSON', () {
    final i = LibItem(
      path: r'C:\Users\x\Downloads\card.png',
      size: 1234,
      modified: 99,
      cat: LibCat.pan,
      holder: 'RAHUL KUMAR SHARMA',
      by: 'you',
      mine: true,
      mineByOwner: true,
      trainedAs: 'pan',
      sha: 'abc',
    );
    final back = LibItem.fromJson(i.toJson())!;
    expect(back.cat, LibCat.pan);
    expect(back.holder, i.holder);
    expect(back.by, 'you');
    expect(back.mine, isTrue);
    expect(back.mineByOwner, isTrue);
    expect(back.trainedAs, 'pan');
  });

  test('titles name the person, the owner by their own name', () {
    Profile.name = 'Rahul Kumar Sharma';
    final mine = LibItem(path: 'a/scan001.jpg', size: 1, modified: 1, cat: LibCat.aadhaar, holder: 'R. K. Sharma');
    mine.mine = Library.isOwner(mine.holder);
    expect(mine.mine, isTrue);
    expect(Library.title(mine), 'Rahul Kumar Sharma');

    final other = LibItem(path: 'a/IMG_22.jpg', size: 1, modified: 1, cat: LibCat.aadhaar, holder: 'ASHA VERMA');
    other.mine = Library.isOwner(other.holder);
    expect(other.mine, isFalse);
    expect(Library.title(other), 'Asha Verma');

    final unread = LibItem(path: 'a/x.pdf', size: 1, modified: 1, cat: LibCat.pan);
    expect(Library.title(unread), 'Name not readable');

    final qr = LibItem(path: 'a/q.png', size: 1, modified: 1, cat: LibCat.qrPayment, qrKind: 'Payment (UPI)', qrLabel: 'Sharma Stores');
    expect(Library.title(qr), 'Sharma Stores');
  });

  test('no owner name means no guess', () {
    expect(Library.isOwner('Asha Verma'), isNull);
    Profile.name = 'Asha Verma';
    expect(Library.isOwner(''), isNull);
  });

  test('failsafe guards the vault files only', () {
    Vault.dbPath = r'C:\Users\x\AppData\Roaming\com.docuveil\docuveil\vault.db';
    expect(Lockdown.isGuarded(r'C:\Users\x\AppData\Roaming\com.docuveil\docuveil\vault.db'), isTrue);
    expect(Lockdown.isGuarded(r'C:\Users\x\AppData\Roaming\com.docuveil\docuveil\vault.db-journal'), isTrue);
    expect(Lockdown.isGuarded(r'C:\Users\x\AppData\Roaming\com.docuveil\docuveil\flutter_secure_storage.dat'), isTrue);
    expect(Lockdown.isGuarded(r'C:\Users\x\AppData\Roaming\com.docuveil\docuveil\activity\open-now.json'), isFalse);
    expect(Lockdown.isGuarded(r'C:\Users\x\Downloads\vault.db'), isFalse);
  });

  test('allowed programs do not trigger the failsafe', () async {
    Lockdown.vaultTouched(r'C:\ProgramData\Microsoft\Windows Defender\Platform\MsMpEng.exe', 'used');
    Lockdown.vaultTouched(r'C:\Users\x\docuveil.exe', 'wrote');
    expect(Lockdown.active.value, isFalse);
  });
}

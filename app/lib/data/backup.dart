import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:docuveil_engine/docuveil_engine.dart' show DocType, ExtractedDoc;

import 'pin_lock.dart' show PinLock;
import 'sync_service.dart';
import 'vault.dart';

/// What a restore brought back.
class RestoreResult {
  const RestoreResult(this.papers, this.copies);

  final int papers;
  final int copies;
}

/// An encrypted backup file of the vault, opened only with a recovery code
/// the owner writes down. The code is never stored by Docuveil, so a lost
/// code means the backup cannot be opened, by anyone.
class Backup {
  Backup._();

  static const format = 'docuveil-backup';
  static const _metaKeys = [
    'profile',
    'done_steps',
    'safety_reports',
    'reminder_prefs',
    'show_samples',
  ];

  /// Letters and digits that are hard to confuse when written by hand.
  static const _alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

  /// A fresh recovery code: 20 characters (about 98 bits), in groups of four.
  static String newRecoveryCode([Random? random]) {
    final r = random ?? Random.secure();
    final chars = [for (var i = 0; i < 20; i++) _alphabet[r.nextInt(_alphabet.length)]];
    return [for (var i = 0; i < 20; i += 4) chars.sublist(i, i + 4).join()].join('-');
  }

  /// Accepts the code however it was typed: case, spaces and dashes ignored.
  static String _normalise(String code) =>
      code.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');

  static final _aes = AesGcm.with256bits();

  static Future<SecretKey> _key(String code, List<int> salt, int rounds) async =>
      SecretKey(PinLock.derive(_normalise(code), salt, rounds));

  /// The backup file's bytes.
  static Future<Uint8List> create(String code, {int rounds = PinLock.iterations}) async {
    final docs = [
      for (final d in Vault.docs.value)
        if (!d.isDemo)
          {
            'id': d.doc.id,
            'doc_type': d.doc.type.name,
            'fields': d.doc.fields,
            'text': d.doc.text,
            'location': d.location,
            'file_name': d.fileName,
            'copy_of': d.copyOf,
            'added_at': d.addedAt?.millisecondsSinceEpoch,
            'source_path': d.sourcePath,
            'sha256': d.sha256,
          },
    ];
    final meta = {for (final k in _metaKeys) k: await Vault.readMeta(k)};
    final payload = jsonEncode({
      'docs': docs,
      'meta': meta,
      'pairing': SyncService.instance.secret?.encode(),
      'relay': SyncService.instance.relayUrl,
    });
    final r = Random.secure();
    final salt = [for (var i = 0; i < 16; i++) r.nextInt(256)];
    final box = await _aes.encrypt(
      utf8.encode(payload),
      secretKey: await _key(code, salt, rounds),
      aad: utf8.encode(format),
    );
    return Uint8List.fromList(utf8.encode(jsonEncode({
      'format': format,
      'version': 1,
      'salt': base64.encode(salt),
      'rounds': rounds,
      'sealed': base64.encode(box.concatenation()),
    })));
  }

  /// Bring a backup's papers and settings into this vault. Papers already
  /// here are kept; ones in the backup with the same id are replaced.
  /// Throws [FormatException] for a wrong code or a damaged file.
  static Future<RestoreResult> restore(Uint8List file, String code) async {
    final Map<String, dynamic> outer;
    try {
      outer = jsonDecode(utf8.decode(file)) as Map<String, dynamic>;
    } catch (_) {
      throw const FormatException('This is not a Docuveil backup file.');
    }
    if (outer['format'] != format) {
      throw const FormatException('This is not a Docuveil backup file.');
    }
    final String plain;
    try {
      final key = await _key(code, base64.decode(outer['salt'] as String), outer['rounds'] as int);
      final box = SecretBox.fromConcatenation(
        base64.decode(outer['sealed'] as String),
        nonceLength: _aes.nonceLength,
        macLength: _aes.macAlgorithm.macLength,
      );
      plain = utf8.decode(await _aes.decrypt(box, secretKey: key, aad: utf8.encode(format)));
    } on SecretBoxAuthenticationError {
      throw const FormatException('The recovery code is wrong, or the file is damaged.');
    }
    final data = jsonDecode(plain) as Map<String, dynamic>;
    var papers = 0, copies = 0;
    for (final d in (data['docs'] as List).cast<Map<String, dynamic>>()) {
      await Vault.add(
        VaultDoc(
          ExtractedDoc(
            id: d['id'] as String,
            type: DocType.values.byName(d['doc_type'] as String),
            fields: Map<String, String>.from(d['fields'] as Map),
            text: d['text'] as String,
          ),
          d['location'] as String,
          fileName: d['file_name'] as String?,
          copyOf: d['copy_of'] as String?,
          addedAt: d['added_at'] == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(d['added_at'] as int),
          sourcePath: d['source_path'] as String?,
          sha256: d['sha256'] as String?,
        ),
      );
      d['copy_of'] == null ? papers++ : copies++;
    }
    final meta = (data['meta'] as Map).cast<String, Object?>();
    for (final e in meta.entries) {
      if (e.value != null) await Vault.saveMeta(e.key, e.value);
    }
    final pairing = data['pairing'] as String?;
    if (pairing != null) await SyncService.instance.join(pairing);
    final relay = data['relay'] as String?;
    if (relay != null && relay.isNotEmpty) await SyncService.instance.setRelayUrl(relay);
    return RestoreResult(papers, copies);
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:docuveil_engine/docuveil_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'pin_lock.dart';
import 'reminders.dart';
import 'sync_service.dart';
import 'vault_cipher.dart';

/// A document the vault knows about, plus where its copy lives.
class VaultDoc {
  const VaultDoc(
    this.doc,
    this.location, {
    this.fileName,
    this.copyOf,
    this.addedAt,
    this.sourcePath,
    this.sha256,
  });

  /// Where the file is on this computer, for the watcher. Null on Android,
  /// where apps only get a temporary copy, and for photos.
  final String? sourcePath;

  /// SHA-256 of the file's bytes when it was added.
  final String? sha256;

  final ExtractedDoc doc;
  final String location;

  /// For a copy: the id of the original it was checked against. Null for an
  /// original, which is the owner's trusted baseline.
  final String? copyOf;

  /// When the owner added it; null for papers from before this was recorded.
  final DateTime? addedAt;

  /// Name of the file it was read from, when the owner added it.
  final String? fileName;

  /// The synthetic sample papers, as opposed to ones the owner added.
  bool get isDemo => doc.id.startsWith('demo-');
}

abstract class VaultStore {
  Future<List<VaultDoc>> all();
  Future<void> put(VaultDoc d);

  /// App state (choices, ticked steps): JSON-encodable values.
  Future<Object?> readMeta(String key);
  Future<void> saveMeta(String key, Object? value);

  /// Delete every paper and every saved setting.
  Future<void> clear();
}

class MemoryVaultStore implements VaultStore {
  final _docs = <String, VaultDoc>{};

  @override
  Future<List<VaultDoc>> all() async => _docs.values.toList();

  @override
  Future<void> put(VaultDoc d) async => _docs[d.doc.id] = d;

  final _meta = <String, Object?>{};

  @override
  Future<Object?> readMeta(String key) async => _meta[key];

  @override
  Future<void> saveMeta(String key, Object? value) async => _meta[key] = value;

  @override
  Future<void> clear() async {
    _docs.clear();
    _meta.clear();
  }
}

/// SQLite-backed store. Every record is encrypted with [VaultCipher]; the
/// database holds only keyed row names and sealed records.
class SqliteVaultStore implements VaultStore {
  SqliteVaultStore._(this._db, this._cipher);

  final Database _db;
  final VaultCipher _cipher;

  /// [factory] lets tests pass the FFI factory; [path] may be
  /// `inMemoryDatabasePath`. A database from an older version has its plain
  /// rows encrypted and the old data removed from the file.
  static Future<SqliteVaultStore> open(
    String path, {
    required VaultCipher cipher,
    DatabaseFactory? factory,
  }) async {
    final f = factory ?? databaseFactory;
    var migrated = false;
    final db = await f.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 4,
        onCreate: (db, _) async {
          await _createSealed(db, 'docs');
          await _createSealed(db, 'meta');
        },
        onUpgrade: (db, from, _) async {
          if (from < 4) await _createSealed(db, 'meta');
          if (from >= 3) return; // already encrypted
          final hasFileName = from >= 2;
          await _createSealed(db, 'docs_sealed');
          for (final r in await db.query('docs')) {
            await _insert(
              db,
              'docs_sealed',
              cipher,
              id: r['id'] as String,
              record: {
                'id': r['id'],
                'doc_type': r['doc_type'],
                'location': r['location'],
                'fields': r['fields'],
                'text': r['text'],
                'file_name': hasFileName ? r['file_name'] : null,
              },
            );
          }
          await db.execute('DROP TABLE docs');
          await db.execute('ALTER TABLE docs_sealed RENAME TO docs');
          migrated = true;
        },
      ),
    );
    // Removes the old plain text from the file; not allowed in a transaction.
    if (migrated) await db.execute('VACUUM');
    return SqliteVaultStore._(db, cipher);
  }

  static Future<void> _createSealed(DatabaseExecutor db, String table) =>
      db.execute('CREATE TABLE $table (row TEXT PRIMARY KEY, sealed TEXT NOT NULL)');

  static Future<void> _insert(
    DatabaseExecutor db,
    String table,
    VaultCipher cipher, {
    required String id,
    required Map<String, Object?> record,
  }) async {
    final row = cipher.rowName(id);
    await db.insert(table, {
      'row': row,
      'sealed': await cipher.seal(jsonEncode(record), row),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static String pathIn(String dir) => p.join(dir, 'vault.db');

  /// Android reads at most about 2 MB of one row at a time ("Row too big to
  /// fit into CursorWindow"), so a long record is read in pieces.
  static const _piece = 500000;

  Future<String> _sealedOf(String table, String row, int length) async {
    if (length <= _piece) {
      final r = await _db.query(table, columns: ['sealed'], where: 'row = ?', whereArgs: [row]);
      return r.single['sealed'] as String;
    }
    final out = StringBuffer();
    for (var at = 1; at <= length; at += _piece) {
      final r = await _db.rawQuery(
        'SELECT substr(sealed, ?, ?) AS part FROM $table WHERE row = ?',
        [at, _piece, row],
      );
      out.write(r.single['part'] as String);
    }
    return out.toString();
  }

  @override
  Future<List<VaultDoc>> all() async {
    final out = <VaultDoc>[];
    for (final r in await _db.rawQuery('SELECT row, length(sealed) AS n FROM docs')) {
      final row = r['row'] as String;
      final sealed = await _sealedOf('docs', row, r['n'] as int);
      final record = jsonDecode(await _cipher.open(sealed, row)) as Map<String, dynamic>;
      out.add(
        VaultDoc(
          ExtractedDoc(
            id: record['id'] as String,
            type: DocType.values.byName(record['doc_type'] as String),
            fields: Map<String, String>.from(
              jsonDecode(record['fields'] as String) as Map,
            ),
            text: record['text'] as String,
          ),
          record['location'] as String,
          fileName: record['file_name'] as String?,
          copyOf: record['copy_of'] as String?,
          addedAt: record['added_at'] == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(record['added_at'] as int),
          sourcePath: record['source_path'] as String?,
          sha256: record['sha256'] as String?,
        ),
      );
    }
    out.sort((a, b) => a.doc.id.compareTo(b.doc.id));
    return out;
  }

  @override
  Future<void> put(VaultDoc d) => _insert(
    _db,
    'docs',
    _cipher,
    id: d.doc.id,
    record: {
      'id': d.doc.id,
      'doc_type': d.doc.type.name,
      'location': d.location,
      'fields': jsonEncode(d.doc.fields),
      // A paper's text is short; a long file (a book picked by mistake) would
      // only make the record slow to read.
      'text': d.doc.text.length > maxText ? d.doc.text.substring(0, maxText) : d.doc.text,
      'file_name': d.fileName,
      'copy_of': d.copyOf,
      'added_at': d.addedAt?.millisecondsSinceEpoch,
      'source_path': d.sourcePath,
      'sha256': d.sha256,
    },
  );

  /// Most text kept per paper.
  static const maxText = 100000;

  @override
  Future<Object?> readMeta(String key) async {
    final row = _cipher.rowName('meta|$key');
    final rows = await _db.rawQuery('SELECT length(sealed) AS n FROM meta WHERE row = ?', [row]);
    if (rows.isEmpty) return null;
    return jsonDecode(await _cipher.open(await _sealedOf('meta', row, rows.single['n'] as int), row));
  }

  @override
  Future<void> saveMeta(String key, Object? value) async {
    final row = _cipher.rowName('meta|$key');
    await _db.insert('meta', {
      'row': row,
      'sealed': await _cipher.seal(jsonEncode(value), row),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> clear() async {
    await _db.delete('docs');
    await _db.delete('meta');
    await _db.execute('VACUUM'); // removes the deleted records from the file
  }

  Future<void> close() => _db.close();
}

/// The vault the screens read. Starts with the demo papers so the app works
/// before any database is attached (and in widget tests).
class Vault {
  Vault._();

  static final ValueNotifier<List<VaultDoc>> docs = ValueNotifier(demoDocs());

  static VaultStore? _store;

  /// The saved papers on this device could not be opened (for example the
  /// key in secure storage was lost). Nothing is written in that state.
  static bool unreadable = false;

  /// Where the database file is, so an unreadable one can be deleted.
  static String? dbPath;

  /// Opens a fresh store after an unreadable one is erased (set at start-up).
  static Future<void> Function()? reopen;

  /// Forget the attached store without touching it (tests, and the
  /// background job before it closes its own connection).
  static void detach() => _store = null;

  /// Failsafe: close the database and forget the decrypted papers and the
  /// key (it lives in the store's cipher). [reopen] opens it again.
  static Future<void> seal() async {
    final s = _store;
    _store = null;
    docs.value = const [];
    if (s is SqliteVaultStore) await s.close();
  }

  /// Delete everything on this device: papers, settings, PIN and device link.
  static Future<void> eraseAll() async {
    await _store?.clear();
    final path = dbPath;
    if (_store == null && path != null) {
      for (final p in [path, '$path-journal', '$path-wal', '$path-shm']) {
        final f = File(p);
        if (f.existsSync()) f.deleteSync();
      }
    }
    await _memory.clear();
    final wasUnreadable = unreadable;
    unreadable = false;
    samplesChoice = null;
    docs.value = demoDocs();
    if (wasUnreadable && _store == null) await reopen?.call();
    await PinLock.erase();
    await SyncService.instance.forget();
    await Reminders.reschedule();
  }

  /// The owner's trusted baselines, without copies. The audit and sync use
  /// these, so a copy is never counted as a second paper.
  static List<VaultDoc> get originals => [
    for (final d in docs.value)
      if (d.copyOf == null && (showSamples || !d.isDemo)) d,
  ];

  /// The owner's own choice about sample papers; null means "automatic".
  static bool? samplesChoice;

  /// Sample papers show until the owner has papers of their own, unless they
  /// turn them on or off in Settings.
  static bool get showSamples =>
      samplesChoice ?? !docs.value.any((d) => !d.isDemo);

  static Future<void> loadSamplesChoice() async {
    final v = await readMeta('show_samples');
    samplesChoice = v is bool ? v : null;
  }

  static Future<void> setSamplesChoice(bool show) async {
    samplesChoice = show;
    await saveMeta('show_samples', show);
    // Sample papers (and their alerts) appear or go: tell the listeners.
    docs.value = [...docs.value];
  }

  /// Read the papers again from the database. Another process (the Android
  /// background job) writes the same file while the app is closed or in the
  /// background, so the app calls this when it comes back to the front.
  static Future<void> refresh() async {
    final store = _store;
    if (store == null || unreadable) return;
    final stored = await store.all();
    if (stored.isEmpty) return;
    final now = docs.value;
    final same = stored.length == now.length &&
        [for (final d in stored) '${d.doc.id}|${d.sha256}|${d.addedAt}'].join(',') ==
            [for (final d in now) '${d.doc.id}|${d.sha256}|${d.addedAt}'].join(',');
    if (!same) docs.value = stored;
  }
  static final _memory = MemoryVaultStore();

  /// App state, saved with the vault's encryption once a store is attached.
  static Future<Object?> readMeta(String key) =>
      (_store ?? _memory).readMeta(key);
  static Future<void> saveMeta(String key, Object? value) =>
      (_store ?? _memory).saveMeta(key, value);

  /// Save a paper (to the attached store when there is one) and show it.
  static Future<void> add(VaultDoc d) async {
    if (unreadable) {
      throw StateError('Saved papers could not be opened: restore a backup or erase first.');
    }
    await _store?.put(d);
    docs.value = [
      for (final x in docs.value)
        if (x.doc.id != d.doc.id) x,
      d,
    ];
  }

  /// Load from [store]; if it is empty, fill it with the demo papers.
  static Future<void> attach(VaultStore store) async {
    var stored = await store.all();
    _store = store;
    if (stored.isEmpty) {
      for (final d in demoDocs()) {
        await store.put(d);
      }
      stored = await store.all();
    }
    docs.value = stored;
  }
}

/// Synthetic sample person from the design (Asha Verma). Not real data.
List<VaultDoc> demoDocs() => const [
  VaultDoc(
    ExtractedDoc(
      id: 'demo-aadhaar',
      type: DocType.aadhaar,
      fields: {
        'name': 'Asha R. Verma',
        'dob': '04 Jul 2001',
        'father_name': 'Rajesh Verma',
      },
    ),
    'Phone',
  ),
  VaultDoc(
    ExtractedDoc(
      id: 'demo-pan',
      type: DocType.pan,
      fields: {
        'name': 'Asha Rajesh Verma',
        'dob': '04 Jul 2001',
        'father_name': 'R Verma',
      },
    ),
    'Laptop',
  ),
  VaultDoc(
    ExtractedDoc(
      id: 'demo-marksheet',
      type: DocType.marksheet,
      fields: {
        'name': 'Asha Rajesh Verma',
        'dob': '14 Jul 2001',
        'father_name': 'Rajesh Verma',
      },
    ),
    'Drive',
  ),
  VaultDoc(
    ExtractedDoc(
      id: 'demo-certificate',
      type: DocType.certificate,
      fields: {'name': 'Asha Rajesh Varma'},
    ),
    'Laptop',
  ),
];

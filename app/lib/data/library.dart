import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' as hash;
import 'package:docuveil_engine/docuveil_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:zxing2/qrcode.dart';

import 'auto_intake.dart';
import 'intake.dart';
import 'ocr_service.dart';
import 'profile.dart';
import 'vault.dart';

/// The folders documents are sorted into.
enum LibCat {
  aadhaar('Aadhaar', 'aadhaar'),
  pan('PAN', 'pan'),
  passport('Passport', 'passport'),
  marksheet('Marksheets', 'marksheet'),
  insurance('Insurance', 'insurance'),
  certificate('Certificates', 'certificate'),
  qrPayment('Payment QR codes', 'qr_payment'),
  qrOther('Other QR codes', 'qr_other'),
  other('Other documents', 'other'),

  /// "Not a document": hidden, and learned as such.
  none('Not a document', 'none');

  const LibCat(this.label, this.id);
  final String label;
  final String id;

  static LibCat? byId(String? id) {
    for (final c in values) {
      if (c.id == id) return c;
    }
    return null;
  }

  static LibCat ofType(DocType t) => switch (t) {
        DocType.aadhaar => aadhaar,
        DocType.pan => pan,
        DocType.passport => passport,
        DocType.marksheet => marksheet,
        DocType.insurance => insurance,
        DocType.certificate => certificate,
      };

  DocType? get type => switch (this) {
        aadhaar => DocType.aadhaar,
        pan => DocType.pan,
        passport => DocType.passport,
        marksheet => DocType.marksheet,
        insurance => DocType.insurance,
        certificate => DocType.certificate,
        _ => null,
      };

  bool get isQr => this == qrPayment || this == qrOther;
}

/// One file found in the owner's folders, and what it is.
class LibItem {
  LibItem({
    required this.path,
    required this.size,
    required this.modified,
    required this.cat,
    this.holder = '',
    this.qrKind,
    this.qrLabel = '',
    this.by = 'rules',
    this.mine,
    this.mineByOwner = false,
    this.trainedAs,
    this.sha = '',
  });

  final String path;
  int size;
  int modified;
  LibCat cat;

  /// Whose document it is, as printed on it (empty when not readable).
  String holder;
  String? qrKind;
  String qrLabel;

  /// How [cat] was decided: rules, learned, saved (one of the owner's saved
  /// papers) or you (the owner said so).
  String by;

  /// The owner's own document; null when there is no name to compare.
  bool? mine;
  bool mineByOwner;

  /// The label this file taught the learner, so it can be taken back.
  String? trainedAs;
  String sha;

  String get fileName => p.basename(path);

  Map<String, Object?> toJson() => {
        'p': path,
        's': size,
        'm': modified,
        'c': cat.id,
        if (holder.isNotEmpty) 'h': holder,
        if (qrKind != null) 'qk': qrKind,
        if (qrLabel.isNotEmpty) 'ql': qrLabel,
        'b': by,
        if (mine != null) 'mi': mine,
        if (mineByOwner) 'mo': true,
        if (trainedAs != null) 't': trainedAs,
        if (sha.isNotEmpty) 'sh': sha,
      };

  static LibItem? fromJson(Map<String, Object?> j) {
    final cat = LibCat.byId(j['c'] as String?);
    if (cat == null) return null;
    return LibItem(
      path: j['p'] as String,
      size: (j['s'] as num).toInt(),
      modified: (j['m'] as num).toInt(),
      cat: cat,
      holder: (j['h'] as String?) ?? '',
      qrKind: j['qk'] as String?,
      qrLabel: (j['ql'] as String?) ?? '',
      by: (j['b'] as String?) ?? 'rules',
      mine: j['mi'] as bool?,
      mineByOwner: j['mo'] == true,
      trainedAs: j['t'] as String?,
      sha: (j['sh'] as String?) ?? '',
    );
  }
}

/// "My documents, sorted": every paper, QR code and other document in the
/// owner's folders, in one folder per kind, named by whose it is.
///
/// Module 4: what it learns comes from the owner's own files on this device
/// (their saved papers and their corrections) and stays in the encrypted
/// vault; see [DocLearner] for what is and is not kept.
class Library {
  static const _keyIndex = 'library_index';
  static const _keyModel = 'library_model';
  static const _keyPrefs = 'library_prefs';
  static const exts = {'pdf', 'jpg', 'jpeg', 'png'};
  static const maxBytes = 15 * 1024 * 1024;

  static final items = ValueNotifier<List<LibItem>>(const []);

  /// (files looked at, files to look at) while a scan runs.
  static final progress = ValueNotifier<(int, int)?>(null);
  static final paused = ValueNotifier<bool>(false);
  static final learned = ValueNotifier<int>(0);
  static DateTime? lastScan;
  static List<String> extraFolders = [];

  static DocLearner learner = DocLearner();
  static bool _running = false;
  static bool _stopped = false;
  static Timer? _timer;

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static bool get supported =>
      !kIsWeb && const {TargetPlatform.windows, TargetPlatform.android}.contains(defaultTargetPlatform);

  static Future<void> load() async {
    final idx = await Vault.readMeta(_keyIndex);
    if (idx is List) {
      items.value = [
        for (final j in idx)
          if (j is Map) ?LibItem.fromJson(Map<String, Object?>.from(j)),
      ];
    }
    final m = await Vault.readMeta(_keyModel);
    learner = m is Map ? DocLearner.fromJson(Map<String, Object?>.from(m)) : DocLearner();
    learned.value = learner.examples;
    final prefs = await Vault.readMeta(_keyPrefs);
    if (prefs is Map) {
      extraFolders = [...((prefs['extra'] as List?) ?? const []).whereType<String>()];
      final t = prefs['last'];
      if (t is String) lastScan = DateTime.tryParse(t);
    }
  }

  static Future<void> _save() async {
    await Vault.saveMeta(_keyIndex, [for (final i in items.value) i.toJson()]);
    await Vault.saveMeta(_keyModel, learner.toJson());
    await Vault.saveMeta(_keyPrefs, {'extra': extraFolders, 'last': lastScan?.toIso8601String()});
    learned.value = learner.examples;
  }

  /// Scans now and then every 6 hours while the app is open. The first scan
  /// waits a little, so start-up is not slowed.
  static void start() {
    if (!supported || Vault.unreadable) return;
    _stopped = false;
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 20), () => unawaited(scan()));
    _every?.cancel();
    _every = Timer.periodic(const Duration(hours: 6), (_) => unawaited(scan()));
  }

  static Timer? _every;

  /// Stops scanning (failsafe lockdown, or the app is closing).
  static void stop() {
    _stopped = true;
    _timer?.cancel();
    _every?.cancel();
  }

  // --- where to look ------------------------------------------------------

  static List<Directory> roots() {
    final out = <String>[];
    if (_android) {
      out.addAll(AutoIntake.folders().map((d) => d.path));
    } else {
      final home = Platform.environment['USERPROFILE'];
      if (home != null) {
        for (final n in ['Downloads', 'Documents', 'Desktop', 'Pictures', 'OneDrive']) {
          out.add(p.join(home, n));
        }
      }
    }
    out.addAll(extraFolders);
    // Drop folders inside another one listed.
    final norm = {for (final f in out) p.normalize(f)}.toList()..sort((a, b) => a.length.compareTo(b.length));
    final kept = <String>[];
    for (final f in norm) {
      final lf = f.toLowerCase();
      if (!kept.any((k) => lf.startsWith('${k.toLowerCase()}${p.separator}'))) kept.add(f);
    }
    return [
      for (final f in kept)
        if (Directory(f).existsSync()) Directory(f),
    ];
  }

  static const _skipDirs = {
    'node_modules', 'appdata', r'$recycle.bin', 'build', '.dart_tool', '.venv', 'venv', '__pycache__',
    'site-packages', '.gradle', 'thumbnails', '.thumbnails', 'cache', 'temp', 'tmp',
  };

  /// Files worth looking at under the roots. Code projects (a folder with a
  /// .git folder) are skipped: their pictures are not the owner's papers.
  static List<File> candidates() {
    final out = <File>[];
    void walk(Directory d, int depth) {
      if (depth > 8 || _stopped) return;
      List<FileSystemEntity> list;
      try {
        list = d.listSync(followLinks: false);
      } catch (_) {
        return;
      }
      if (list.any((e) => e is Directory && p.basename(e.path) == '.git')) return;
      for (final e in list) {
        final name = p.basename(e.path);
        if (name.startsWith('.') || name.startsWith('~')) continue;
        if (e is Directory) {
          if (_skipDirs.contains(name.toLowerCase())) continue;
          walk(e, depth + 1);
        } else if (e is File) {
          final ext = p.extension(name).toLowerCase().replaceFirst('.', '');
          if (exts.contains(ext)) out.add(e);
        }
      }
    }

    for (final r in roots()) {
      walk(r, 0);
    }
    return out;
  }

  // --- scanning -----------------------------------------------------------

  /// Looks at new and changed files. [limit]: at most this many (the phone's
  /// background job). Slow on purpose, one file at a time with a pause, so
  /// the device stays usable.
  static Future<int> scan({int? limit, Duration pause = const Duration(milliseconds: 800)}) async {
    if (_running || !supported || Vault.unreadable) return 0;
    _running = true;
    var looked = 0;
    try {
      // Listing thousands of photos must not block the screen (Android
      // closes an app that stops responding), so it runs on another isolate.
      final rootPaths = [for (final r in roots()) r.path];
      final files = await Isolate.run(() => _walk(rootPaths));
      final byPath = {for (final i in items.value) i.path: i};
      final seen = <String>{};
      final todo = <(File, _Stat)>[];
      for (final (path, size, modified) in files) {
        seen.add(path);
        final old = byPath[path];
        if (old != null && old.size == size && old.modified == modified) continue;
        todo.add((File(path), _Stat(size, modified)));
      }
      // Gone files leave the list (only under roots we could read).
      final before = items.value.length;
      final kept = items.value.where((i) => seen.contains(i.path)).toList();
      var changed = kept.length != before;
      // Newest first: what just arrived matters most.
      todo.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
      final n = limit == null ? todo.length : todo.length.clamp(0, limit);
      progress.value = (0, n);
      final list = {for (final i in kept) i.path: i};
      for (var k = 0; k < n; k++) {
        if (_stopped) break;
        while (paused.value && !_stopped) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        final (file, st) = todo[k];
        try {
          final item = await _look(file, st, list[file.path]);
          if (item == null) {
            list.remove(file.path);
          } else {
            list[file.path] = item;
          }
          changed = true;
        } catch (e) {
          debugPrint('Library: could not look at a file: $e');
        }
        looked++;
        progress.value = (k + 1, n);
        if (looked % 10 == 0) {
          items.value = list.values.toList();
          await _save();
        }
        await Future<void>.delayed(pause);
      }
      if (changed || looked > 0) {
        items.value = list.values.toList();
        lastScan = DateTime.now();
        await _save();
      }
    } finally {
      progress.value = null;
      _running = false;
    }
    return looked;
  }

  static bool get running => _running;

  /// What [file] is. Null for a picture with no text and no QR code.
  static Future<LibItem?> _look(File file, _Stat st, LibItem? old) async {
    final bytes = await file.readAsBytes();
    final ext = p.extension(file.path).toLowerCase().replaceFirst('.', '');
    final sha = await Isolate.run(() => hash.sha256.convert(bytes).toString());
    final t = await Intake.readText(ext, bytes, OcrEngine.forPlatform(), maxPages: 4);
    final text = t.text;
    final item = LibItem(
      path: file.path,
      size: st.size,
      modified: st.modified,
      cat: LibCat.other,
      sha: sha,
    );
    // Keep the owner's earlier answers for this file.
    if (old != null && old.by == 'you') {
      item
        ..cat = old.cat
        ..by = 'you'
        ..trainedAs = old.trainedAs;
    }
    if (old != null && old.mineByOwner) {
      item
        ..mine = old.mine
        ..mineByOwner = true;
    }

    final rules = detectType(text);
    final names = [Profile.name];
    String holderFor(DocType type) {
      final n = extractFields(type, text)['name'] ?? '';
      return n;
    }

    // One of the owner's saved papers: its type is the owner's own answer,
    // so it is also something to learn from.
    VaultDoc? saved;
    for (final d in Vault.docs.value) {
      if (!d.isDemo && d.sha256 == sha) {
        saved = d;
        break;
      }
    }

    if (item.by != 'you') {
      final guess = learner.predict(DocLearner.features(text, exclude: names));
      if (saved != null) {
        item
          ..cat = LibCat.ofType(saved.doc.type)
          ..by = 'saved';
      } else if (rules.confident) {
        item.cat = LibCat.ofType(rules.type!);
      } else if (guess != null && guess.confident) {
        item
          ..cat = LibCat.byId(guess.label) ?? LibCat.other
          ..by = 'learned';
      } else if (rules.type != null && rules.score >= 4) {
        item.cat = LibCat.ofType(rules.type!);
      } else {
        item.cat = LibCat.other;
      }
    }
    if (item.cat == LibCat.none) return item;

    // QR codes: only when the file is not clearly a paper (an Aadhaar card
    // has a QR code too, and the card matters more).
    if (item.cat.type == null && item.by != 'you') {
      final qr = await readQr(bytes, ext);
      if (qr != null) {
        final info = classifyQr(qr);
        item
          ..cat = info.isPayment ? LibCat.qrPayment : LibCat.qrOther
          ..qrKind = info.kindName
          ..qrLabel = info.label;
      }
    }
    if (item.cat == LibCat.other && text.replaceAll(RegExp(r'[^A-Za-z]'), '').length < 40) {
      return null; // a photo, not a document
    }

    final type = item.cat.type;
    if (type != null) {
      item.holder = holderFor(type);
      if (!item.mineByOwner) item.mine = isOwner(item.holder);
    }

    // Learn from saved papers (once per file).
    if (saved != null && item.trainedAs == null) {
      learner.learn(DocLearner.features(text, exclude: [...names, item.holder]), item.cat.id);
      item.trainedAs = item.cat.id;
    } else if (old?.trainedAs != null && item.trainedAs == null) {
      item.trainedAs = old!.trainedAs;
    }
    return item;
  }

  /// Is [holder] the owner (Indian naming rules: initials, order)?
  static bool? isOwner(String holder) {
    if (holder.trim().isEmpty || Profile.name.trim().isEmpty) return null;
    return compareNames(holder, Profile.name).level == MatchLevel.equivalent;
  }

  /// The title shown for an item: whose document it is, not the file name.
  static String title(LibItem i) {
    if (i.cat.isQr) {
      if (i.qrLabel.isNotEmpty) return i.qrLabel;
      return i.qrKind ?? 'QR code';
    }
    if (i.mine == true) return Profile.name.trim().isEmpty ? 'You' : Profile.name.trim();
    if (i.holder.isNotEmpty) return _titleCase(i.holder);
    if (i.cat == LibCat.other) return p.basenameWithoutExtension(i.path);
    return 'Name not readable';
  }

  static String _titleCase(String s) => s
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');

  // --- the owner's corrections (what module 4 learns from) ---------------

  /// The owner says [item] belongs in [cat].
  static Future<void> move(LibItem item, LibCat cat) async {
    final feats = await _featuresOf(item);
    if (feats != null) {
      learner.correct(feats, cat.id, previous: item.trainedAs);
      item.trainedAs = cat.id;
    }
    item
      ..cat = cat
      ..by = 'you';
    if (cat.type != null && item.holder.isEmpty) {
      try {
        final bytes = await File(item.path).readAsBytes();
        final ext = p.extension(item.path).toLowerCase().replaceFirst('.', '');
        final t = await Intake.readText(ext, bytes, OcrEngine.forPlatform(), maxPages: 4);
        item.holder = extractFields(cat.type!, t.text)['name'] ?? '';
        if (!item.mineByOwner) item.mine = isOwner(item.holder);
      } catch (_) {}
    }
    items.value = [...items.value];
    await _save();
  }

  static Future<void> setMine(LibItem item, bool mine) async {
    item
      ..mine = mine
      ..mineByOwner = true;
    items.value = [...items.value];
    await _save();
  }

  static Future<Set<String>?> _featuresOf(LibItem item) async {
    try {
      final bytes = await File(item.path).readAsBytes();
      final ext = p.extension(item.path).toLowerCase().replaceFirst('.', '');
      final t = await Intake.readText(ext, bytes, OcrEngine.forPlatform(), maxPages: 4);
      if (t.text.trim().isEmpty) return null;
      return DocLearner.features(t.text, exclude: [Profile.name, item.holder]);
    } catch (_) {
      return null;
    }
  }

  /// Forget everything learned; the owner's answers on items stay.
  static Future<void> forgetLearning() async {
    learner = DocLearner();
    for (final i in items.value) {
      i.trainedAs = null;
      if (i.by == 'learned') i.by = 'rules';
    }
    items.value = [...items.value];
    await _save();
  }

  static Future<void> addFolder(String path) async {
    if (!extraFolders.contains(path)) extraFolders.add(path);
    await _save();
    unawaited(scan());
  }

  static Future<void> removeFolder(String path) async {
    extraFolders.remove(path);
    await _save();
  }

  static Map<LibCat, List<LibItem>> byCategory() {
    final out = <LibCat, List<LibItem>>{for (final c in LibCat.values) c: []};
    for (final i in items.value) {
      out[i.cat]!.add(i);
    }
    for (final l in out.values) {
      l.sort((a, b) {
        final m = (b.mine == true ? 1 : 0) - (a.mine == true ? 1 : 0);
        return m != 0 ? m : title(a).toLowerCase().compareTo(title(b).toLowerCase());
      });
    }
    return out;
  }
}

/// The text of a QR code in an image (or a PDF's first page), or null.
Future<String?> readQr(Uint8List bytes, String ext) async {
  Uint8List? image = bytes;
  if (ext == 'pdf') {
    image = await _firstPagePng(bytes);
    if (image == null) return null;
  }
  final data = image;
  return Isolate.run(() => _decodeQr(data));
}

String? _decodeQr(Uint8List bytes) {
  var im = img.decodeImage(bytes);
  if (im == null) return null;
  if (im.width > 1600 || im.height > 1600) {
    im = im.width >= im.height ? img.copyResize(im, width: 1600) : img.copyResize(im, height: 1600);
  }
  final pixels = im.convert(numChannels: 4).getBytes(order: img.ChannelOrder.abgr).buffer.asInt32List();
  final source = RGBLuminanceSource(im.width, im.height, pixels);
  for (final bitmap in [BinaryBitmap(HybridBinarizer(source)), BinaryBitmap(GlobalHistogramBinarizer(source))]) {
    try {
      return QRCodeReader().decode(bitmap).text;
    } catch (_) {}
  }
  return null;
}

Future<Uint8List?> _firstPagePng(Uint8List bytes) async {
  final doc = await PdfDocument.openData(bytes);
  try {
    if (doc.pages.isEmpty) return null;
    final page = doc.pages.first;
    const scale = 150 / 72;
    final w = (page.width * scale).round(), h = (page.height * scale).round();
    final r = await page.render(fullWidth: w.toDouble(), fullHeight: h.toDouble(), width: w, height: h, backgroundColor: 0xFFFFFFFF);
    if (r == null) return null;
    try {
      final im = img.Image.fromBytes(
        width: r.width,
        height: r.height,
        bytes: r.pixels.buffer,
        numChannels: 4,
        order: img.ChannelOrder.bgra,
      );
      return img.encodePng(im);
    } finally {
      r.dispose();
    }
  } finally {
    await doc.dispose();
  }
}


class _Stat {
  const _Stat(this.size, this.modified);
  final int size;
  final int modified;
}

const _skip = {
  'node_modules', 'appdata', r'$recycle.bin', 'build', '.dart_tool', '.venv', 'venv', '__pycache__',
  'site-packages', '.gradle', 'thumbnails', '.thumbnails', 'cache', 'temp', 'tmp',
};

/// (path, size, modified ms) of candidate files under [roots]; runs on a
/// background isolate. Code projects (a folder with .git) are skipped.
List<(String, int, int)> _walk(List<String> roots) {
  final out = <(String, int, int)>[];
  void walk(Directory d, int depth) {
    if (depth > 8) return;
    List<FileSystemEntity> list;
    try {
      list = d.listSync(followLinks: false);
    } catch (_) {
      return;
    }
    if (list.any((e) => e is Directory && p.basename(e.path) == '.git')) return;
    for (final e in list) {
      final name = p.basename(e.path);
      if (name.startsWith('.') || name.startsWith('~')) continue;
      if (e is Directory) {
        if (!_skip.contains(name.toLowerCase())) walk(e, depth + 1);
      } else if (e is File) {
        final ext = p.extension(name).toLowerCase().replaceFirst('.', '');
        if (!Library.exts.contains(ext)) continue;
        try {
          final st = e.statSync();
          if (st.size < 2000 || st.size > Library.maxBytes) continue;
          out.add((e.path, st.size, st.modified.millisecondsSinceEpoch));
        } catch (_) {}
      }
    }
  }

  for (final r in roots) {
    walk(Directory(r), 0);
  }
  return out;
}

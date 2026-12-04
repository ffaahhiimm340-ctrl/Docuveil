import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:docuveil_engine/docuveil_engine.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pdfrx/pdfrx.dart';

import 'ocr_service.dart';
import 'profile.dart';
import 'sync_service.dart' show paperKey;
import 'watcher.dart';
import 'reminders.dart';
import 'safety_center.dart';
import 'vault.dart';

/// A paper read from a file, before the owner confirms it as the original.
class IntakeDraft {
  IntakeDraft({
    required this.type,
    required this.fileName,
    required this.sha256,
    required this.text,
    required this.fields,
    required this.unread,
    this.problem,
  });

  final DocType type;
  final String fileName;
  final String sha256;
  final String text;

  /// Field key -> value; the owner may edit these on the check screen.
  final Map<String, String> fields;

  /// Expected fields the extractor could not read.
  final Set<String> unread;

  /// Set when the file could not be read at all (e.g. a photo, for now).
  final String? problem;

  /// Safety checks run on the picked file.
  FileReport? safety;

  /// The text came from OCR, so it is more likely to contain mistakes.
  bool fromScan = false;

  /// Set when the owner says this file is a copy of a paper they have.
  String? copyOf;

  /// Where the file is on this computer, so the watcher can re-check it.
  String? sourcePath;
}

/// Build a draft from a file's bytes and its text. Pure, so it is testable.
IntakeDraft draftFromText(DocType type, String fileName, Uint8List bytes, String text) {
  final found = extractFields(type, text);
  final keys = expectedFields[type]!;
  return IntakeDraft(
    type: type,
    fileName: fileName,
    sha256: sha256.convert(bytes).toString(),
    text: text,
    fields: {for (final k in keys) k: found[k] ?? '', ...found},
    unread: {for (final k in keys) if (!found.containsKey(k)) k},
  );
}

/// Text of a PDF's text layer, page after page. Empty for a scanned PDF
/// (pictures only), which needs OCR.
///
/// With [maxPages], a longer PDF gives an empty string: it is a book or a
/// report, not a paper, and reading it all would be slow.
Future<String> pdfText(Uint8List bytes, {int? maxPages}) async {
  final doc = await PdfDocument.openData(bytes);
  try {
    if (maxPages != null && doc.pages.length > maxPages) return '';
    final pages = <String>[];
    for (final p in doc.pages) {
      pages.add((await p.loadText())?.fullText ?? '');
    }
    return pages.join('\n');
  } finally {
    await doc.dispose();
  }
}

/// A file's text and how it was read.
class FileText {
  const FileText(this.text, {this.fromScan = false, this.problem});

  final String text;
  final bool fromScan;

  /// Why no text could be read, for the owner.
  final String? problem;
}

/// The app could not tell which kind of paper a file is.
class UnknownType implements Exception {
  const UnknownType([this.problem]);

  /// Why no text could be read, when that is the reason.
  final String? problem;

  String get message =>
      problem ?? 'This does not look like an ID, PAN card, marksheet, policy or certificate. Choose the kind of paper and try again.';
}

class Intake {
  Intake._();

  /// The paper being added, shared by the three Add screens.
  static final ValueNotifier<IntakeDraft?> current = ValueNotifier(null);

  /// The last paper saved, for the confirmation screen.
  static VaultDoc? lastSaved;

  /// Name for this device's copies.
  static String get thisDevice => Profile.deviceName;

  /// The owner's originals this file could be a copy of: same type, the one
  /// with the same document number first, then by how alike the names are.
  static List<VaultDoc> candidatesFor(IntakeDraft d) {
    final key = paperKey(ExtractedDoc(id: '', type: d.type, fields: d.fields));
    int score(VaultDoc v) {
      if (paperKey(v.doc) == key) return 0;
      final a = v.doc.fields['name'], b = d.fields['name'];
      if (a == null || b == null || b.isEmpty) return 3;
      return switch (compareNames(a, b).level) {
        MatchLevel.equivalent => 1,
        MatchLevel.likelyProblem => 2,
        MatchLevel.blocking => 3,
      };
    }

    final list = [
      for (final v in Vault.originals)
        if (!v.isDemo && v.doc.type == d.type) v,
    ];
    list.sort((x, y) => score(x).compareTo(score(y)));
    return list;
  }

  /// The original to suggest: only one with the same document number.
  static VaultDoc? likelyOriginal(IntakeDraft d) {
    final key = paperKey(ExtractedDoc(id: '', type: d.type, fields: d.fields));
    for (final v in candidatesFor(d)) {
      if (paperKey(v.doc) == key) return v;
    }
    return null;
  }

  /// Compare a file with an original without saving anything.
  static ChangeReport compareWith(VaultDoc original, IntakeDraft d) => compareVersions(
    DocSnapshot(original.doc.id, original.doc),
    DocSnapshot(
      '${d.type.name}-${d.sha256.substring(0, 12)}',
      ExtractedDoc(
        id: original.doc.id,
        type: d.type,
        fields: {
          for (final e in d.fields.entries)
            if (e.value.trim().isNotEmpty) e.key: e.value.trim(),
        },
        text: d.text,
      ),
    ),
  );

  /// Let the owner pick a file and read it. Returns null if they cancelled.
  /// [forAdd] makes it the paper being added; Check a file leaves that alone.
  /// With no [type], the app works it out from the text; if it cannot tell,
  /// it throws [UnknownType] so the owner can choose.
  static Future<IntakeDraft?> pickAndRead(DocType? type, {bool forAdd = true}) async {
    final f = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: readable.toList(),
    );
    if (f == null) return null;
    final bytes = await f.readAsBytes();
    return _accept(type, f.name, f.path, f.extension?.toLowerCase() ?? '', bytes, forAdd);
  }

  /// Taking photos is offered on phones only.
  static bool get hasCamera =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Photograph a paper and read it. The photo file the camera leaves behind
  /// is deleted straight after reading, since it shows a personal document.
  static Future<IntakeDraft?> fromCamera(DocType? type, {bool forAdd = true}) async {
    final shot = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 92,
      maxWidth: 2400,
      requestFullMetadata: false, // no location or other photo metadata
    );
    if (shot == null) return null;
    try {
      final bytes = await shot.readAsBytes();
      return await _accept(type, 'Camera photo', null, 'jpg', bytes, forAdd);
    } finally {
      try {
        await File(shot.path).delete();
      } catch (_) {}
    }
  }

  static Future<IntakeDraft> _accept(
    DocType? type,
    String name,
    String? path,
    String ext,
    Uint8List bytes,
    bool forAdd,
  ) async {
    final text = await readText(ext, bytes, OcrEngine.forPlatform());
    final guess = detectType(text.text);
    final chosen = type ?? (guess.confident && guess.type != DocType.passport ? guess.type : null);
    if (chosen == null) throw UnknownType(text.problem);
    final draft = draftFor(chosen, name, bytes, text);
    draft.safety = SafetyLog.check(name, path, bytes, draft.text);
    // Only desktop paths point at the real file; Android gives a temporary copy.
    if (path != null && defaultTargetPlatform != TargetPlatform.android) {
      draft.sourcePath = path;
    }
    if (forAdd) {
      draft.copyOf = likelyOriginal(draft)?.doc.id;
      current.value = draft;
    }
    return draft;
  }

  /// Read a file's bytes into a draft: its text layer when it has one, else
  /// OCR. A file that cannot be read still gives a draft, for typing by hand.
  static Future<IntakeDraft> readBytes(
    DocType type,
    String name,
    String ext,
    Uint8List bytes,
    OcrEngine? ocr,
  ) async => draftFor(type, name, bytes, await readText(ext, bytes, ocr));

  /// File types whose text the app can read.
  static const readable = {'pdf', 'txt', 'jpg', 'jpeg', 'png'};

  /// A file's text: its text layer when it has one, else OCR.
  static Future<FileText> readText(String ext, Uint8List bytes, OcrEngine? ocr, {int? maxPages}) async {
    Future<FileText> viaOcr(Future<String> Function(OcrEngine) read) async {
      if (ocr == null) {
        return const FileText('', problem: 'This device cannot read scans yet. Please type the details.');
      }
      try {
        final text = await read(ocr);
        if (text.trim().isEmpty) {
          return const FileText('', problem: 'We could not find any text in this file. Please type the details.');
        }
        return FileText(text, fromScan: true);
      } catch (e) {
        debugPrint('OCR failed: $e');
        return const FileText('', problem: 'We could not read this scan. Please type the details.');
      }
    }

    if (ext == 'txt') return FileText(utf8.decode(bytes, allowMalformed: true));
    if (ext == 'pdf') {
      final doc = await PdfDocument.openData(bytes);
      final pages = doc.pages.length;
      await doc.dispose();
      if (maxPages != null && pages > maxPages) return const FileText('', problem: 'Too long to be a paper.');
      final text = await pdfText(bytes);
      if (text.trim().isNotEmpty) return FileText(text);
      return viaOcr((e) => ocrPdf(e, bytes));
    }
    return viaOcr((e) => ocrBytes(e, bytes, ext));
  }

  /// The draft for [type] from text already read.
  static IntakeDraft draftFor(DocType type, String name, Uint8List bytes, FileText t) {
    final d = draftFromText(type, name, bytes, t.text);
    d.fromScan = t.fromScan;
    return t.problem == null ? d : _problem(d, t.problem!);
  }

  static IntakeDraft _problem(IntakeDraft d, String why) => IntakeDraft(
    type: d.type,
    fileName: d.fileName,
    sha256: d.sha256,
    text: d.text,
    fields: d.fields,
    unread: d.unread,
    problem: why,
  )..fromScan = d.fromScan;

  /// Save the confirmed draft as the original of a new paper.
  static Future<VaultDoc> save(IntakeDraft d, {String? location}) async {
    final doc = VaultDoc(
      ExtractedDoc(
        id: '${d.type.name}-${d.sha256.substring(0, 12)}',
        type: d.type,
        fields: {
          for (final e in d.fields.entries)
            if (e.value.trim().isNotEmpty) e.key: e.value.trim(),
        },
        text: d.text,
      ),
      location ?? thisDevice,
      fileName: d.fileName,
      copyOf: d.copyOf,
      addedAt: DateTime.now(),
      sourcePath: d.sourcePath,
      sha256: d.sha256,
    );
    await Vault.add(doc);
    Watcher.refreshFolders();
    lastSaved = doc;
    await Reminders.reschedule();
    return doc;
  }
}

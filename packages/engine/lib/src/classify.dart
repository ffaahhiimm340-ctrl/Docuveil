import 'models.dart';

/// How sure [detectType] is about a document's type.
class TypeGuess {
  const TypeGuess(this.type, this.score, this.runnerUp);

  /// The most likely type, or null when the text does not look like any of
  /// the paper types (an ordinary download, a letter, a photo).
  final DocType? type;

  /// Points for [type], and for the next best type.
  final int score;
  final int runnerUp;

  /// Clear enough to file the paper without asking the owner.
  bool get confident => type != null && score >= 5 && score - runnerUp >= 3;
}

/// Folds letters OCR often confuses into one, so "Po1icy", "Norninee" and
/// "Dcgree" still match. Applied the same way to the text and the phrases.
/// For phrases (regular expressions), `|` stays an alternation.
String _fold(String s, {bool phrase = false}) => s
    .toLowerCase()
    .replaceAll('rn', 'm')
    .replaceAll(RegExp(phrase ? '[l1]' : '[l1|!]'), 'i')
    .replaceAll('0', 'o')
    .replaceAll('5', 's')
    .replaceAll('8', 'b')
    .replaceAll('c', 'e');

/// Guesses which paper type a document is from its text (PDF text layer or
/// OCR). Rule-based: phrases and number shapes printed on each type are
/// worth points. Ordinary files (bills, letters, notes) score low and get
/// no type.
TypeGuess detectType(String text) {
  final words = _fold(text);
  final points = <DocType, int>{};
  void add(DocType type, int n, String phrase) {
    if (words.contains(RegExp(_fold(phrase, phrase: true)))) points[type] = (points[type] ?? 0) + n;
  }

  void penalty(DocType type, int n) {
    if (points.containsKey(type)) points[type] = points[type]! - n;
  }

  void shape(DocType type, int n, RegExp p) {
    if (text.contains(p)) points[type] = (points[type] ?? 0) + n;
  }

  // Aadhaar-style ID: the 12-digit number in groups of four, UIDAI wording.
  shape(DocType.aadhaar, 4, RegExp(r'(?<![0-9A-Za-z])[0-9lIOS]{4} [0-9lIOS]{4} [0-9lIOS]{4}(?![0-9A-Za-z])'));
  add(DocType.aadhaar, 4, r'aadhaa?r|unique identification|uidai');
  add(DocType.aadhaar, 2, r'government of india|govt\.? of india');
  add(DocType.aadhaar, 2, r'\b(male|female|transgender)\b');
  add(DocType.aadhaar, 1, r'\b(s|d|w|c)\s*/\s*o\b');
  add(DocType.aadhaar, 1, r'\b(dob|year of birth)\b');

  // PAN-style card: the ABCDE1234F number and Income Tax wording.
  shape(DocType.pan, 5, RegExp(r'\b[A-Z]{5}[0-9OIlSB]{4}[A-Z]\b'));
  add(DocType.pan, 4, r'income ?tax');
  add(DocType.pan, 4, r'permanent account');
  add(DocType.pan, 1, r"father'?s? ?name");

  // Marksheet.
  add(DocType.marksheet, 5, r'statement of (marks|grades)|mark ?sheet|grade card|transcript');
  add(DocType.marksheet, 3, r'\b(s|c)gpa\b|grade point');
  add(DocType.marksheet, 2, r'seat (no|number)|roll (no|number)');
  add(DocType.marksheet, 2, r'semester|examination');
  add(DocType.marksheet, 1, r'universit|board of');
  add(DocType.marksheet, 1, r'\bresult\b|\b(pass|fail)\b');

  // Insurance policy.
  add(DocType.insurance, 4, r'insurance');
  add(DocType.insurance, 3, r'sum (insured|assured)');
  add(DocType.insurance, 3, r'policy ?(no|number|schedule|holder)');
  add(DocType.insurance, 2, r'nominee');
  add(DocType.insurance, 2, r'premium');

  // Certificate (degree or course).
  add(DocType.certificate, 5, r'certify that|certified that');
  add(DocType.certificate, 3, r'certificate');
  add(DocType.certificate, 3, r'(awarded|conferred)');
  add(DocType.certificate, 2, r'degree|bachelor|master of|diploma');
  add(DocType.certificate, 1, r'institute|college|academy');

  // Passport (audit only): recognised so it is not filed as another type.
  add(DocType.passport, 5, r'passport');
  add(DocType.passport, 3, r'republic of india');
  add(DocType.passport, 2, r'country code|date of expiry|given name');

  // Tax paperwork that only mentions a PAN: challans, return acknowledgements,
  // assessment notices. It carries a PAN number and "Income Tax" wording, so
  // without this it scores like the card itself. A card has none of these
  // words, and an ID card is short: a long document is not one.
  final taxPaperwork = RegExp(
    _fold(
      r'challan|acknowledg(e)?ment|assessment year|assessee|e-?filing|itns|bsr code|'
      r'tax (deducted|payable|paid)|income tax return|\bitr\b|form ?(26as|16a?)|'
      r'tax invoice|receipt',
      phrase: true,
    ),
  );
  if (words.contains(taxPaperwork)) {
    penalty(DocType.pan, 8);
    penalty(DocType.aadhaar, 4);
  }
  if (text.length > 2500) {
    penalty(DocType.pan, 8);
    penalty(DocType.aadhaar, 8);
  }

  // An insurance "policy certificate" also scores for certificates; the
  // margin in [TypeGuess.confident] leaves such close calls to the owner.
  final ranked = points.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));
  if (ranked.isEmpty) return const TypeGuess(null, 0, 0);
  final best = ranked.first;
  final second = ranked.length > 1 ? ranked[1].value : 0;
  if (best.value < 5) return TypeGuess(null, best.value, second);
  return TypeGuess(best.key, best.value, second);
}

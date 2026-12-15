import 'dart:math' as math;

/// Learns, on the owner's device, which kind of document a file is from the
/// owner's own files: the papers they saved and the corrections they made.
/// It adds to the hand-written rules in [detectType]; it never replaces an
/// answer the owner gave.
///
/// A small naive Bayes model over the words in a document. Each document
/// counts a word once. Privacy: only words made of letters are kept, so
/// ID numbers, dates and amounts never enter the model; callers also pass
/// the names they know of ([features] `exclude`) so a person's name is not
/// kept either. Number *shapes* (an Aadhaar-style 12-digit group, a PAN-style
/// code) are kept as markers without their digits.
class DocLearner {
  DocLearner();

  /// Documents learned per label.
  final Map<String, int> docs = {};

  /// For each label, in how many of its documents each word appeared.
  final Map<String, Map<String, int>> words = {};

  /// Recent owner corrections: was the model already right before learning?
  final List<bool> recent = [];

  static const _maxRecent = 50;
  static const _maxWordsPerLabel = 4000;

  int get examples => docs.values.fold(0, (a, b) => a + b);

  /// How often the model was right on the owner's last corrections, or null
  /// when there have been fewer than 5.
  double? get recentAccuracy =>
      recent.length < 5 ? null : recent.where((r) => r).length / recent.length;

  /// The words and shape markers of [text], without [exclude] (names).
  static Set<String> features(String text, {Iterable<String> exclude = const []}) {
    final drop = <String>{
      for (final n in exclude)
        for (final w in n.toLowerCase().split(RegExp(r'[^a-z]+')))
          if (w.isNotEmpty) w,
    };
    final out = <String>{};
    for (final w in text.toLowerCase().split(RegExp(r'[^a-z]+'))) {
      if (w.length < 3 || w.length > 20 || drop.contains(w)) continue;
      out.add(w);
    }
    if (RegExp(r'(?<![0-9])[0-9]{4} [0-9]{4} [0-9]{4}(?![0-9])').hasMatch(text)) out.add('#12digit');
    if (RegExp(r'\b[A-Z]{5}[0-9]{4}[A-Z]\b').hasMatch(text)) out.add('#pancode');
    if (RegExp(r'\b[A-Z][0-9]{7}\b').hasMatch(text)) out.add('#passportno');
    if (RegExp(r'[0-9]{1,2}[/-][0-9]{1,2}[/-][0-9]{2,4}').hasMatch(text)) out.add('#date');
    if (RegExp(r'(rs\.?|₹|inr)\s?[0-9]', caseSensitive: false).hasMatch(text)) out.add('#amount');
    return out;
  }

  /// Learn that a document with [feats] is a [label].
  void learn(Set<String> feats, String label) {
    docs[label] = (docs[label] ?? 0) + 1;
    final w = words.putIfAbsent(label, () => {});
    for (final f in feats) {
      w[f] = (w[f] ?? 0) + 1;
    }
    if (w.length > _maxWordsPerLabel) {
      // Drop words seen only once to keep the model small.
      w.removeWhere((_, n) => n <= 1);
    }
  }

  /// Take back an earlier [learn] (the owner changed their answer).
  void unlearn(Set<String> feats, String label) {
    final n = docs[label];
    if (n == null) return;
    if (n <= 1) {
      docs.remove(label);
      words.remove(label);
      return;
    }
    docs[label] = n - 1;
    final w = words[label]!;
    for (final f in feats) {
      final c = w[f];
      if (c == null) continue;
      if (c <= 1) {
        w.remove(f);
      } else {
        w[f] = c - 1;
      }
    }
  }

  /// An owner's correction: note whether the model already agreed, then learn.
  void correct(Set<String> feats, String label, {String? previous}) {
    final p = predict(feats);
    if (p != null) {
      recent.add(p.label == label);
      if (recent.length > _maxRecent) recent.removeAt(0);
    }
    if (previous != null) unlearn(feats, previous);
    learn(feats, label);
  }

  /// The most likely label for [feats], or null before there is anything
  /// to compare (fewer than two labels learned).
  LearnedGuess? predict(Set<String> feats) {
    if (docs.length < 2 || feats.isEmpty) return null;
    final total = examples;
    final vocab = <String>{for (final w in words.values) ...w.keys};
    final scores = <String, double>{};
    for (final label in docs.keys) {
      final n = docs[label]!;
      final w = words[label]!;
      // Bernoulli naive Bayes over the words this document has, with
      // add-one smoothing; words the document lacks are ignored (short OCR
      // text misses many words, so absence says little).
      var s = math.log((n + 1) / (total + docs.length));
      for (final f in feats) {
        if (!vocab.contains(f)) continue;
        s += math.log(((w[f] ?? 0) + 1) / (n + 2));
      }
      scores[label] = s;
    }
    final best = scores.entries.reduce((a, b) => a.value >= b.value ? a : b);
    var sum = 0.0;
    for (final s in scores.values) {
      sum += math.exp(s - best.value);
    }
    return LearnedGuess(best.key, 1 / sum, docs[best.key]!);
  }

  Map<String, Object?> toJson() => {'docs': docs, 'words': words, 'recent': recent};

  static DocLearner fromJson(Map<String, Object?> j) {
    final l = DocLearner();
    final d = j['docs'];
    if (d is Map) {
      d.forEach((k, v) => l.docs['$k'] = (v as num).toInt());
    }
    final w = j['words'];
    if (w is Map) {
      w.forEach((k, v) {
        if (v is Map) l.words['$k'] = {for (final e in v.entries) '${e.key}': (e.value as num).toInt()};
      });
    }
    final r = j['recent'];
    if (r is List) l.recent.addAll(r.whereType<bool>());
    return l;
  }
}

class LearnedGuess {
  const LearnedGuess(this.label, this.probability, this.examples);
  final String label;

  /// Share of belief on [label] among the labels learned (0..1).
  final double probability;

  /// Documents of this label the model has learned from.
  final int examples;

  /// Sure enough to use when the rules are not.
  bool get confident => probability >= 0.85 && examples >= 3;
}

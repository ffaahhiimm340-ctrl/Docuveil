import 'package:docuveil_engine/docuveil_engine.dart'
    show DivergenceAlert, ExtractedDoc, Urgency, fieldLabel, normalizeDate;

import '../models/models.dart';
import '../theme/app_colors.dart';
import 'audit_rows.dart' show docTitle;
import 'copy_check.dart';
import 'vault.dart';

const _months = [
  'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
  'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
];

/// Dates at or under this many days away also appear as alerts.
const reminderWindowDays = 180;

/// The date a paper must be renewed by, if it has one.
DateTime? renewalDateOf(ExtractedDoc doc) {
  for (final key in const ['expiry_date', 'renewal_date']) {
    final v = doc.fields[key];
    if (v == null) continue;
    // normalizeDate gives yyyy-mm-dd for every format it understands.
    final parsed = DateTime.tryParse(normalizeDate(v));
    if (parsed != null) return parsed;
  }
  return null;
}

String _when(int days) {
  if (days < 0) return days == -1 ? 'Expired yesterday' : 'Expired ${-days} days ago';
  if (days == 0) return 'Today';
  if (days == 1) return 'Tomorrow';
  if (days < 60) return 'In $days days';
  return 'In ${(days / 30.44).round()} months';
}

Tone _toneFor(int days) => days <= 30
    ? Tone.bad
    : days <= reminderWindowDays
    ? Tone.look
    : Tone.brand;

/// Every renewal date among [sources], soonest first.
List<(DateItem, PaperSource, int)> renewalsFrom(
  List<PaperSource> sources,
  DateTime today,
) {
  final out = <(DateItem, PaperSource, int)>[];
  final day = DateTime(today.year, today.month, today.day);
  for (final s in sources) {
    final original = s.copies.firstWhere(
      (c) => c.original,
      orElse: () => s.copies.first,
    );
    final date = renewalDateOf(original.doc);
    if (date == null) continue;
    final days = date.difference(day).inDays;
    out.add((
      DateItem(
        month: _months[date.month - 1],
        day: date.day.toString().padLeft(2, '0'),
        title: '${s.title} renews',
        when: _when(days),
        tone: _toneFor(days),
      ),
      s,
      days,
    ));
  }
  out.sort((a, b) => a.$3.compareTo(b.$3));
  return out;
}

/// The file name at the end of a path ("C:/x/Pan.pdf" gives "Pan.pdf").
String fileLabel(String path) {
  final parts = path.split(RegExp(r'[/\\]'));
  final name = parts.isEmpty ? '' : parts.last.trim();
  return name.isEmpty ? path : name;
}

String _quote(String? v) => v == null || v.isEmpty ? 'nothing' : '"$v"';

/// "Pan.pdf on My computer" (or just the place when the copy has no file).
String _where(String? path, String? place) {
  final p = path == null || path.isEmpty ? null : fileLabel(path);
  if (p == null) return place ?? 'another place';
  return place == null ? p : '$p on $place';
}

/// Alerts worked out from the papers themselves.
///
/// An alert says which paper, which detail, what it was and what it is now,
/// and where (file and place) when those are known. A detail that could not
/// be read on one copy, or that differs only by letters a scan misreads, is
/// worded as "needs a check", never as a confirmed change.
List<AlertItem> alertsFrom(
  List<Paper> papers,
  List<(DateItem, PaperSource, int)> renewals,
) {
  final urgent = <AlertItem>[], soon = <AlertItem>[];
  for (final p in papers) {
    final bad = p.copies.where((c) => c.state != CopyState.original);
    final flagged = bad.where(
      (c) => c.state == CopyState.changed || c.state == CopyState.review,
    );
    if (flagged.isNotEmpty) {
      final copy = flagged.firstWhere(
        (c) => c.state == CopyState.changed,
        orElse: () => flagged.first,
      );
      final sure = p.changes.where((c) => c.certain).toList();
      final unsure = p.changes.where((c) => !c.certain).toList();
      final copyAt = _where(p.changedPath ?? copy.path, p.changedPlace ?? copy.placeName);
      final originalAt = _where(p.originalPath, p.originalPlace);
      final names = (sure.isNotEmpty ? sure : unsure).map((c) => c.label).join(', ');

      if (p.status == PaperStatus.changed && sure.isNotEmpty) {
        final what = sure.map((c) => '${c.label} was ${_quote(c.was)}, now ${_quote(c.now)}').join('; ');
        final also = unsure.isEmpty
            ? ''
            : ' Also needs a check: ${unsure.map((c) => c.label).join(', ')}.';
        urgent.add(
          AlertItem(
            group: 'urgent',
            tone: Tone.bad,
            title: '${p.shortTitle}: $names changed',
            text: 'In $copyAt: $what. Your original is $originalAt.$also',
            paperId: p.id,
            key: '${p.id}|changed|${sure.map((c) => c.label).toList()..sort()}',
          ),
        );
      } else {
        final what = unsure.isEmpty
            ? (p.verdict?.text ?? 'Please compare it with your original.')
            : unsure.map((c) {
                if (c.now == null || c.now!.isEmpty) {
                  return '${c.label} could not be read on the copy (your original has ${_quote(c.was)})';
                }
                if (c.was == null || c.was!.isEmpty) {
                  return '${c.label} could not be read on your original (the copy has ${_quote(c.now)})';
                }
                return '${c.label} reads ${_quote(c.now)} on the copy but ${_quote(c.was)} on your original';
              }).join('; ');
        soon.add(
          AlertItem(
            group: 'soon',
            tone: Tone.look,
            title: '${p.shortTitle}: $names needs a check',
            text: 'In $copyAt: $what. This may only be a scan or photo misreading, so look at it before deciding. Your original is $originalAt.',
            paperId: p.id,
            key: '${p.id}|review|${unsure.map((c) => c.label).toList()..sort()}',
          ),
        );
      }
    }
    if (p.copies.length == 1) {
      soon.add(
        AlertItem(
          group: 'soon',
          tone: Tone.look,
          title: '${p.shortTitle} has only one copy',
          text: 'It is only on ${_where(p.copies.single.path, p.copies.single.placeName)}. Add a backup.',
          paperId: p.id,
          key: '${p.id}|single',
        ),
      );
    }
  }
  for (final (d, s, days) in renewals) {
    if (days > reminderWindowDays) continue;
    final expired = days < 0;
    soon.add(
      AlertItem(
        // An expired paper is urgent; an upcoming date is a reminder.
        group: expired ? 'urgent' : 'soon',
        tone: d.tone,
        title: expired ? d.title.replaceFirst(' renews', ' has expired') : d.title,
        text: '${d.when}: ${d.day} ${d.month}.',
        paperId: s.id,
        reminder: true,
        key: '${s.id}|renewal',
      ),
    );
  }
  return [...urgent, ...soon];
}

/// Alerts for copies on the owner's other devices that disagree with this
/// one. They cannot say which copy is right, so they lead to the Devices page.
///
/// Device names are never sent to the relay, so the other device is not named.
/// [paperIds] maps each alert to the paper on this device, to open it.
List<AlertItem> syncAlerts(
  List<DivergenceAlert> found, [
  Map<String, String> paperIds = const {},
]) => [
  for (final a in found)
    AlertItem(
      group: switch (a.urgency) {
        Urgency.immediate => 'urgent',
        Urgency.batched => 'soon',
        Urgency.low => 'info',
      },
      tone: a.urgency == Urgency.immediate ? Tone.bad : Tone.look,
      title: 'A copy differs on another device',
      text:
          'Your copy on another of your devices differs from this one in: '
          '${a.changedFields.map(fieldLabel).join(', ')}. Compare the two to see which is right.',
      // Urgent alerts open "what changed"; this one cannot say which copy is
      // right, so it opens the paper only when it is not urgent.
      paperId: a.urgency == Urgency.immediate ? null : paperIds[a.docTag],
      key: '${a.docTag}|sync|${a.changedFields.toList()..sort()}',
    ),
];

/// Where a copy is, from the place name it was saved with.
PlaceKind placeKindOf(String location) {
  final l = location.toLowerCase();
  if (l.contains('phone') || l.contains('mobile') || l.contains('android')) return PlaceKind.phone;
  if (l.contains('drive') || l.contains('cloud')) return PlaceKind.cloud;
  return PlaceKind.laptop;
}

CopySnapshot _snapshot(VaultDoc v, {required bool original}) => CopySnapshot(
  kind: placeKindOf(v.location),
  placeName: v.location,
  path: v.sourcePath ?? v.fileName ?? v.doc.id,
  sha256: v.doc.id,
  doc: v.doc,
  original: original,
  addedAt: v.addedAt,
  sourcePath: v.sourcePath,
);

/// Papers the owner added, each original with its copies.
List<PaperSource> sourcesFromVault(List<VaultDoc> all) => [
  for (final v in all)
    if (!v.isDemo && v.copyOf == null) sourceFromVault(v, all: all),
];

/// One original the owner added, with any copies checked against it.
PaperSource sourceFromVault(VaultDoc v, {List<VaultDoc> all = const []}) {
  final date = renewalDateOf(v.doc);
  return PaperSource(
    id: v.doc.id,
    title: docTitle(v.doc.type),
    shortTitle: docTitle(v.doc.type),
    statusText: date == null
        ? 'Saved as your original'
        : 'Renews ${date.day} ${_titleMonth(date.month)}',
    copies: [
      _snapshot(v, original: true),
      for (final c in all)
        if (c.copyOf == v.doc.id) _snapshot(c, original: false),
    ],
  );
}

const _shortMonths = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "4 Nov 2026, 9:12 pm".
String friendlyDate(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  return '${d.day} ${_shortMonths[d.month - 1]} ${d.year}, $h:$m ${d.hour < 12 ? 'am' : 'pm'}';
}

String _titleMonth(int m) {
  final s = _months[m - 1];
  return s[0] + s.substring(1).toLowerCase();
}

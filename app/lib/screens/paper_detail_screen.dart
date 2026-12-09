import '../data/derived_state.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../data/derived.dart' show friendlyDate;
import '../data/sample_data.dart';
import '../models/models.dart';
import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import '../widgets/buttons.dart';
import '../widgets/cards.dart';
import '../widgets/chips.dart';
import '../widgets/layout.dart';
import '../widgets/seal_ring.dart';

/// 06 Paper detail: details read from the paper, and where every copy lives.
class PaperDetailScreen extends StatelessWidget {
  const PaperDetailScreen({super.key, required this.paperId});
  final String paperId;

  @override
  Widget build(BuildContext context) {
    context.derived; // rebuild when papers or alerts change
    final paper = SampleData.paperById(paperId);
    final wide = Breakpoints.isWide(context);

    final header = Row(
      children: [
        SealRing.forPaper(paper, size: wide ? 110 : 76),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              StatusChip(
                paper.hasChange ? 'Changed: 1 detail' : paper.statusText,
                tone: paper.status.tone,
              ),
              const SizedBox(height: 6),
              Text(
                _savedLine(paper),
                style: AppText.small,
              ),
            ],
          ),
        ),
      ],
    );

    final fields = AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Details we read from this paper', style: AppText.smallBold),
          const SizedBox(height: 10),
          Wrap(
            spacing: 24,
            runSpacing: 12,
            children: [
              for (final f in paper.fields)
                SizedBox(
                  width: wide ? 220 : 150,
                  child: Container(
                    padding: f.isChanged
                        ? const EdgeInsets.symmetric(horizontal: 8, vertical: 4)
                        : EdgeInsets.zero,
                    decoration: f.isChanged
                        ? BoxDecoration(
                            color: AppColors.badTint,
                            borderRadius: BorderRadius.circular(10),
                          )
                        : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          f.label,
                          style: f.isChanged
                              ? AppText.smallBold.copyWith(color: AppColors.bad)
                              : AppText.small,
                        ),
                        Text(
                          f.isChanged ? '${f.value} (was ${f.was})' : f.value,
                          style: AppText.t3.copyWith(
                            color: f.isChanged ? AppColors.bad : AppColors.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );

    final where = AppCard(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionTitle(
            'Where it lives',
            action: 'All places',
            onAction: () => context.go('/locations'),
          ),
          CopyLines(paper.copies),
          if (paper.copies.length == 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: InfoBanner(
                tone: Tone.look,
                child: Text(
                  'Only one copy exists. Add a backup on another device or in the cloud.',
                  style: AppText.body,
                ),
              ),
            ),
        ],
      ),
    );

    final history = AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('History', style: AppText.t2),
          const SizedBox(height: 8),
          for (final h in _history(paper)) h,
        ],
      ),
    );

    final actions = <Widget>[
      if (paper.hasChange)
        AppButton.primary(
          'See what changed',
          onPressed: () => context.go('/papers/${paper.id}/changed'),
        ),
      AppButton.secondary(
        'Check another copy of this paper',
        onPressed: () => context.go('/check-file'),
      ),
    ];

    final main = <Widget>[header, fields, if (wide) history];
    final side = <Widget>[where, ...actions];

    return PageScaffold(
      title: paper.title,
      backTo: '/papers',
      maxWidth: wide ? 1180 : 640,
      children: [
        if (wide)
          TwoCol(main: main, side: side, sideWidth: 420)
        else ...[
          header,
          fields,
          where,
          ...actions,
        ],
      ],
    );
  }
}

String _savedLine(Paper paper) {
  final original = paper.copies.where((c) => c.state == CopyState.original).firstOrNull;
  if (original?.addedAt == null) return 'Sample paper, for trying the app.';
  return 'Original saved ${friendlyDate(original!.addedAt!)}.';
}

/// Newest first: each copy that was checked, then the original.
List<Widget> _history(Paper paper) {
  final changed = paper.fields.where((f) => f.isChanged).map((f) => '${f.label} ${f.was} to ${f.value}').join('; ');
  final copies = [...paper.copies]
    ..sort((a, b) => (b.addedAt ?? DateTime(0)).compareTo(a.addedAt ?? DateTime(0)));
  String when(PaperCopy c) => c.addedAt == null ? c.path : '${friendlyDate(c.addedAt!)} · ${c.path}';
  return [
    for (final c in copies)
      switch (c.state) {
        CopyState.original => _HistoryLine(Tone.ok, 'Saved as original on ${c.placeName}', when(c)),
        CopyState.same => _HistoryLine(Tone.ok, 'Copy on ${c.placeName}: no change', when(c)),
        CopyState.review => _HistoryLine(Tone.look, 'Copy on ${c.placeName}: worth a look', when(c)),
        CopyState.changed => _HistoryLine(
          Tone.bad,
          'Copy on ${c.placeName} differs',
          changed.isEmpty ? when(c) : '${when(c)} · $changed',
        ),
      },
  ];
}

class _HistoryLine extends StatelessWidget {
  const _HistoryLine(this.tone, this.title, this.when);
  final Tone tone;
  final String title;
  final String when;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 6),
            width: 12,
            height: 12,
            decoration: BoxDecoration(color: tone.fg, shape: BoxShape.circle),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppText.t3),
                Text(when, style: AppText.small),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

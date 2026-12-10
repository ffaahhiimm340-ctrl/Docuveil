import '../data/derived_state.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../data/sample_data.dart';
import '../models/models.dart';
import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import '../widgets/buttons.dart';
import '../widgets/cards.dart';
import '../widgets/chips.dart';
import '../widgets/layout.dart';

/// 14 Alerts: sorted by urgency, with the place a problem was found.
class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key});

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  /// `all`, `urgent`, `check` or `reminder`.
  String _filter = 'all';

  @override
  Widget build(BuildContext context) {
    context.derived; // rebuild when papers or alerts change
    final all = SampleData.alerts;
    // Three counts that never overlap, so they add up to "All":
    //  urgent    = needs action now (a changed paper, an expired date, a guard warning)
    //  to check  = something about a paper to look at (not yet certain, one copy only)
    //  reminders = dates coming up
    final urgent = all.where((a) => a.group == 'urgent').toList();
    final check = all.where((a) => a.toCheck).toList();
    final reminders = all.where((a) => a.group == 'soon' && a.reminder).toList();
    final info = all.where((a) => a.group == 'info').toList();
    final wide = Breakpoints.isWide(context);

    bool show(String f) => _filter == 'all' || _filter == f;

    // Every card is its own child of the page list, so a long list is only
    // built as it scrolls into view.
    List<Widget> section(String label, Color color, List<AlertItem> items) => [
      if (items.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(label, style: AppText.smallBold.copyWith(color: color)),
        ),
      for (final a in items) _AlertCard(a),
    ];

    return PageScaffold(
      title: 'Alerts',
      back: false,
      bigTitle: true,
      maxWidth: wide ? 760 : 640,
      gap: 8,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OptionPill(
              'All ${all.length}',
              selected: _filter == 'all',
              onTap: () => setState(() => _filter = 'all'),
            ),
            OptionPill(
              'Urgent ${urgent.length}',
              selected: _filter == 'urgent',
              onTap: () => setState(() => _filter = 'urgent'),
            ),
            OptionPill(
              'To check ${check.length}',
              selected: _filter == 'check',
              onTap: () => setState(() => _filter = 'check'),
            ),
            OptionPill(
              'Reminders ${reminders.length}',
              selected: _filter == 'reminder',
              onTap: () => setState(() => _filter = 'reminder'),
            ),
          ],
        ),
        if (all.isEmpty)
          Text('No alerts. Everything you saved matches your originals.', style: AppText.sub),
        if (show('urgent')) ...section('URGENT: ACT TODAY', AppColors.bad, urgent),
        if (show('check')) ...section('NEEDS A CHECK', AppColors.warn, check),
        if (show('reminder')) ...section('REMINDERS: DATES COMING UP', AppColors.ink2, reminders),
        if (_filter == 'all') ...section('FOR YOUR INFORMATION', AppColors.ink2, info),
      ],
    );
  }
}

class _AlertCard extends StatelessWidget {
  const _AlertCard(this.alert);
  final AlertItem alert;

  @override
  Widget build(BuildContext context) {
    final paper = alert.paperId == null
        ? null
        : SampleData.paperOrNull(alert.paperId!);
    return AppCard(
      borderColor: alert.group == 'urgent' ? AppColors.bad : null,
      onTap: () {
        if (alert.group == 'urgent' && !alert.reminder && paper != null && paper.hasChange) {
          context.go('/papers/${paper.id}/changed');
        } else if (paper != null) {
          context.go('/papers/${paper.id}');
        } else {
          context.go('/devices');
        }
      },
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconTile(alert.tone.icon, tone: alert.tone),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(alert.title, style: AppText.t3),
                Text(alert.text, style: AppText.sub),
                if (alert.group == 'urgent' && !alert.reminder && paper != null) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final c in paper.copies) LocChip.forCopy(c),
                      if (alert.when != null)
                        Text(alert.when!, style: AppText.small),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

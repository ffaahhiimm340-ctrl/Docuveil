import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../data/audit_rows.dart';
import '../data/reminders.dart';
import '../data/vault.dart';
import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import '../widgets/buttons.dart';
import '../widgets/cards.dart';
import '../widgets/chips.dart';
import '../widgets/layout.dart';

extension VerdictX on Verdict {
  Tone get tone => switch (this) {
    Verdict.fine => Tone.ok,
    Verdict.look => Tone.look,
    Verdict.fix => Tone.bad,
  };
  String get label => switch (this) {
    Verdict.fine => 'Fine',
    Verdict.look => 'Worth a look',
    Verdict.fix => 'Needs fixing',
  };
}

/// 12 Check before applying: do all my papers agree for this purpose?
class AuditScreen extends StatefulWidget {
  const AuditScreen({super.key});

  @override
  State<AuditScreen> createState() => _AuditScreenState();
}

class _AuditScreenState extends State<AuditScreen> {
  static const _purposes = ['PAN and Aadhaar link', 'Passport', 'Exam form'];
  String get _purpose => selectedPurpose;

  @override
  void initState() {
    super.initState();
    Vault.docs.addListener(_refresh);
  }

  @override
  void dispose() {
    Vault.docs.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final wide = Breakpoints.isWide(context);
    // The engine compares the papers in the vault, so the result follows the
    // purpose picked above.
    final view = buildAuditView(Vault.originals, purposeFor(_purpose));
    int count(Verdict v) => view.count(v);

    final purposes = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (wide) Text('I am applying for:', style: AppText.t3),
        for (final p in _purposes)
          OptionPill(
            p,
            selected: p == _purpose,
            onTap: () => setState(() => selectedPurpose = p),
          ),
      ],
    );

    final counts = Row(
      children: [
        for (final v in Verdict.values.reversed) ...[
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              decoration: BoxDecoration(
                color: v.tone.bg,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  Text(
                    '${count(v)}',
                    style: AppText.num(24).copyWith(color: v.tone.fg),
                  ),
                  Text(
                    v.label,
                    textAlign: TextAlign.center,
                    style: AppText.smallBold.copyWith(
                      color: v.tone.fg,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (v != Verdict.fine) const SizedBox(width: 8),
        ],
      ],
    );

    /// A paper that agrees with the odd one out, to show beside it.
    int refOf(AuditRow r) => r.values.indexWhere(
      (v) => v != null,
      r.oddIndex == 0 ? 1 : 0,
    );

    final cards = <Widget>[
      for (final r in view.actionable)
        AppCard(
          borderColor: r.verdict == Verdict.fix
              ? AppColors.bad
              : AppColors.warnBorder,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text(r.detail, style: AppText.t2)),
                  StatusChip(r.verdict.label, tone: r.verdict.tone),
                ],
              ),
              const SizedBox(height: 8),
              if (r.verdict == Verdict.fix) ...[
                Row(
                  children: [
                    Expanded(
                      child: _Value(
                        '${view.papers[refOf(r)]} · ${view.where[refOf(r)]}',
                        r.values[refOf(r)] ?? '',
                        Tone.gray,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _Value(
                        '${view.papers[r.oddIndex!]} · ${view.where[r.oddIndex!]}',
                        r.values[r.oddIndex!] ?? '',
                        Tone.bad,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text.rich(
                  TextSpan(
                    style: AppText.body,
                    children: [
                      TextSpan(text: 'Fix: ', style: AppText.bodyBold),
                      TextSpan(text: r.advice ?? ''),
                    ],
                  ),
                ),
              ] else
                Text.rich(
                  TextSpan(
                    style: AppText.body,
                    children: [
                      TextSpan(text: '${view.papers[refOf(r)]} says '),
                      TextSpan(
                        text: r.values[refOf(r)],
                        style: AppText.bodyBold,
                      ),
                      TextSpan(
                        text: '. ${view.papers[r.oddIndex!]} (${view.where[r.oddIndex!]}) says ',
                      ),
                      TextSpan(
                        text: r.values[r.oddIndex!],
                        style: AppText.bodyBold,
                      ),
                      TextSpan(text: '. ${_sentence(r.reason)}'),
                    ],
                  ),
                ),
            ],
          ),
        ),
      for (final r in view.rows.where(
        (r) =>
            r.verdict == Verdict.fine &&
            r.values.whereType<String>().toSet().length > 1,
      ))
        InfoBanner(
          tone: Tone.ok,
          child: Text.rich(
            TextSpan(
              style: AppText.body,
              children: [
                TextSpan(text: '${r.detail} is fine. ', style: AppText.bodyBold),
                TextSpan(
                  text:
                      '${r.values.whereType<String>().toSet().map((v) => '"$v"').join(' and ')} match.',
                ),
              ],
            ),
          ),
        ),
    ];

    final steps = _Steps(view: view);

    return PageScaffold(
      title: 'Check before applying',
      subtitle: wide
          ? 'We compare your papers with each other so a small mismatch does not stop your application.'
          : null,
      back: false,
      bigTitle: true,
      maxWidth: wide ? 1180 : 640,
      bottom: wide
          ? null
          : [
              AppButton.primary(
                'Show me the fix steps',
                onPressed: () => context.go('/audit/fix'),
              ),
            ],
      children: [
        purposes,
        if (wide)
          TwoCol(
            sideWidth: 380,
            main: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final v in Verdict.values.reversed)
                    StatusChip(
                      '${count(v)} ${v.label.toLowerCase()}',
                      tone: v.tone,
                    ),
                ],
              ),
              _Table(view),
              Text(
                '"R" and "Rajesh" count as the same name, so they are marked Fine. A different date of birth never counts as the same, so it is marked Needs fixing.',
                style: AppText.sub,
              ),
            ],
            side: [steps],
          )
        else ...[
          counts,
          ...cards,
        ],
      ],
    );
  }
}

/// "spelling differs" -> "Spelling differs."
String _sentence(String? s) =>
    s == null || s.isEmpty ? '' : '${s[0].toUpperCase()}${s.substring(1)}.';

class _Value extends StatelessWidget {
  const _Value(this.label, this.value, this.tone);
  final String label;
  final String value;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: tone == Tone.bad ? AppColors.badTint : AppColors.bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: AppText.small.copyWith(
              color: tone == Tone.bad ? AppColors.bad : AppColors.ink2,
              fontSize: 14,
            ),
          ),
          Text(value, style: AppText.t3),
        ],
      ),
    );
  }
}

class _Table extends StatelessWidget {
  const _Table(this.view);
  final AuditView view;

  /// Fixed column widths: with many papers, equal shares of the page left
  /// each column a few letters wide. The table scrolls sideways instead.
  static const _detailW = 150.0, _paperW = 170.0, _resultW = 130.0, _gap = 16.0;

  @override
  Widget build(BuildContext context) {
    final papers = view.papers, places = view.where, rows = view.rows;
    // Plus the 14px padding on each side of a row.
    final width = _detailW + papers.length * _paperW + _resultW + _gap * (papers.length + 2) + 28;

    Widget cell(double w, Widget child) => Padding(
      padding: const EdgeInsets.only(right: _gap),
      child: SizedBox(width: w, child: child),
    );

    Widget head(String t, String w) => cell(
      _paperW,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t, style: AppText.smallBold, maxLines: 2, overflow: TextOverflow.ellipsis),
          Text(w, style: AppText.small.copyWith(fontSize: 13), maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
      ),
    );

    return AppCard(
      radius: 24,
      padding: const EdgeInsets.all(8),
      child: LayoutBuilder(
        builder: (context, box) {
          final table = SizedBox(
            width: width > box.maxWidth ? width : box.maxWidth,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      cell(_detailW, Text('Detail', style: AppText.smallBold)),
                      for (var i = 0; i < papers.length; i++) head(papers[i], places[i]),
                      cell(_resultW, Text('Result', style: AppText.smallBold)),
                    ],
                  ),
                ),
                for (final r in rows) ...[
                  Divider(height: 1, color: AppColors.line),
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        cell(_detailW, Text(r.detail, style: AppText.t3)),
                        for (var i = 0; i < papers.length; i++)
                          cell(
                            _paperW,
                            Tooltip(
                              // A long value is cut to three lines; hover or
                              // long-press shows all of it.
                              message: r.values[i] ?? 'Not shown',
                              child: Container(
                                padding: i == r.oddIndex
                                    ? const EdgeInsets.symmetric(horizontal: 8, vertical: 6)
                                    : EdgeInsets.zero,
                                decoration: i == r.oddIndex
                                    ? BoxDecoration(
                                        color: r.verdict.tone.bg,
                                        borderRadius: BorderRadius.circular(8),
                                      )
                                    : null,
                                child: Text(
                                  r.values[i] ?? 'Not shown',
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.body.copyWith(
                                    color: i == r.oddIndex
                                        ? r.verdict.tone.fg
                                        : (r.values[i] == null ? AppColors.ink2 : AppColors.ink),
                                    fontWeight: i == r.oddIndex ? FontWeight.w700 : FontWeight.w400,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        cell(
                          _resultW,
                          Align(
                            alignment: Alignment.centerLeft,
                            child: StatusChip(r.verdict.label, tone: r.verdict.tone, compact: true),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          );
          return SingleChildScrollView(scrollDirection: Axis.horizontal, child: table);
        },
      ),
    );
  }
}

class _Steps extends StatelessWidget {
  const _Steps({required this.view});
  final AuditView view;

  @override
  Widget build(BuildContext context) {
    final todo = view.actionable;
    return AppCard(
      radius: 24,
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Fix these, in this order', style: AppText.t2),
          const SizedBox(height: 14),
          if (todo.isEmpty)
            const FixStep(
              1,
              Tone.ok,
              'Your papers agree',
              'Nothing to fix before you apply.',
            ),
          for (var i = 0; i < todo.length; i++)
            FixStep(
              i + 1,
              todo[i].verdict.tone,
              '${todo[i].detail}: ${view.papers[todo[i].oddIndex!]} needs attention',
              todo[i].advice ?? '',
            ),
          const SizedBox(height: 4),
          AppButton.primary(
            'Save these steps as a checklist',
            onPressed: () => context.go('/audit/fix'),
          ),
        ],
      ),
    );
  }
}

/// One numbered step in a fix list.
class FixStep extends StatelessWidget {
  const FixStep(
    this.n,
    this.tone,
    this.title,
    this.text, {
    super.key,
    this.chips = const [],
  });

  final int n;
  final Tone tone;
  final String title;
  final String text;
  final List<Widget> chips;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: tone.fg, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Text('$n', style: AppText.t3.copyWith(color: AppColors.onBrand)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppText.t3),
                const SizedBox(height: 2),
                Text(text, style: AppText.sub),
                if (chips.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 6, children: chips),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 13 Fix steps: the same list as a checklist with a weekly reminder.
class FixStepsScreen extends StatefulWidget {
  const FixStepsScreen({super.key});

  @override
  State<FixStepsScreen> createState() => _FixStepsScreenState();
}

class _FixStepsScreenState extends State<FixStepsScreen> {
  Future<void> _changed() async {
    await saveDoneSteps();
    await ReminderPrefs.save();
    await Reminders.reschedule();
  }

  @override
  Widget build(BuildContext context) {
    final purpose = selectedPurpose;
    final view = buildAuditView(Vault.originals, purposeFor(purpose));
    final todo = view.actionable;
    final done = todo.where((r) => doneSteps.contains(stepKey(r))).length;
    final firstOpen = todo.where((r) => !doneSteps.contains(stepKey(r)));

    return PageScaffold(
      title: 'Fix these, in order',
      backTo: '/audit',
      bottom: [
        AppButton.primary(
          'Save this checklist',
          onPressed: () => context.go('/'),
        ),
        if (firstOpen.isNotEmpty)
          AppButton.secondary(
            'I fixed the ${view.papers[firstOpen.first.oddIndex!].toLowerCase()}: scan it again',
            onPressed: () => context.go('/add'),
          ),
      ],
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text(purpose, style: AppText.t3)),
                  Text('$done of ${todo.length} done', style: AppText.smallBold),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: LinearProgressIndicator(
                  value: todo.isEmpty ? 1 : done / todo.length,
                  minHeight: 10,
                  color: AppColors.brand,
                  backgroundColor: AppColors.line,
                ),
              ),
            ],
          ),
        ),
        if (todo.isEmpty)
          const AppCard(
            child: FixStep(
              1,
              Tone.ok,
              'Your papers agree',
              'Nothing to fix before you apply.',
            ),
          ),
        for (final (i, r) in todo.indexed)
          AppCard(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: FixStep(
                    i + 1,
                    r.verdict.tone,
                    '${r.detail}: ${view.papers[r.oddIndex!]} needs attention',
                    r.advice ?? '',
                    chips: [
                      LocChip(
                        '${view.papers[r.oddIndex!]} · ${view.where[r.oddIndex!]}',
                        tone: r.verdict.tone,
                      ),
                    ],
                  ),
                ),
                Checkbox(
                  value: doneSteps.contains(stepKey(r)),
                  onChanged: (v) => setState(() {
                    v == true
                        ? doneSteps.add(stepKey(r))
                        : doneSteps.remove(stepKey(r));
                    _changed();
                  }),
                ),
              ],
            ),
          ),
        AppCard(
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Remind me weekly', style: AppText.t3),
                    Text(
                      'Until all ${todo.length} steps are done.',
                      style: AppText.small,
                    ),
                  ],
                ),
              ),
              Switch(
                value: ReminderPrefs.weeklyFixSteps,
                onChanged: (v) {
                  setState(() => ReminderPrefs.weeklyFixSteps = v);
                  _changed();
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

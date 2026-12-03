import 'package:docuveil_engine/docuveil_engine.dart'
    show ChangeKind, ChangeReport, DocType, Verdict, fieldLabel;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../data/audit_rows.dart' show docTitle;
import '../data/derived.dart' show friendlyDate;
import '../data/intake.dart';
import '../data/vault.dart';
import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import '../widgets/buttons.dart';
import '../widgets/cards.dart';
import '../widgets/chips.dart';
import '../widgets/layout.dart';

/// 11 Check a file: compare any copy against the saved original, without
/// saving it.
class CheckFileScreen extends StatefulWidget {
  const CheckFileScreen({super.key});

  @override
  State<CheckFileScreen> createState() => _CheckFileScreenState();
}

class _CheckFileScreenState extends State<CheckFileScreen> {
  static const _types = <String, DocType?>{
    'Find out for me': null,
    'Aadhaar-style ID': DocType.aadhaar,
    'PAN-style card': DocType.pan,
    'Marksheet': DocType.marksheet,
    'Insurance policy': DocType.insurance,
    'Certificate': DocType.certificate,
  };

  String _type = 'Find out for me';
  IntakeDraft? _file;
  VaultDoc? _original;
  bool _busy = false;

  List<VaultDoc> get _originals => [
    for (final v in Vault.originals)
      if (!v.isDemo && v.doc.type == (_file?.type ?? _types[_type])) v,
  ];

  Future<void> _pick() async {
    setState(() => _busy = true);
    try {
      final IntakeDraft? d;
      try {
        d = await Intake.pickAndRead(_types[_type], forAdd: false);
      } on UnknownType catch (e) {
        if (mounted) _cannotTell(e);
        return;
      }
      if (d == null) return;
      final got = d;
      setState(() {
        _file = d;
        _type = _types.entries.firstWhere((e) => e.value == got.type).key;
        _original = Intake.likelyOriginal(got) ??
            (Intake.candidatesFor(got).isEmpty ? null : Intake.candidatesFor(got).first);
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _cannotTell(UnknownType e) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(e.message), behavior: SnackBarBehavior.floating),
  );

  @override
  Widget build(BuildContext context) {
    final file = _file, original = _original;
    final report = file != null && original != null
        ? Intake.compareWith(original, file)
        : null;
    final options = _originals;

    return PageScaffold(
      title: 'Check a file',
      backTo: '/add',
      bottom: [
        AppButton.primary(
          _busy ? 'Reading...' : (file == null ? 'Pick a file' : 'Check another file'),
          onPressed: _busy ? null : _pick,
        ),
      ],
      children: [
        Text(
          'Got a copy from someone or somewhere? See if it still matches your original. Nothing is saved.',
          style: AppText.sub,
        ),
        Text('What kind of paper is it?', style: AppText.t3),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in _types.keys)
              OptionPill(
                t,
                selected: t == _type,
                onTap: () => setState(() {
                  _type = t;
                  _file = null;
                  _original = null;
                }),
              ),
          ],
        ),
        if (options.isEmpty)
          InfoBanner(
            tone: Tone.look,
            child: Text(
              'You have not saved an original ${_type.toLowerCase()} yet. Add your original first, then check copies against it.',
              style: AppText.body,
            ),
          ),
        if (file != null)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('File you picked', style: AppText.smallBold),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const IconTile(Icons.description_outlined),
                    const SizedBox(width: 14),
                    Expanded(child: Text(file.fileName, style: AppText.t3)),
                  ],
                ),
                if (file.problem != null) ...[
                  const SizedBox(height: 6),
                  Text(file.problem!, style: AppText.small),
                ],
              ],
            ),
          ),
        if (file != null && options.isNotEmpty)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Compared with your original', style: AppText.smallBold),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final o in options)
                      OptionPill(
                        '${docTitle(o.doc.type)} · ${o.fileName ?? o.location}',
                        selected: o.doc.id == original?.doc.id,
                        onTap: () => setState(() => _original = o),
                      ),
                  ],
                ),
                if (original?.addedAt != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Saved as your original on ${friendlyDate(original!.addedAt!)}.',
                    style: AppText.small,
                  ),
                ],
              ],
            ),
          ),
        if (report != null) _Result(report),
        if (report != null && report.verdict == Verdict.tampered)
          AppButton.secondary(
            'Save it as a copy, to keep a record',
            onPressed: () async {
              file!.copyOf = original!.doc.id;
              await Intake.save(file);
              if (context.mounted) context.go('/papers/${original.doc.id}/changed');
            },
          ),
      ],
    );
  }
}

class _Result extends StatelessWidget {
  const _Result(this.report);

  final ChangeReport report;

  @override
  Widget build(BuildContext context) {
    final (tone, title, icon) = switch (report.verdict) {
      Verdict.unchanged => (Tone.ok, 'The same file as your original', Icons.check_circle_outline_rounded),
      Verdict.harmless => (Tone.ok, 'Matches your original', Icons.check_circle_outline_rounded),
      Verdict.review => (Tone.look, 'Worth a look', Icons.warning_amber_rounded),
      Verdict.tampered => (Tone.bad, 'Not the same as your original', Icons.dangerous_outlined),
    };
    return AppCard(
      color: tone == Tone.bad ? AppColors.badTint : AppColors.card,
      borderColor: tone == Tone.look ? AppColors.warnBorder : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: tone.fg, size: 28),
              const SizedBox(width: 10),
              Expanded(
                child: Text(title, style: AppText.t2.copyWith(color: tone.fg)),
              ),
            ],
          ),
          for (final c in report.changes) ...[
            const SizedBox(height: 8),
            if (c.kind == ChangeKind.modified)
              Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(fieldLabel(c.field), style: AppText.smallBold),
                  Text.rich(
                    TextSpan(
                      style: AppText.num(22),
                      children: [
                        TextSpan(
                          text: c.oldValue,
                          style: const TextStyle(
                            decoration: TextDecoration.lineThrough,
                            color: AppColors.ink2,
                          ),
                        ),
                        const TextSpan(text: ' to '),
                        TextSpan(text: c.newValue, style: TextStyle(color: tone.fg)),
                      ],
                    ),
                  ),
                  if (c.possibleOcr)
                    Text('(may be the scan)', style: AppText.small),
                ],
              )
            else
              Text(c.describe(), style: AppText.body),
          ],
          if (report.changes.isEmpty && report.verdict == Verdict.review)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(report.summary(), style: AppText.body),
            ),
          if (report.harmlessNotes.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Ignored as harmless: ${report.harmlessNotes.join('; ')}.',
              style: AppText.small,
            ),
          ],
        ],
      ),
    );
  }
}

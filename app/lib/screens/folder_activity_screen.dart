import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;

import '../data/folder_activity.dart';
import '../data/vault.dart';
import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import '../widgets/buttons.dart';
import '../widgets/cards.dart';
import '../widgets/chips.dart';
import '../widgets/layout.dart';

const _periods = [
  ('Last hour', Duration(hours: 1)),
  ('Today', Duration(days: 1)),
  ('7 days', Duration(days: 7)),
];

bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

String _ago(DateTime? t) {
  if (t == null) return 'no activity';
  final d = DateTime.now().difference(t);
  if (d.inSeconds < 60) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

String _dur(Duration d) {
  if (d.inSeconds < 1) return 'under 1 s';
  if (d.inSeconds < 60) return '${d.inSeconds} s';
  if (d.inMinutes < 60) return '${d.inMinutes} min ${d.inSeconds % 60} s';
  return '${d.inHours} h ${d.inMinutes % 60} min';
}

String _clock(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

/// Rebuilds when activity arrives, and every few seconds for "in use now".
mixin _Live<T extends StatefulWidget> on State<T> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    FolderActivity.events.addListener(_changed);
    FolderActivity.openNow.addListener(_changed);
    FolderActivity.enabled.addListener(_changed);
    FolderActivity.problem.addListener(_changed);
    FolderActivity.needsSetup.addListener(_changed);
    _tick = Timer.periodic(const Duration(seconds: 5), (_) => _changed());
    if (_android) FolderActivity.attribute();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _tick?.cancel();
    FolderActivity.events.removeListener(_changed);
    FolderActivity.openNow.removeListener(_changed);
    FolderActivity.enabled.removeListener(_changed);
    FolderActivity.problem.removeListener(_changed);
    FolderActivity.needsSetup.removeListener(_changed);
    super.dispose();
  }
}

/// Folder activity: like Task Manager, but for folders. Which apps used the
/// owner's folders, when, for how long, and which still have files open.
class FolderActivityScreen extends StatefulWidget {
  const FolderActivityScreen({super.key});

  @override
  State<FolderActivityScreen> createState() => _FolderActivityScreenState();
}

class _FolderActivityScreenState extends State<FolderActivityScreen> with _Live {
  int _period = 1;
  bool _busy = false;
  String? _error;

  Future<void> _switchOn() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await FolderActivity.enable();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = err;
    });
  }

  Future<void> _finishSetup() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await FolderActivity.finishSetup();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final wide = Breakpoints.isWide(context);
    final on = FolderActivity.enabled.value;
    final sums = FolderActivity.summaries(period: _periods[_period].$2);
    final all = <String, AppUse>{};
    final hours = List<int>.filled(24, 0);
    var files = <String>{};
    for (final s in sums) {
      for (var h = 0; h < 24; h++) {
        hours[h] += s.hours[h];
      }
      for (final a in s.apps.values) {
        final t = all.putIfAbsent(a.app, () => AppUse(a.app));
        t.uses += a.uses;
        t.held += a.held;
        t.writes += a.writes;
        t.deletes += a.deletes;
        t.inUseNow = t.inUseNow || a.inUseNow;
        t.likely = t.likely || a.likely;
        t.files.addAll(a.files);
        if (a.last != null && (t.last == null || a.last!.isAfter(t.last!))) t.last = a.last;
      }
      files = {...files, for (final u in s.uses) u.path};
    }
    final openNow = FolderActivity.openNow.value.length;

    return PageScaffold(
      title: 'Folder activity',
      subtitle: wide ? 'Which apps use your folders, when, for how long, and which still have files open.' : null,
      backTo: '/',
      maxWidth: wide ? 1180 : 640,
      children: [
        if (!on)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const IconTile(Icons.query_stats_rounded),
                    const SizedBox(width: 12),
                    Expanded(child: Text('See what touches your files', style: AppText.t2)),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  _android
                      ? 'Docuveil notes every file added, changed or deleted in Download, Documents, WhatsApp, Telegram, Pictures and the camera folder, and which app was on screen at that moment. Android does not let any app see exactly which app opened a file, so the app is shown as "likely".'
                      : 'Docuveil records which programs open, change, rename or delete files in your Downloads, Documents, Desktop and the folders your papers are in, when, and for how long. It reads Windows\' own activity log, which needs administrator permission once. It keeps recording while Docuveil is closed and after you restart, until you switch it off here.',
                  style: AppText.body,
                ),
                const SizedBox(height: 6),
                Text('Everything stays on this device, in your encrypted vault.', style: AppText.small),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!, style: AppText.smallBold.copyWith(color: AppColors.bad)),
                ],
                const SizedBox(height: 12),
                AppButton.primary(
                  _busy ? 'Waiting for permission...' : 'Switch on',
                  onPressed: _busy ? null : _switchOn,
                ),
              ],
            ),
          ),
        if (on && FolderActivity.needsSetup.value)
          InfoBanner(
            tone: Tone.look,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Finish setup so recording also continues after you quit Docuveil and restart the computer. Windows will ask for administrator permission once.',
                  style: AppText.body,
                ),
                if (_error != null) ...[
                  const SizedBox(height: 6),
                  Text(_error!, style: AppText.smallBold.copyWith(color: AppColors.bad)),
                ],
                const SizedBox(height: 8),
                AppButton.primary(
                  _busy ? 'Waiting for permission...' : 'Finish setup',
                  onPressed: _busy ? null : _finishSetup,
                ),
              ],
            ),
          ),
        if (on && FolderActivity.problem.value != null)
          InfoBanner(tone: Tone.look, child: Text(FolderActivity.problem.value!, style: AppText.body)),
        if (on)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (var i = 0; i < _periods.length; i++)
                OptionPill(_periods[i].$1, selected: _period == i, onTap: () => setState(() => _period = i)),
              if (_android)
                TextButton(onPressed: FolderActivity.requestUsageAccess, child: const Text('Usage access')),
              TextButton(
                onPressed: () async {
                  await FolderActivity.disable();
                },
                child: const Text('Switch off'),
              ),
            ],
          ),
        if (on)
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _Stat('Apps', '${all.length}', Icons.apps_rounded),
              _Stat('Files used', '${files.length}', Icons.insert_drive_file_outlined),
              if (!_android) _Stat('Open right now', '$openNow', Icons.lock_clock_outlined, tone: openNow > 0 ? Tone.look : Tone.ok),
              _Stat('Changes', '${all.values.fold<int>(0, (n, a) => n + a.writes + a.deletes)}', Icons.edit_note_rounded),
            ],
          ),
        if (on)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Activity by hour', style: AppText.t3),
                Text('All followed folders, ${_periods[_period].$1.toLowerCase()}.', style: AppText.small),
                const SizedBox(height: 12),
                SizedBox(height: 130, child: HourBars(hours)),
              ],
            ),
          ),
        if (on && all.isNotEmpty)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_android ? 'Apps (likely)' : 'Apps using your folders', style: AppText.t3),
                const SizedBox(height: 8),
                AppTable(apps: all.values.toList()..sort((a, b) => b.uses.compareTo(a.uses))),
              ],
            ),
          ),
        if (on) Text('Folders', style: AppText.t2),
        if (on)
          for (final s in sums)
            AppCard(
              onTap: () => context.go('/activity/folder', extra: s.folder),
              child: Row(
                children: [
                  IconTile(Icons.folder_outlined, tone: s.openNow.isNotEmpty ? Tone.look : Tone.brand),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.name, style: AppText.t3),
                        PathText(s.folder),
                        const SizedBox(height: 4),
                        Text(
                          s.uses.isEmpty && s.openNow.isEmpty
                              ? 'No activity ${_periods[_period].$1.toLowerCase()}'
                              : '${s.uses.length} use${s.uses.length == 1 ? '' : 's'} by ${s.apps.length} app${s.apps.length == 1 ? '' : 's'} · last ${_ago(s.last)}',
                          style: AppText.small,
                        ),
                        if (s.apps.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final a in s.byApp.take(4))
                                StatusChip(
                                  '${a.name}${a.inUseNow ? ' · in use' : ''}',
                                  tone: a.inUseNow ? Tone.look : Tone.gray,
                                  compact: true,
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (wide) SizedBox(width: 160, height: 44, child: HourBars(s.hours, labels: false)),
                  Icon(Icons.chevron_right_rounded, color: AppColors.ink2),
                ],
              ),
            ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, this.icon, {this.tone = Tone.brand});
  final String label;
  final String value;
  final IconData icon;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 150,
      child: AppCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: tone.fg),
            const SizedBox(height: 6),
            Text(value, style: AppText.num(26, color: tone.fg)),
            Text(label, style: AppText.small),
          ],
        ),
      ),
    );
  }
}

/// App | Uses | Time open | Last used | Status, like Task Manager's list.
class AppTable extends StatelessWidget {
  const AppTable({super.key, required this.apps});
  final List<AppUse> apps;

  @override
  Widget build(BuildContext context) {
    final maxUses = apps.fold<int>(1, (m, a) => math.max(m, a.uses));
    Widget head(String t, {int flex = 2}) =>
        Expanded(flex: flex, child: Text(t, style: AppText.smallBold.copyWith(color: AppColors.ink2)));
    return Column(
      children: [
        Row(children: [
          head('App', flex: 4),
          head('Uses'),
          if (!_android) head('Time open'),
          head('Last used'),
          head('Status'),
        ]),
        Divider(color: AppColors.line),
        for (final a in apps)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  flex: 4,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(a.name, style: AppText.bodyBold, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: a.uses / maxUses,
                          minHeight: 6,
                          color: a.inUseNow ? AppColors.warn : AppColors.brand,
                          backgroundColor: AppColors.brandTint,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text('${a.uses}', style: AppText.body),
                  ),
                ),
                if (!_android) Expanded(flex: 2, child: Text(_dur(a.held), style: AppText.body)),
                Expanded(flex: 2, child: Text(a.inUseNow ? 'now' : _ago(a.last), style: AppText.body)),
                Expanded(
                  flex: 2,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: StatusChip(
                      a.inUseNow
                          ? 'In use'
                          : a.likely
                              ? 'Likely'
                              : a.writes + a.deletes > 0
                                  ? 'Changed files'
                                  : 'Ended',
                      tone: a.inUseNow
                          ? Tone.look
                          : a.writes + a.deletes > 0
                              ? Tone.brand
                              : Tone.gray,
                      compact: true,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 24 bars, one per hour of the day.
class HourBars extends StatelessWidget {
  const HourBars(this.hours, {super.key, this.labels = true});
  final List<int> hours;
  final bool labels;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _BarsPainter(hours, AppColors.brand, AppColors.brandTint, AppColors.ink2, labels, DateTime.now().hour),
      size: Size.infinite,
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.values, this.color, this.track, this.text, this.labels, this.nowHour);
  final List<int> values;
  final Color color;
  final Color track;
  final Color text;
  final bool labels;
  final int nowHour;

  @override
  void paint(Canvas canvas, Size size) {
    final labelH = labels ? 18.0 : 0.0;
    final h = size.height - labelH;
    final n = values.length;
    final slot = size.width / n;
    final maxV = math.max(1, values.fold<int>(0, math.max));
    final bar = Paint()..color = color;
    final now = Paint()..color = color.withValues(alpha: 0.55);
    final bg = Paint()..color = track;
    for (var i = 0; i < n; i++) {
      final x = i * slot + slot * 0.15;
      final w = slot * 0.7;
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, 0, w, h), const Radius.circular(3)), bg);
      if (values[i] > 0) {
        final bh = math.max(3.0, h * values[i] / maxV);
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(x, h - bh, w, bh), const Radius.circular(3)),
          i == nowHour ? now : bar,
        );
      }
      if (labels && i % 6 == 0) {
        final tp = TextPainter(
          text: TextSpan(text: '${i.toString().padLeft(2, '0')}:00', style: TextStyle(color: text, fontSize: 11)),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x, h + 4));
      }
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.values != values || old.color != color;
}

/// One folder: its apps, chart, a short analysis and the recent events.
class FolderDetailScreen extends StatefulWidget {
  const FolderDetailScreen({super.key, required this.folder});
  final String folder;

  @override
  State<FolderDetailScreen> createState() => _FolderDetailScreenState();
}

class _FolderDetailScreenState extends State<FolderDetailScreen> with _Live {
  int _period = 1;

  List<(Tone, String)> _analysis(FolderSummary s) {
    final out = <(Tone, String)>[];
    final apps = s.byApp;
    if (apps.isEmpty) return out;
    final busiest = apps.reduce((a, b) => a.uses >= b.uses ? a : b);
    out.add((Tone.brand, '${busiest.name} used this folder most: ${busiest.uses} time${busiest.uses == 1 ? '' : 's'}, ${busiest.files.length} file${busiest.files.length == 1 ? '' : 's'}.'));
    if (!_android) {
      final longest = apps.reduce((a, b) => a.held >= b.held ? a : b);
      if (longest.held.inSeconds >= 1) {
        out.add((Tone.brand, '${longest.name} kept files open the longest: ${_dur(longest.held)} in all.'));
      }
    }
    for (final o in s.openNow) {
      out.add((Tone.look, '${FolderActivity.appName(o.app)} has ${p.basename(o.path)} open right now (for ${_dur(DateTime.now().difference(o.since))}).'));
    }
    final changers = apps.where((a) => a.writes + a.deletes > 0).toList();
    for (final a in changers.take(3)) {
      out.add((
        Tone.look,
        '${a.name}${a.likely ? ' (likely)' : ''} ${a.writes > 0 ? 'added or changed ${a.writes} file${a.writes == 1 ? '' : 's'}' : ''}${a.writes > 0 && a.deletes > 0 ? ' and ' : ''}${a.deletes > 0 ? 'deleted ${a.deletes}' : ''}.'
      ));
    }
    // Papers the owner keeps in this folder, opened by other programs.
    final papers = {
      for (final v in Vault.docs.value)
        if (v.sourcePath != null) p.normalize(v.sourcePath!).toLowerCase(),
    };
    final touched = <String, Set<String>>{};
    for (final u in s.uses) {
      if (!papers.contains(p.normalize(u.path).toLowerCase())) continue;
      final n = FolderActivity.appName(u.app);
      if (n.startsWith('Docuveil')) continue;
      touched.putIfAbsent(n, () => {}).add(p.basename(u.path));
    }
    for (final e in touched.entries) {
      out.add((Tone.bad, '${e.key} used ${e.value.length} of your saved papers here: ${e.value.take(3).join(', ')}${e.value.length > 3 ? '...' : ''}.'));
    }
    if (_android && apps.any((a) => a.app.isEmpty)) {
      out.add((Tone.gray, 'Some changes have no likely app: Usage access is off, or they happened with no app on screen.'));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final wide = Breakpoints.isWide(context);
    final s = FolderActivity.summaries(period: _periods[_period].$2).firstWhere(
          (x) => x.folder == widget.folder,
          orElse: () => FolderSummary(widget.folder),
        );
    final recent = s.uses.reversed.take(60).toList();
    return PageScaffold(
      title: s.name,
      backTo: '/activity',
      maxWidth: wide ? 1180 : 640,
      children: [
        PathText(s.folder),
        Wrap(
          spacing: 8,
          children: [
            for (var i = 0; i < _periods.length; i++)
              OptionPill(_periods[i].$1, selected: _period == i, onTap: () => setState(() => _period = i)),
          ],
        ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Activity by hour', style: AppText.t3),
              const SizedBox(height: 12),
              SizedBox(height: 130, child: HourBars(s.hours)),
            ],
          ),
        ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('What we noticed', style: AppText.t3),
              const SizedBox(height: 8),
              if (s.uses.isEmpty && s.openNow.isEmpty) Text('Nothing used this folder in this period.', style: AppText.body),
              for (final (tone, text) in _analysis(s))
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 6, right: 8),
                        child: Icon(Icons.circle, size: 8, color: tone.fg),
                      ),
                      Expanded(child: Text(text, style: AppText.body)),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (s.apps.isNotEmpty)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_android ? 'Apps (likely)' : 'Apps', style: AppText.t3),
                const SizedBox(height: 8),
                AppTable(apps: s.byApp),
              ],
            ),
          ),
        if (recent.isNotEmpty)
          AppCard(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text('Recent', style: AppText.t3),
                ),
                for (final u in recent)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      switch (u.action) {
                        'deleted' => Icons.delete_outline_rounded,
                        'wrote' || 'changed' => Icons.edit_outlined,
                        'created' || 'added' => Icons.add_circle_outline_rounded,
                        'renamed' || 'moved' => Icons.drive_file_rename_outline_rounded,
                        _ => Icons.visibility_outlined,
                      },
                      color: u.action == 'deleted' ? AppColors.bad : AppColors.ink2,
                    ),
                    title: Text(
                      '${FolderActivity.appName(u.app)}${u.likely ? ' (likely)' : ''} ${FolderActivity.actionText(u.action)} ${p.basename(u.path)}',
                      style: AppText.body,
                    ),
                    subtitle: Text(
                      '${_clock(u.at)}${u.held != null ? ' · open ${_dur(u.held!)}' : ''}${p.dirname(u.path) != s.folder ? ' · ${p.relative(p.dirname(u.path), from: s.folder)}' : ''}',
                      style: AppText.small,
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

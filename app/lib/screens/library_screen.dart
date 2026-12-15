import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;

import '../data/auto_intake.dart';
import '../data/library.dart';
import '../data/open_file.dart';
import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import '../widgets/buttons.dart';
import '../widgets/cards.dart';
import '../widgets/chips.dart';
import '../widgets/layout.dart';

bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

IconData iconFor(LibCat c) => switch (c) {
      LibCat.aadhaar => Icons.badge_outlined,
      LibCat.pan => Icons.credit_card_rounded,
      LibCat.passport => Icons.flight_takeoff_rounded,
      LibCat.marksheet => Icons.school_outlined,
      LibCat.insurance => Icons.health_and_safety_outlined,
      LibCat.certificate => Icons.workspace_premium_outlined,
      LibCat.qrPayment => Icons.currency_rupee_rounded,
      LibCat.qrOther => Icons.qr_code_2_rounded,
      LibCat.other => Icons.description_outlined,
      LibCat.none => Icons.block_rounded,
    };

String _ago(DateTime? t) {
  if (t == null) return 'not yet';
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

/// Rebuilds when the library changes.
mixin _LibLive<T extends StatefulWidget> on State<T> {
  @override
  void initState() {
    super.initState();
    Library.items.addListener(_changed);
    Library.progress.addListener(_changed);
    Library.paused.addListener(_changed);
    Library.learned.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    Library.items.removeListener(_changed);
    Library.progress.removeListener(_changed);
    Library.paused.removeListener(_changed);
    Library.learned.removeListener(_changed);
    super.dispose();
  }
}

/// "Sorted documents": every paper, QR code and document in the owner's
/// folders, in one folder per kind.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> with _LibLive {
  Future<void> _addFolder() async {
    final dir = await FilePicker.getDirectoryPath(dialogTitle: 'Choose a folder to look in');
    if (dir != null) await Library.addFolder(dir);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final wide = Breakpoints.isWide(context);
    final groups = Library.byCategory();
    final prog = Library.progress.value;
    final total = Library.items.value.where((i) => i.cat != LibCat.none).length;
    final cats = LibCat.values.where((c) => c != LibCat.none).toList();
    return PageScaffold(
      title: 'Sorted documents',
      subtitle: wide ? 'Your papers, QR codes and documents from your folders, sorted by kind and named by whose they are.' : null,
      backTo: '/',
      maxWidth: wide ? 1180 : 640,
      children: [
        if (_android && !StorageAccess.granted)
          InfoBanner(
            tone: Tone.look,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Allow "All files access" so Docuveil can look in your folders.', style: AppText.body),
                const SizedBox(height: 8),
                AppButton.secondary('Allow', onPressed: () async {
                  await StorageAccess.request();
                }),
              ],
            ),
          ),
        AppCard(
          onTap: () => context.go('/papers'),
          child: Row(
            children: [
              const IconTile(Icons.description_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('My saved papers', style: AppText.t3),
                    Text('The papers you added to Docuveil, checked and compared.', style: AppText.small),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: AppColors.ink2),
            ],
          ),
        ),
        AppCard(
          child: prog != null
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      Library.paused.value ? 'Paused' : 'Looking through your folders...',
                      style: AppText.t3,
                    ),
                    const SizedBox(height: 4),
                    Text('${prog.$1} of ${prog.$2} new or changed files', style: AppText.small),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(value: prog.$2 == 0 ? null : prog.$1 / prog.$2),
                    const SizedBox(height: 8),
                    AppButton.text(
                      Library.paused.value ? 'Resume' : 'Pause',
                      onPressed: () => Library.paused.value = !Library.paused.value,
                    ),
                  ],
                )
              : Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('$total document${total == 1 ? '' : 's'} found', style: AppText.t3),
                          Text('Last looked ${_ago(Library.lastScan)}. It looks again every 6 hours while Docuveil is open.',
                              style: AppText.small),
                        ],
                      ),
                    ),
                    AppButton.secondary('Look now', fit: true, onPressed: () => unawaited(Library.scan())),
                  ],
                ),
        ),
        LayoutBuilder(builder: (context, c) {
          final cols = c.maxWidth > 900 ? 5 : (c.maxWidth > 560 ? 3 : 2);
          final w = (c.maxWidth - (cols - 1) * 12) / cols;
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final cat in cats)
                SizedBox(
                  width: w,
                  child: AppCard(
                    onTap: () => context.go('/library/folder', extra: cat.id),
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.folder_rounded,
                                size: 34, color: groups[cat]!.isEmpty ? AppColors.line : AppColors.brand),
                            const Spacer(),
                            Icon(iconFor(cat), color: AppColors.ink2, size: 20),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(cat.label, style: AppText.bodyBold, maxLines: 1, overflow: TextOverflow.ellipsis),
                        Text('${groups[cat]!.length}', style: AppText.small),
                      ],
                    ),
                  ),
                ),
            ],
          );
        }),
        const _LearnedCard(),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Folders it looks in', style: AppText.t3),
              Text('With their subfolders. Code projects and app folders are skipped.', style: AppText.small),
              const SizedBox(height: 8),
              for (final r in Library.roots())
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Icon(Icons.folder_outlined, color: AppColors.ink2, size: 20),
                      const SizedBox(width: 8),
                      Expanded(child: PathText(r.path)),
                      if (Library.extraFolders.contains(r.path))
                        IconButton(
                          tooltip: 'Stop looking here',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () async {
                            await Library.removeFolder(r.path);
                            setState(() {});
                          },
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 6),
              AppButton.text('Add a folder', icon: Icons.create_new_folder_outlined, onPressed: _addFolder),
            ],
          ),
        ),
      ],
    );
  }
}

/// Module 4: what Docuveil learned from the owner's own files.
class _LearnedCard extends StatelessWidget {
  const _LearnedCard();

  @override
  Widget build(BuildContext context) {
    final l = Library.learner;
    final acc = l.recentAccuracy;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const IconTile(Icons.psychology_alt_outlined),
            const SizedBox(width: 12),
            Expanded(child: Text('What Docuveil has learned from your files', style: AppText.t3)),
          ]),
          const SizedBox(height: 8),
          Text(
            l.examples == 0
                ? 'Nothing yet. It learns from the papers you save and from every time you move a document to the right folder.'
                : 'Learned from ${l.examples} of your files: ${[
                    for (final e in l.docs.entries) '${LibCat.byId(e.key)?.label ?? e.key} ${e.value}',
                  ].join(', ')}.',
            style: AppText.body,
          ),
          if (acc != null) ...[
            const SizedBox(height: 4),
            Text(
              'On your last ${l.recent.length} corrections it already had the right answer ${(acc * 100).round()}% of the time.',
              style: AppText.body,
            ),
          ],
          const SizedBox(height: 6),
          Text(
            'This stays on this device, in your encrypted vault. It keeps only words, never numbers, dates or names, and is used when the built-in rules are not sure.',
            style: AppText.small,
          ),
          if (l.examples > 0) ...[
            const SizedBox(height: 8),
            AppButton.text('Forget what it learned', danger: true, onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('Forget what it learned?'),
                  content: const Text('Your documents and your answers stay; only the learned model is cleared.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                    TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Forget')),
                  ],
                ),
              );
              if (ok == true) await Library.forgetLearning();
            }),
          ],
        ],
      ),
    );
  }
}

/// One folder: its documents, named by whose they are. Tap to open.
class LibraryFolderScreen extends StatefulWidget {
  const LibraryFolderScreen({super.key, required this.cat});
  final LibCat cat;

  @override
  State<LibraryFolderScreen> createState() => _LibraryFolderScreenState();
}

class _LibraryFolderScreenState extends State<LibraryFolderScreen> with _LibLive {
  Future<void> _open(LibItem i) async {
    final r = await FileOpener.open(i.path);
    if (!r.ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.message)));
    }
  }

  Future<void> _moveTo(LibItem i) async {
    final cat = await showDialog<LibCat>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Which folder does it belong in?'),
        children: [
          for (final cat in LibCat.values)
            if (cat != i.cat)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(c, cat),
                child: Row(children: [
                  Icon(iconFor(cat), size: 20),
                  const SizedBox(width: 10),
                  Text(cat.label),
                ]),
              ),
        ],
      ),
    );
    if (cat == null) return;
    await Library.move(i, cat);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Moved to ${cat.label}. Docuveil learns from this.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = Breakpoints.isWide(context);
    final list = Library.byCategory()[widget.cat]!;
    return PageScaffold(
      title: widget.cat.label,
      backTo: '/library',
      maxWidth: wide ? 1000 : 640,
      children: [
        if (list.isEmpty)
          AppCard(child: Text('Nothing here yet.', style: AppText.body))
        else
          AppCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                for (final i in list)
                  ListTile(
                    onTap: () => _open(i),
                    leading: IconTile(
                      i.cat.isQr ? iconFor(i.cat) : (i.mine == true ? Icons.person_rounded : iconFor(i.cat)),
                      tone: i.mine == true ? Tone.ok : Tone.brand,
                    ),
                    title: Row(
                      children: [
                        Flexible(
                          child: Text(Library.title(i), style: AppText.bodyBold, overflow: TextOverflow.ellipsis),
                        ),
                        if (i.mine == true) ...[
                          const SizedBox(width: 6),
                          const StatusChip('You', tone: Tone.ok, compact: true),
                        ],
                      ],
                    ),
                    subtitle: Text(
                      [
                        if (i.cat.isQr) i.qrKind ?? 'QR code',
                        i.fileName,
                        p.basename(p.dirname(i.path)),
                        if (i.by == 'learned') 'sorted by what it learned',
                        if (i.by == 'saved') 'one of your saved papers',
                      ].join(' · '),
                      style: AppText.small,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: PopupMenuButton<String>(
                      tooltip: 'More',
                      onSelected: (v) async {
                        switch (v) {
                          case 'open':
                            await _open(i);
                          case 'move':
                            await _moveTo(i);
                          case 'mine':
                            await Library.setMine(i, true);
                          case 'notmine':
                            await Library.setMine(i, false);
                          case 'none':
                            await Library.move(i, LibCat.none);
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(value: 'open', child: Text('Open')),
                        const PopupMenuItem(value: 'move', child: Text('Move to another folder')),
                        if (i.cat.type != null && i.mine != true)
                          const PopupMenuItem(value: 'mine', child: Text('This is mine')),
                        if (i.cat.type != null && i.mine == true)
                          const PopupMenuItem(value: 'notmine', child: Text('This is not mine')),
                        const PopupMenuItem(value: 'none', child: Text('Not a document')),
                      ],
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

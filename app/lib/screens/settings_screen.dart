import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../data/android_background.dart';
import '../data/auto_intake.dart';
import '../data/desktop_background.dart';
import '../data/audit_rows.dart' show docTitle;
import '../data/derived.dart' show friendlyDate;
import '../data/pin_lock.dart';
import '../data/watcher.dart';
import '../data/sync_service.dart';
import '../data/vault.dart';
import '../state/app_state.dart';
import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import '../widgets/buttons.dart';
import '../widgets/cards.dart';
import '../widgets/chips.dart';
import '../widgets/layout.dart';
import '../widgets/shell.dart';

/// 21 Settings.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {

  @override
  Widget build(BuildContext context) {
    final wide = Breakpoints.isWide(context);

    Widget link(IconData icon, String title, String route, {String? sub}) =>
        RowTile(
          leading: IconTile(icon, size: 44),
          title: title,
          subtitle: sub,
          trailing: Icon(
            Icons.chevron_right_rounded,
            color: AppColors.ink2,
          ),
          onTap: () => context.go(route),
        );

    return PageScaffold(
      title: 'Settings',
      subtitle: wide ? 'Simple choices. Change them any time.' : null,
      back: false,
      bigTitle: true,
      maxWidth: 720,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Text size', style: AppText.t3),
              Text(
                'Makes everything in the app bigger or smaller.',
                style: AppText.small,
              ),
              const SizedBox(height: 10),
              const TextSizeChoice(),
            ],
          ),
        ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Appearance', style: AppText.t3),
              Text('Light, dark, or the same as your device.', style: AppText.small),
              const SizedBox(height: 10),
              ValueListenableBuilder<ThemeMode>(
                valueListenable: AppState.themeMode,
                builder: (context, mode, _) => Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (m, label, icon) in const [
                      (ThemeMode.system, 'Device', Icons.brightness_auto_rounded),
                      (ThemeMode.light, 'Light', Icons.light_mode_outlined),
                      (ThemeMode.dark, 'Dark', Icons.dark_mode_outlined),
                    ])
                      OptionPill(
                        label,
                        icon: icon,
                        selected: mode == m,
                        onTap: () => AppState.setThemeMode(m),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        ListGroup(
          children: [
            link(
              Icons.folder_outlined,
              'Automatic checks',
              '/settings/places',
              sub: AutoIntake.enabled ? 'New files are checked and filed' : 'Off',
            ),
            link(
              Icons.devices_rounded,
              'Devices and sync',
              '/devices',
              sub: SyncService.instance.isPaired ? 'Linked' : 'Not linked yet',
            ),
            link(
              Icons.shield_outlined,
              'Safety centre',
              '/safety',
              sub: 'Checks on files you add',
            ),
            link(
              Icons.backup_outlined,
              'Backup and restore',
              '/settings/backup',
              sub: 'An encrypted file and a recovery code',
            ),
            link(
              Icons.folder_copy_outlined,
              'Sorted documents',
              '/library',
              sub: 'Aadhaar, PAN, QR codes and more from your folders',
            ),
            link(
              Icons.gpp_good_outlined,
              'Failsafe',
              '/settings/failsafe',
              sub: 'Locks everything if something reaches for your papers',
            ),
            link(
              Icons.query_stats_rounded,
              'Folder activity',
              '/activity',
              sub: 'Which apps use your folders, when and for how long',
            ),
            link(Icons.event_outlined, 'Renewals and dates', '/renewals'),
            link(Icons.help_outline_rounded, 'Help and privacy', '/help'),
          ],
        ),
        ListGroup(
          children: [
            RowTile(
              title: 'Show sample papers',
              subtitle: 'The fictional papers for trying the app. They hide once you add your own.',
              trailing: Switch(
                value: Vault.showSamples,
                onChanged: (v) async {
                  await Vault.setSamplesChoice(v);
                  setState(() {});
                },
              ),
            ),
          ],
        ),
        AppButton.text(
          'Lock the vault now',
          danger: true,
          onPressed: () {
            PinLock.lock();
            context.go('/unlock');
          },
        ),
      ],
    );
  }
}

/// 22 Watched places: only these folders and accounts are looked at.
class WatchedPlacesScreen extends StatefulWidget {
  const WatchedPlacesScreen({super.key});

  @override
  State<WatchedPlacesScreen> createState() => _WatchedPlacesScreenState();
}

class _WatchedPlacesScreenState extends State<WatchedPlacesScreen> with WidgetsBindingObserver {
  bool _busy = false;

  Future<void> _check() async {
    setState(() => _busy = true);
    await Watcher.checkNow();
    await AutoIntake.scanNow();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _checkExisting() async {
    setState(() => _busy = true);
    final n = await AutoIntake.scanNow(existing: true);
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(n == 0 ? 'No new files to check.' : '$n file${n == 1 ? '' : 's'} checked.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _allowFiles() async {
    await StorageAccess.request();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from system settings: start watching if access was given.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !StorageAccess.needed) return;
    StorageAccess.check().then((ok) async {
      if (ok) await AutoIntake.start();
      if (mounted) setState(() {});
    });
  }

  Widget _autoSection() {
    final folders = AutoIntake.folders();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListGroup(
          children: [
            RowTile(
              leading: const IconTile(Icons.auto_awesome_outlined),
              title: 'Check new files by themselves',
              subtitle: 'Every file saved or downloaded into the folders below gets a safety check. IDs, PAN cards, marksheets, policies and certificates are read and filed, and copies are compared with your original.',
              trailing: Switch(
                value: AutoIntake.enabled,
                onChanged: (v) async {
                  await AutoIntake.setEnabled(v);
                  if (mounted) setState(() {});
                },
              ),
            ),
            if (DesktopBackground.supported) ...[
              RowTile(
                leading: const IconTile(Icons.visibility_off_outlined),
                title: 'Keep checking when the window is closed',
                subtitle: 'Docuveil stays in the system tray (by the clock). Right-click its icon to quit.',
                trailing: ValueListenableBuilder(
                  valueListenable: DesktopBackground.keepRunning,
                  builder: (context, on, _) => Switch(value: on, onChanged: DesktopBackground.setKeepRunning),
                ),
              ),
              RowTile(
                leading: const IconTile(Icons.power_settings_new_rounded),
                title: 'Start when I sign in to Windows',
                subtitle: 'Opens hidden in the tray, so new files are checked from the start.',
                trailing: ValueListenableBuilder(
                  valueListenable: DesktopBackground.startWithWindows,
                  builder: (context, on, _) => Switch(value: on, onChanged: DesktopBackground.setStartWithWindows),
                ),
              ),
            ],
            if (AndroidBackground.supported)
              RowTile(
                leading: const IconTile(Icons.visibility_off_outlined),
                title: 'Keep checking when the app is closed',
                subtitle: 'About every 15 minutes. On Realme, Oppo, Xiaomi and similar phones, also allow Docuveil to start by itself and run in the background (App info > Battery), or the phone stops it.',
                trailing: ValueListenableBuilder(
                  valueListenable: AndroidBackground.keepRunning,
                  builder: (context, on, _) => Switch(value: on, onChanged: AndroidBackground.setKeepRunning),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (AutoIntake.enabled && StorageAccess.needed && !StorageAccess.granted)
          InfoBanner(
            tone: Tone.look,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'To check files in Download and Documents, Android needs you to allow "All files access" for Docuveil.',
                  style: AppText.body,
                ),
                const SizedBox(height: 8),
                AppButton.secondary('Allow in settings', onPressed: _allowFiles),
              ],
            ),
          ),
        if (AutoIntake.enabled && folders.isNotEmpty) ...[
          Text('Folders checked (not their sub-folders)', style: AppText.bodyBold),
          const SizedBox(height: 6),
          ListGroup(
            children: [
              for (final d in folders)
                RowTile(
                  leading: const IconTile(Icons.folder_outlined),
                  title: d.path.split(RegExp(r'[\\/]')).last,
                  path: d.path,
                ),
            ],
          ),
          const SizedBox(height: 8),
          AppButton.text(
            'Also check files already in these folders',
            onPressed: _busy ? null : _checkExisting,
          ),
          // A long check shows how far it is, so the app does not look stuck.
          ValueListenableBuilder<(int, int)?>(
            valueListenable: AutoIntake.progress,
            builder: (context, p, _) => p == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LinearProgressIndicator(value: p.$2 == 0 ? null : p.$1 / p.$2),
                        const SizedBox(height: 4),
                        Text('Checking files: ${p.$1} of ${p.$2}', style: AppText.small),
                      ],
                    ),
                  ),
          ),
        ],
        ValueListenableBuilder(
          valueListenable: AutoIntake.found,
          builder: (context, found, _) => found.isEmpty
              ? const SizedBox.shrink()
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 8),
                    Text('Recently found', style: AppText.bodyBold),
                    const SizedBox(height: 6),
                    ListGroup(
                      children: [
                        for (final f in found.take(20))
                          RowTile(
                            leading: IconTile(
                              f.bad ? Icons.warning_amber_rounded : Icons.check_circle_outline_rounded,
                              tone: f.bad ? Tone.bad : (f.paperId == null ? Tone.gray : Tone.ok),
                            ),
                            title: f.name,
                            subtitle: '${friendlyDate(f.at)}. ${f.outcome}',
                            onTap: f.paperId == null ? null : () => context.go('/papers/${f.paperId}'),
                          ),
                      ],
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final files = Watcher.watched().values.toList();
    final missing = {for (final m in Watcher.missing.value) m.path};
    final last = Watcher.lastCheck.value;
    return PageScaffold(
      title: 'Automatic checks',
      backTo: '/settings',
      bottom: [
        if (Watcher.supported || AutoIntake.supported)
          AppButton.primary(
            _busy ? 'Checking...' : 'Check now',
            onPressed: _busy ? null : _check,
          ),
      ],
      children: [
        if (AutoIntake.supported) _autoSection(),
        Text('Papers you already have', style: AppText.t3),
        Text(
          Watcher.supported
              ? 'Files you added from this computer are checked when Docuveil opens, every 15 minutes, and when their folder changes, also while it waits in the tray. Not after you quit it.'
              : 'On a phone, apps cannot watch other apps\' files. Your papers are checked when you add or re-scan them.',
          style: AppText.sub,
        ),
        if (last != null)
          Text(
            'Last check: ${friendlyDate(last)}. ${Watcher.lastChecked} file${Watcher.lastChecked == 1 ? '' : 's'} checked, ${Watcher.lastChanged} changed.',
            style: AppText.small,
          ),
        if (Watcher.supported && files.isEmpty)
          InfoBanner(
            tone: Tone.gray,
            child: Text('No files yet. Add a paper from a file and it is watched here.', style: AppText.body),
          ),
        if (files.isNotEmpty)
          ListGroup(
            children: [
              for (final v in files)
                RowTile(
                  leading: IconTile(
                    Icons.description_outlined,
                    tone: missing.contains(v.sourcePath) ? Tone.look : Tone.ok,
                  ),
                  title: docTitle(v.doc.type),
                  path: v.sourcePath,
                  trailing: StatusChip(
                    missing.contains(v.sourcePath) ? 'Not found' : 'Watched',
                    tone: missing.contains(v.sourcePath) ? Tone.look : Tone.ok,
                    compact: true,
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// 23 Help and privacy.
class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  static const _faq = {
    'How do you know a paper changed?': 'When you add a paper we read its details (name, number, date) and save them as your original. Every copy is read the same way and compared, detail by detail.',
    'What is the ring on each paper?': 'Each piece of the ring is one detail on the paper. If one detail changes, only that piece turns red, so you can see exactly what changed.',
    'Does it check new files by itself?': 'Yes, while the app is open: new files in Downloads, Documents and Desktop (on a phone: Download and Documents, after you allow file access) get a safety check, and papers are filed and compared. Settings, Automatic checks.',
    'Is a re-scan counted as a change?': 'No. Saving again, scanning again or shrinking a file does not change what is written on it, so it is ignored as harmless.',
    'What if I lose my phone?': 'Your papers stay on your other linked devices. Make a backup (Settings, Backup and restore) so you can restore them on a new phone with your recovery code.',
    'Why only fake documents in tests?': 'Docuveil is a research project. All testing uses made-up documents so no real identity paper is ever used.',
  };

  @override
  Widget build(BuildContext context) {
    return PageScaffold(
      title: 'Help and privacy',
      backTo: '/settings',
      children: [
        InfoBanner(
          tone: Tone.brand,
          icon: Icons.lock_outline_rounded,
          radius: 20,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Your papers stay with you', style: AppText.t2),
              const SizedBox(height: 4),
              Text(
                'Papers are stored only on your own devices, encrypted. The sync server never sees them. It only passes along scrambled codes, so it cannot tell which paper an alert is about.',
                style: AppText.body,
              ),
            ],
          ),
        ),
        Text('Common questions', style: AppText.t2),
        ListGroup(
          children: [
            for (final e in _faq.entries)
              Theme(
                data: Theme.of(context)
                    .copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: const EdgeInsets.symmetric(horizontal: 16),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  expandedAlignment: Alignment.centerLeft,
                  title: Text(e.key, style: AppText.t3),
                  children: [Text(e.value, style: AppText.sub)],
                ),
              ),
          ],
        ),
        Center(
          child: Text(
            'Docuveil version 0.1 · research project',
            style: AppText.small,
          ),
        ),
        AppButton.secondary(
          'Delete everything from this device',
          danger: true,
          onPressed: () => context.go('/erase'),
        ),
      ],
    );
  }
}

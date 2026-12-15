import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/folder_activity.dart';
import '../data/lockdown.dart';
import '../data/pin_lock.dart';
import '../state/app_state.dart';
import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import '../widgets/buttons.dart';
import '../widgets/cards.dart';
import '../widgets/chips.dart';
import '../widgets/layout.dart';

bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

String _when(DateTime t) =>
    '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')} '
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// The failsafe: what makes Docuveil lock itself, and when it did.
class FailsafeScreen extends StatefulWidget {
  const FailsafeScreen({super.key});

  @override
  State<FailsafeScreen> createState() => _FailsafeScreenState();
}

class _FailsafeScreenState extends State<FailsafeScreen> {
  @override
  Widget build(BuildContext context) {
    final guardOn = !_android && FolderActivity.enabled.value;
    Widget row(IconData icon, String title, String sub, {bool on = true}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: on ? AppColors.safe : AppColors.ink2),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: AppText.bodyBold),
                    Text(sub, style: AppText.small),
                  ],
                ),
              ),
              StatusChip(on ? 'On' : 'Off', tone: on ? Tone.ok : Tone.gray, compact: true),
            ],
          ),
        );
    final history = Lockdown.history.value.reversed.toList();
    return PageScaffold(
      title: 'Failsafe',
      backTo: '/settings',
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Docuveil locks itself when something reaches for your papers', style: AppText.t3),
              const SizedBox(height: 6),
              Text(
                'It closes your vault, forgets the key and your papers from memory, pauses sync, automatic checks and scanning, '
                'and tells you. Nothing is deleted: your PIN opens it again and everything resumes.',
                style: AppText.body,
              ),
              const SizedBox(height: 10),
              if (!_android)
                row(
                  Icons.shield_outlined,
                  'Another program opens your vault files',
                  guardOn
                      ? 'Watched by the Folder activity helper. Windows Defender and system backups are allowed.'
                      : 'Needs Folder activity switched on (it uses the same helper).',
                  on: guardOn,
                ),
              row(Icons.bug_report_outlined, 'A debugger attaches to Docuveil', 'Checked every 15 seconds.'),
              row(Icons.pin_outlined, 'The PIN is guessed',
                  '${PinLock.freeTries} wrong PINs in a row lock everything until the right one.',
                  on: PinLock.isSet),
              if (_android)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('Block screen recording and screenshots', style: AppText.bodyBold),
                    subtitle: Text('Other apps cannot capture Docuveil\'s screen. Switch off to take your own screenshots.',
                        style: AppText.small),
                    value: AppState.screenProtection,
                    onChanged: (v) async {
                      await AppState.setScreenProtection(v);
                      await Lockdown.setScreenProtection(v);
                      setState(() {});
                    },
                  ),
                ),
            ],
          ),
        ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Try it', style: AppText.t3),
              const SizedBox(height: 4),
              Text('Locks Docuveil now, exactly as an attack would. Your PIN opens it again.', style: AppText.body),
              const SizedBox(height: 10),
              AppButton.secondary(
                'Lock now',
                icon: Icons.lock_outline_rounded,
                onPressed: PinLock.isSet ? () => Lockdown.trigger('You pressed "Lock now" to try the failsafe.') : null,
              ),
              if (!PinLock.isSet) Text('Set a PIN first.', style: AppText.small),
            ],
          ),
        ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('When it locked', style: AppText.t3),
              const SizedBox(height: 6),
              if (history.isEmpty) Text('Never.', style: AppText.body),
              for (final e in history.take(20))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 90, child: Text(_when(e.at), style: AppText.small)),
                      Expanded(child: Text(e.reason, style: AppText.body)),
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

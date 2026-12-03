import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../data/backup.dart';
import '../data/vault.dart';
import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import '../widgets/buttons.dart';
import '../widgets/cards.dart';
import '../widgets/layout.dart';

/// 24 Backup and restore: an encrypted file opened with a recovery code.
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  String? _code; // shown once, never stored
  bool _wroteItDown = false;
  bool _busy = false;
  String? _message;
  bool _bad = false;
  final _restoreCode = TextEditingController();

  @override
  void dispose() {
    _restoreCode.dispose();
    super.dispose();
  }

  void _say(String m, {bool bad = false}) => setState(() {
    _message = m;
    _bad = bad;
  });

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final bytes = await Backup.create(_code!);
      final where = await FilePicker.saveFile(
        fileName: 'docuveil-backup.dvb',
        bytes: bytes,
        dialogTitle: 'Save your Docuveil backup',
      );
      if (where == null) {
        _say('Not saved.', bad: true);
        return;
      }
      setState(() {
        _code = null;
        _wroteItDown = false;
      });
      _say('Backup saved. Keep the file and your recovery code in different places.');
    } catch (e) {
      _say('Could not save the backup: $e', bad: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final f = await FilePicker.pickFile(dialogTitle: 'Pick your Docuveil backup');
    if (f == null) return;
    setState(() => _busy = true);
    try {
      final r = await Backup.restore(await f.readAsBytes(), _restoreCode.text);
      _restoreCode.clear();
      _say('Restored ${r.papers} paper${r.papers == 1 ? '' : 's'} and ${r.copies} cop${r.copies == 1 ? 'y' : 'ies'}.');
    } on FormatException catch (e) {
      _say(e.message, bad: true);
    } catch (e) {
      _say('Could not restore: $e', bad: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final own = Vault.docs.value.where((d) => !d.isDemo).length;
    return PageScaffold(
      title: 'Backup and restore',
      backTo: '/settings',
      children: [
        if (Vault.unreadable)
          InfoBanner(
            tone: Tone.bad,
            child: Text(
              'Your saved papers could not be opened on this device. Restore a backup below, or erase the vault and start again.',
              style: AppText.body,
            ),
          ),
        AppCard(
          radius: 24,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Make a backup', style: AppText.t2),
              const SizedBox(height: 4),
              Text(
                'One encrypted file with your $own saved paper${own == 1 ? '' : 's'} and settings. It opens only with a recovery code you write down. Docuveil does not keep the code: if you lose it, nobody can open the backup.',
                style: AppText.sub,
              ),
              const SizedBox(height: 12),
              if (_code == null)
                AppButton.primary(
                  'Make a backup',
                  onPressed: _busy || own == 0
                      ? null
                      : () => setState(() => _code = Backup.newRecoveryCode()),
                )
              else ...[
                Text('Your recovery code', style: AppText.bodyBold),
                Container(
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.bg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: SelectableText(
                    _code!,
                    textAlign: TextAlign.center,
                    style: AppText.num(22).copyWith(letterSpacing: 2),
                  ),
                ),
                TextButton(
                  onPressed: () => Clipboard.setData(ClipboardData(text: _code!)),
                  child: const Text('Copy'),
                ),
                CheckboxListTile(
                  value: _wroteItDown,
                  onChanged: (v) => setState(() => _wroteItDown = v ?? false),
                  title: Text('I have written this code down', style: AppText.body),
                  contentPadding: EdgeInsets.zero,
                ),
                AppButton.primary(
                  _busy ? 'Saving...' : 'Save the backup file',
                  onPressed: _busy || !_wroteItDown ? null : _save,
                ),
              ],
            ],
          ),
        ),
        AppCard(
          radius: 24,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Restore from a backup', style: AppText.t2),
              const SizedBox(height: 4),
              Text(
                'Type the recovery code, then pick the backup file. Papers already here are kept.',
                style: AppText.sub,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _restoreCode,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(hintText: 'XXXX-XXXX-XXXX-XXXX-XXXX'),
              ),
              const SizedBox(height: 10),
              if (Vault.unreadable)
                Text(
                  'Erase this vault first (below), then restore into the new one.',
                  style: AppText.small,
                ),
              AppButton.secondary(
                _busy ? 'Working...' : 'Pick the backup file',
                onPressed: _busy || Vault.unreadable ? null : _restore,
              ),
            ],
          ),
        ),
        if (_message != null)
          InfoBanner(
            tone: _bad ? Tone.bad : Tone.ok,
            child: Text(_message!, style: AppText.body),
          ),
        AppButton.text(
          'Erase this vault and start again',
          danger: true,
          onPressed: () => context.go('/erase'),
        ),
      ],
    );
  }
}

/// Erase everything on this device. Needs the owner to type ERASE.
class EraseScreen extends StatefulWidget {
  const EraseScreen({super.key});

  @override
  State<EraseScreen> createState() => _EraseScreenState();
}

class _EraseScreenState extends State<EraseScreen> {
  final _typed = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ok = _typed.text.trim().toUpperCase() == 'ERASE';
    return PageScaffold(
      title: 'Erase this vault',
      backTo: '/unlock',
      children: [
        InfoBanner(
          tone: Tone.bad,
          child: Text(
            'This deletes every paper, copy, setting, your PIN and your device link from this device. It cannot be undone. Only a backup file and its recovery code can bring them back.',
            style: AppText.body,
          ),
        ),
        Text('Type ERASE to confirm', style: AppText.bodyBold),
        TextField(controller: _typed, onChanged: (_) => setState(() {})),
        AppButton.primary(
          _busy ? 'Erasing...' : 'Erase everything',
          onPressed: !ok || _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  await Vault.eraseAll();
                  if (context.mounted) context.go('/welcome');
                },
        ),
      ],
    );
  }
}

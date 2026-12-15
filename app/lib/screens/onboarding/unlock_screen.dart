import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../data/lockdown.dart';
import '../../data/pin_lock.dart';
import '../../data/profile.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_text.dart';
import '../../widgets/buttons.dart';
import '../../widgets/seal_ring.dart';
import 'pin_pad.dart';

/// 03 Unlock: the PIN opens the vault. If no PIN exists on this device yet,
/// the first one entered becomes the PIN.
class UnlockScreen extends StatefulWidget {
  const UnlockScreen({super.key});

  @override
  State<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<UnlockScreen> {
  int _round = 0; // changing the pad's key clears it
  String? _error;
  bool _resuming = false;

  @override
  void initState() {
    super.initState();
    Lockdown.active.addListener(_changed);
  }

  @override
  void dispose() {
    Lockdown.active.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _entered(String pin) async {
    if (!PinLock.isSet) {
      await PinLock.setPin(pin);
      if (mounted) context.go('/');
      return;
    }
    final r = await PinLock.tryPin(pin);
    if (!mounted) return;
    if (r == UnlockResult.ok) {
      if (Lockdown.active.value) {
        setState(() => _resuming = true);
        try {
          await Lockdown.release();
        } catch (_) {
          // Stays locked; the box above says why.
          if (mounted) setState(() => _resuming = false);
          return;
        }
        if (!mounted) return;
      }
      context.go('/');
      return;
    }
    // Failsafe: someone is guessing the PIN.
    if (PinLock.wrongTries >= PinLock.freeTries && !Lockdown.active.value) {
      await Lockdown.trigger('The PIN was entered wrong ${PinLock.wrongTries} times in a row.');
    }
    if (!mounted) return;
    final wait = PinLock.waitSeconds();
    setState(() {
      _round++;
      _error = wait > 0
          ? 'Too many wrong tries. Wait $wait seconds and try again.'
          : 'That PIN is not right. Try again.';
    });
  }

  /// The PIN is not kept anywhere, so it cannot be recovered: the way back
  /// is to erase this vault and restore a backup.
  void _forgot() => context.go('/erase');

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 32, 20, 20),
              children: [
                Center(
                  child: SealRing(size: 84, baseColor: AppColors.brand),
                ),
                const SizedBox(height: 10),
                Text(
                  Profile.name.trim().isEmpty ? 'Welcome back' : 'Welcome back, ${Profile.name.trim()}',
                  textAlign: TextAlign.center,
                  style: AppText.t0,
                ),
                const SizedBox(height: 4),
                Text(
                  'Enter your PIN to open your vault.',
                  textAlign: TextAlign.center,
                  style: AppText.sub,
                ),
                const SizedBox(height: 22),
                if (Lockdown.active.value) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.badTint,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.bad),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Icon(Icons.gpp_maybe_rounded, color: AppColors.bad),
                          const SizedBox(width: 8),
                          Expanded(child: Text('Docuveil locked itself', style: AppText.bodyBold)),
                        ]),
                        const SizedBox(height: 6),
                        Text(Lockdown.reason, style: AppText.body),
                        const SizedBox(height: 6),
                        Text(
                          'Your vault is closed and sync, automatic checks and scanning are paused. Nothing was deleted. Enter your PIN to open it and resume.',
                          style: AppText.small,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                if (_resuming) ...[
                  Text('Opening your vault...', textAlign: TextAlign.center, style: AppText.small),
                  const SizedBox(height: 8),
                ],
                if (_error != null) ...[
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: AppText.smallBold.copyWith(color: AppColors.bad),
                  ),
                  const SizedBox(height: 8),
                ],
                PinPad(key: ValueKey(_round), onComplete: _entered),
                const SizedBox(height: 8),
                AppButton.text('I forgot my PIN', onPressed: _forgot),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

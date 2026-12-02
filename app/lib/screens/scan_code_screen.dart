import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../data/sync_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import '../widgets/buttons.dart';
import '../widgets/cards.dart';
import '../widgets/layout.dart';

/// 17b Scan the pairing code shown on another device. Phone only.
class ScanCodeScreen extends StatefulWidget {
  const ScanCodeScreen({super.key});

  @override
  State<ScanCodeScreen> createState() => _ScanCodeScreenState();
}

class _ScanCodeScreenState extends State<ScanCodeScreen> {
  final _camera = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _linking = false;
  String? _message;
  int _seen = 0; // codes the camera has read, of any kind

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  Future<void> _found(BarcodeCapture capture) async {
    if (_linking) return;
    final code = capture.barcodes.firstOrNull?.rawValue;
    if (code == null) return;
    setState(() => _seen++);
    if (!code.startsWith('dv1:')) {
      setState(() => _message = 'That is not a Docuveil pairing code.');
      return;
    }
    setState(() {
      _linking = true;
      _message = 'Found the code. Linking...';
    });
    try {
      await SyncService.instance.join(code);
      await _camera.stop();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Linked. Check code ${SyncService.instance.secret!.checkCode} should match your other device.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      context.go('/devices');
    } catch (e) {
      // Any failure is shown: a silent one looks like "nothing happens".
      if (mounted) {
        setState(() {
          _linking = false;
          _message = 'Could not link: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PageScaffold(
      title: 'Scan the code',
      backTo: '/devices/pair',
      bottom: [
        AppButton.secondary('Cancel', onPressed: () => context.go('/devices/pair')),
      ],
      children: [
        Text(
          'Point the camera at the code on your other device.',
          style: AppText.sub,
        ),
        ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: SizedBox(
            height: 320,
            child: MobileScanner(
              controller: _camera,
              onDetect: _found,
              errorBuilder: (context, error) => Container(
                color: AppColors.bg,
                padding: const EdgeInsets.all(16),
                alignment: Alignment.center,
                child: Text(
                  'The camera could not start. Allow camera access for Docuveil, or paste the code instead.',
                  textAlign: TextAlign.center,
                  style: AppText.body,
                ),
              ),
            ),
          ),
        ),
        Text(
          _linking
              ? 'Linking...'
              : _seen == 0
              ? 'Looking for a code. Hold the phone 15 to 30 cm from the screen, and avoid glare.'
              : 'Codes read: $_seen',
          style: AppText.small,
        ),
        AppButton.secondary(
          'Turn the light on or off',
          onPressed: () => _camera.toggleTorch(),
        ),
        if (_message != null)
          InfoBanner(
            tone: Tone.look,
            child: Text(_message!, style: AppText.body),
          ),
      ],
    );
  }
}

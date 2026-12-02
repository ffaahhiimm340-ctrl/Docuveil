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

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  Future<void> _found(BarcodeCapture capture) async {
    if (_linking) return;
    final code = capture.barcodes.firstOrNull?.rawValue;
    if (code == null) return;
    if (!code.startsWith('dv1:')) {
      setState(() => _message = 'That is not a Docuveil pairing code.');
      return;
    }
    _linking = true;
    try {
      await SyncService.instance.join(code);
      await _camera.stop();
      if (mounted) context.go('/devices');
    } on FormatException catch (e) {
      _linking = false;
      if (mounted) setState(() => _message = e.message);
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
        if (_message != null)
          InfoBanner(
            tone: Tone.look,
            child: Text(_message!, style: AppText.body),
          ),
      ],
    );
  }
}

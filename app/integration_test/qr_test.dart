import 'dart:io';
import 'dart:ui' as ui;

import 'package:docuveil_engine/docuveil_engine.dart' show PairingSecret;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// Does the phone's barcode decoder read the pairing QR code we draw?
/// Uses an image file, not the camera, to tell decoding problems apart from
/// camera problems.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the pairing QR code decodes from an image', (_) async {
    final code = PairingSecret.generate().encode();
    final painter = QrPainter(
      data: code,
      version: QrVersions.auto,
      eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
      dataModuleStyle: const QrDataModuleStyle(
        dataModuleShape: QrDataModuleShape.square,
        color: Colors.black,
      ),
    );
    // A white border, like a real screen around the code.
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const size = 600.0, pad = 80.0;
    canvas.drawRect(const Rect.fromLTWH(0, 0, size + 2 * pad, size + 2 * pad), Paint()..color = Colors.white);
    canvas.translate(pad, pad);
    painter.paint(canvas, const Size(size, size));
    final image = await recorder.endRecording().toImage((size + 2 * pad).toInt(), (size + 2 * pad).toInt());
    final png = await image.toByteData(format: ui.ImageByteFormat.png);

    final dir = await getTemporaryDirectory();
    final file = File(p.join(dir.path, 'pair_qr_test.png'));
    await file.writeAsBytes(png!.buffer.asUint8List());

    final controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
    try {
      final result = await controller.analyzeImage(file.path);
      debugPrint('Decoded: ${result?.barcodes.map((b) => b.rawValue).toList()}');
      expect(result?.barcodes.first.rawValue, code);
    } finally {
      await controller.dispose();
      await file.delete();
    }
  });
}

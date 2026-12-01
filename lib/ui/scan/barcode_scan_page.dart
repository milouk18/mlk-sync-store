import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../domain/barcode.dart';
import '../common.dart';

/// The phone's camera can read product barcodes (a computer uses a USB
/// scanner, which types the code into the field).
bool get cameraScanAvailable => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

/// Opens the camera and returns the product barcode read, cleaned
/// ([normalizeBarcode]); null when the owner went back.
Future<String?> scanProductBarcode(BuildContext context) =>
    Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => const BarcodeScanPage()));

/// Button shown next to a barcode field on phones.
class ScanBarcodeButton extends StatelessWidget {
  const ScanBarcodeButton({super.key, required this.onCode});
  final ValueChanged<String> onCode;

  @override
  Widget build(BuildContext context) {
    if (!cameraScanAvailable) return const SizedBox.shrink();
    return IconButton(
      key: const Key('cameraScan'),
      tooltip: context.t['scanWithCamera'],
      icon: const Icon(Icons.photo_camera_outlined),
      onPressed: () async {
        final code = await scanProductBarcode(context);
        if (code != null && code.isNotEmpty) onCode(code);
      },
    );
  }
}

class BarcodeScanPage extends StatefulWidget {
  const BarcodeScanPage({super.key});

  @override
  State<BarcodeScanPage> createState() => _BarcodeScanPageState();
}

class _BarcodeScanPageState extends State<BarcodeScanPage> {
  bool done = false;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Scaffold(
      appBar: AppBar(title: Text(t['scanWithCamera'])),
      body: Stack(children: [
        MobileScanner(
          onDetect: (capture) {
            if (done) return;
            for (final b in capture.barcodes) {
              final v = normalizeBarcode(b.rawValue ?? '');
              // The pairing QR of the computer is not a product code.
              if (v.isEmpty || v.startsWith('mlksync:')) continue;
              done = true;
              Navigator.pop(context, v);
              return;
            }
          },
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 24,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(t['scanBarcodeHint'], textAlign: TextAlign.center),
            ),
          ),
        ),
      ]),
    );
  }
}

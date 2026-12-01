import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../domain/barcode.dart';
import '../common.dart';

/// The phone's camera can read product barcodes (a computer uses a USB
/// scanner, which types the code into the field).
bool get cameraScanAvailable => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

/// Symbologies read: EAN-13, EAN-8, UPC-A, UPC-E, Code 128, Code 39, QR.
const scanFormats = [
  BarcodeFormat.ean13,
  BarcodeFormat.ean8,
  BarcodeFormat.upcA,
  BarcodeFormat.upcE,
  BarcodeFormat.code128,
  BarcodeFormat.code39,
  BarcodeFormat.qrCode,
];

/// The same code read again within this time is ignored (the camera sees
/// it many times a second).
const repeatGuard = Duration(milliseconds: 2500);

/// What the screen does after a code was read in continuous mode.
class ScanOutcome {
  const ScanOutcome(this.message, {this.close = false});
  final String message;

  /// Stop scanning and return this code to the caller (e.g. unknown code:
  /// the caller offers to add a product).
  final bool close;
}

/// Opens the camera and returns the product barcode read, cleaned
/// ([normalizeBarcode], leading zeros kept); null when the owner went back.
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

/// Camera scanner: torch, front/back camera, reading from a photo, error
/// and permission messages. With [onCode] it keeps scanning (sale screen):
/// each new code is handed over, the same code is not taken twice by
/// accident ([repeatGuard]).
class BarcodeScanPage extends StatefulWidget {
  const BarcodeScanPage({super.key, this.onCode});
  final Future<ScanOutcome> Function(String code)? onCode;

  @override
  State<BarcodeScanPage> createState() => _BarcodeScanPageState();
}

class _BarcodeScanPageState extends State<BarcodeScanPage> {
  final controller = MobileScannerController(
    formats: scanFormats,
    detectionSpeed: DetectionSpeed.normal,
    detectionTimeoutMs: 300,
    // Higher than the default 640×480: thin 1D bars (EAN, Code 128) are
    // read from further away and in poor light.
    cameraResolution: const Size(1920, 1080),
  );
  bool done = false;
  bool busy = false;
  String? lastCode;
  DateTime lastAt = DateTime.fromMillisecondsSinceEpoch(0);
  String? message;
  int count = 0;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _take(String raw) async {
    final code = normalizeBarcode(raw);
    // The computer's pairing QR is not a product code.
    if (code.isEmpty || code.startsWith('mlksync:') || done || busy) return;
    final now = DateTime.now();
    if (code == lastCode && now.difference(lastAt) < repeatGuard) return;
    lastCode = code;
    lastAt = now;
    HapticFeedback.mediumImpact();
    final handler = widget.onCode;
    if (handler == null) {
      done = true;
      Navigator.pop(context, code);
      return;
    }
    busy = true;
    final r = await handler(code);
    busy = false;
    if (!mounted) return;
    if (r.close) {
      done = true;
      Navigator.pop(context, code);
      return;
    }
    setState(() {
      message = r.message;
      count++;
    });
  }

  void _onDetect(BarcodeCapture capture) {
    for (final b in capture.barcodes) {
      final v = b.rawValue;
      if (v != null && v.trim().isNotEmpty) {
        _take(v);
        return;
      }
    }
  }

  Future<void> _fromPhoto() async {
    final t = context.t;
    try {
      final img = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (img == null) return;
      final capture = await controller.analyzeImage(img.path, formats: scanFormats);
      final found = capture?.barcodes.where((b) => (b.rawValue ?? '').trim().isNotEmpty).toList() ?? [];
      if (found.isEmpty) {
        if (mounted) setState(() => message = t['noBarcodeInPhoto']);
        return;
      }
      lastCode = null; // a photo is always a deliberate read
      await _take(found.first.rawValue!);
    } catch (e) {
      if (mounted) setState(() => message = '${t['noBarcodeInPhoto']} ($e)');
    }
  }

  Widget _errorOverlay(MobileScannerException e) {
    final t = context.t;
    final denied = e.errorCode == MobileScannerErrorCode.permissionDenied;
    return Container(
      color: Colors.black87,
      padding: const EdgeInsets.all(24),
      alignment: Alignment.center,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(denied ? Icons.no_photography_outlined : Icons.error_outline,
            color: Colors.white, size: 48),
        const SizedBox(height: 12),
        Text(denied ? t['cameraDenied'] : '${t['cameraError']} (${e.errorCode.name})',
            textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
        const SizedBox(height: 16),
        Wrap(spacing: 8, alignment: WrapAlignment.center, children: [
          FilledButton.icon(
            onPressed: () => controller.start(),
            icon: const Icon(Icons.refresh),
            label: Text(t['retry']),
          ),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
            onPressed: _fromPhoto,
            icon: const Icon(Icons.image_outlined),
            label: Text(t['scanFromPhoto']),
          ),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final continuous = widget.onCode != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(t['scanWithCamera']),
        actions: [
          ValueListenableBuilder<MobileScannerState>(
            valueListenable: controller,
            builder: (context, s, _) => IconButton(
              key: const Key('torch'),
              tooltip: t['flash'],
              onPressed: s.torchState == TorchState.unavailable ? null : () => controller.toggleTorch(),
              icon: Icon(s.torchState == TorchState.on ? Icons.flash_on : Icons.flash_off),
            ),
          ),
          IconButton(
            tooltip: t['switchCamera'],
            onPressed: () => controller.switchCamera(),
            icon: const Icon(Icons.cameraswitch_outlined),
          ),
          IconButton(
            key: const Key('scanPhoto'),
            tooltip: t['scanFromPhoto'],
            onPressed: _fromPhoto,
            icon: const Icon(Icons.image_outlined),
          ),
        ],
      ),
      body: Stack(fit: StackFit.expand, children: [
        MobileScanner(controller: controller, onDetect: _onDetect),
        // Aim here: a wide window suits 1D barcodes.
        IgnorePointer(
          child: Center(
            child: FractionallySizedBox(
              widthFactor: 0.8,
              heightFactor: 0.28,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.white, width: 2),
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ),
        ValueListenableBuilder<MobileScannerState>(
          valueListenable: controller,
          builder: (context, s, _) =>
              s.error == null ? const SizedBox.shrink() : _errorOverlay(s.error!),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 24,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(message ?? t['scanBarcodeHint'], textAlign: TextAlign.center),
                if (continuous) ...[
                  const SizedBox(height: 8),
                  FilledButton(
                    key: const Key('scanDone'),
                    onPressed: () => Navigator.pop(context),
                    child: Text('${t['done']} ($count)'),
                  ),
                ],
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

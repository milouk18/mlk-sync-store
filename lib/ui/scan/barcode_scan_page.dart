import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../domain/barcode.dart';
import '../common.dart';

/// Camera scanning exists on the phone only (the computer uses a USB
/// barcode reader typing into the search field). Tests can turn it on.
bool get cameraScanAvailable => debugCameraScan ?? (!kIsWeb && Platform.isAndroid);

@visibleForTesting
bool? debugCameraScan;

/// Asks for a code typed by hand (when the label can't be read).
Future<String?> askCode(BuildContext context, {String? initial}) async {
  final t = context.t;
  final c = TextEditingController(text: initial);
  final r = await showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(t['typeCode']),
      content: TextField(
        key: const Key('manualCode'),
        controller: c,
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: t['barcode']),
        onSubmitted: (v) => Navigator.pop(d, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: Text(t['cancel'])),
        FilledButton(onPressed: () => Navigator.pop(d, c.text), child: Text(t['done'])),
      ],
    ),
  );
  final code = cleanScannedCode(r ?? '');
  return code.isEmpty ? null : code;
}

/// Opens the camera to read one code; returns it as text (leading zeros
/// kept), or null. «إدخال الرقم يدويًا» is always offered.
Future<String?> scanOneCode(BuildContext context) => Navigator.of(context).push<String>(
    MaterialPageRoute(builder: (_) => const BarcodeScanPage()));

/// Camera page for product barcodes.
///
/// Without [onCode] it returns the first code read. With [onCode] it stays
/// open and hands over every new reading (counting, selling many items);
/// the text returned by [onCode] is shown briefly. A label kept in front
/// of the camera is read once: it counts again only after it left the view.
class BarcodeScanPage extends StatefulWidget {
  const BarcodeScanPage({super.key, this.onCode, this.title});
  final Future<String?> Function(String code)? onCode;
  final String? title;

  @override
  State<BarcodeScanPage> createState() => _BarcodeScanPageState();
}

class _BarcodeScanPageState extends State<BarcodeScanPage> {
  final controller = MobileScannerController();
  final dedupe = ScanDeduper();
  bool busy = false, done = false;
  String? feedback;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _handle(String raw) async {
    final code = cleanScannedCode(raw);
    if (code.isEmpty || done || busy) return;
    if (!dedupe.accept(code, DateTime.now())) return;
    final onCode = widget.onCode;
    if (onCode == null) {
      done = true;
      Navigator.pop(context, code);
      return;
    }
    busy = true;
    try {
      final msg = await onCode(code);
      if (mounted) setState(() => feedback = msg ?? code);
    } finally {
      busy = false;
    }
  }

  Future<void> _manual() async {
    final code = await askCode(context);
    if (code == null || !mounted) return;
    dedupe.reset();
    await _handle(code);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title ?? t['scanCamera']),
        actions: [
          IconButton(
            tooltip: t['torch'],
            icon: const Icon(Icons.flashlight_on_outlined),
            onPressed: () => controller.toggleTorch(),
          ),
          if (widget.onCode != null)
            TextButton(onPressed: () => Navigator.pop(context), child: Text(t['done'])),
        ],
      ),
      body: Stack(fit: StackFit.expand, children: [
        MobileScanner(
          controller: controller,
          onDetect: (capture) {
            for (final b in capture.barcodes) {
              final v = b.rawValue;
              // The pairing QR of the computer is not a product.
              if (v != null && v.isNotEmpty && !v.startsWith('mlksync:')) {
                unawaited(_handle(v));
                return;
              }
            }
          },
        ),
        // Permission refused or camera busy: say what to do, offer typing.
        ValueListenableBuilder<MobileScannerState>(
          valueListenable: controller,
          builder: (context, state, _) {
            final err = state.error;
            if (err == null) return const SizedBox.shrink();
            return Container(
              color: Colors.black87,
              padding: const EdgeInsets.all(24),
              alignment: Alignment.center,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.no_photography_outlined, color: Colors.white, size: 48),
                const SizedBox(height: 12),
                Text(
                  err.errorCode == MobileScannerErrorCode.permissionDenied
                      ? t['cameraDenied']
                      : t['cameraError'],
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
              ]),
            );
          },
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 24,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(feedback ?? t['scanProductHint'],
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('typeCode'),
                  onPressed: _manual,
                  icon: const Icon(Icons.keyboard),
                  label: Text(t['typeCode']),
                ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

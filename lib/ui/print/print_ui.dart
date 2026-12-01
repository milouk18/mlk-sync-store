import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../services/print_service.dart';
import '../common.dart';

/// Print service with the app's Arabic font.
Future<PrintService> printService() async {
  try {
    final r = await rootBundle.load('assets/fonts/IBMPlexSansArabic-Regular.ttf');
    final b = await rootBundle.load('assets/fonts/IBMPlexSansArabic-Bold.ttf');
    return PrintService(regular: pw.Font.ttf(r), bold: pw.Font.ttf(b));
  } catch (_) {
    return PrintService();
  }
}

/// Sends a PDF to a printer (the system dialog lets the owner pick the
/// Xprinter or any printer, or save as PDF).
Future<void> printPdf(BuildContext context, Uint8List bytes, String name) async {
  try {
    await Printing.layoutPdf(onLayout: (_) async => bytes, name: name);
  } catch (e) {
    if (context.mounted) context.toast('${context.t['printFailed']}: $e');
  }
}

/// Shares (or saves) a PDF: WhatsApp, e-mail, files…
Future<void> sharePdf(BuildContext context, Uint8List bytes, String fileName) async {
  try {
    await Printing.sharePdf(bytes: bytes, filename: fileName);
  } catch (e) {
    if (context.mounted) context.toast('${context.t['shareFailed']}: $e');
  }
}

/// Barcode labels of one or more products: size, copies, preview, print,
/// share or save.
class LabelPage extends StatefulWidget {
  const LabelPage({super.key, required this.items});
  final List<LabelItem> items;

  @override
  State<LabelPage> createState() => _LabelPageState();
}

class _LabelPageState extends State<LabelPage> {
  LabelSize size = LabelSize.mm40x30;
  int copies = 1;
  PrintService? service;

  @override
  void initState() {
    super.initState();
    printService().then((s) {
      if (mounted) setState(() => service = s);
    });
  }

  Future<Uint8List> _bytes() =>
      (service ?? PrintService()).labelsPdf(widget.items, size, copies: copies, lang: context.lang);

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Scaffold(
      appBar: AppBar(title: Text(t['printLabels'])),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            DropdownButton<LabelSize>(
              key: const Key('labelSize'),
              value: size,
              items: [
                for (final s in LabelSize.values) DropdownMenuItem(value: s, child: Text(s.label)),
              ],
              onChanged: (v) => setState(() => size = v ?? size),
            ),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Text('${t['copies']}: '),
              IconButton(
                  onPressed: copies > 1 ? () => setState(() => copies--) : null,
                  icon: const Icon(Icons.remove)),
              Text('$copies', style: const TextStyle(fontWeight: FontWeight.w700)),
              IconButton(
                  onPressed: copies < 500 ? () => setState(() => copies++) : null,
                  icon: const Icon(Icons.add)),
            ]),
            FilledButton.icon(
              key: const Key('printLabelsNow'),
              onPressed: () async => printPdf(context, await _bytes(), 'labels'),
              icon: const Icon(Icons.print),
              label: Text(t['print']),
            ),
            OutlinedButton.icon(
              onPressed: () async => sharePdf(context, await _bytes(), 'labels.pdf'),
              icon: const Icon(Icons.share),
              label: Text(t['shareOrSave']),
            ),
          ]),
        ),
        Text(t['labelPrinterHint'], style: const TextStyle(fontSize: 12)),
        Expanded(
          child: service == null
              ? const Center(child: CircularProgressIndicator())
              : PdfPreview(
                  key: ValueKey('$size-$copies'),
                  build: (_) => _bytes(),
                  useActions: false,
                  canChangePageFormat: false,
                  canChangeOrientation: false,
                ),
        ),
      ]),
    );
  }
}

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../services/invoice_service.dart';
import '../../services/print_service.dart';
import '../prefs.dart';
import '../services_scope.dart';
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

/// Page format of the receipt paper chosen in the settings.
PdfPageFormat paperFormat(InvoicePaper p) => switch (p) {
      InvoicePaper.roll58 => PdfPageFormat.roll57,
      InvoicePaper.roll80 => PdfPageFormat.roll80,
      InvoicePaper.a5 => PdfPageFormat.a5,
      InvoicePaper.a4 => PdfPageFormat.a4,
    };

/// The PDF of a sale invoice on the chosen paper (null: unknown invoice).
Future<Uint8List?> saleInvoicePdf(BuildContext context, String saleId,
    {int? paidCentimes, int changeCentimes = 0}) async {
  final services = ServicesScope.of(context);
  final lang = context.lang;
  final t = context.t;
  final paper = services.ui.paper.value;
  final inv = InvoiceService(services.db);
  final s = await inv.byId(saleId);
  if (s == null) return null;
  final lines = await inv.lines(saleId, lang);
  final debt = await inv.debtOf(saleId);
  final db = services.db;
  final shop = await db.readSetting('shop.name') ?? await db.readSetting('link.shop') ?? '';
  final phone = await db.readSetting('shop.phone') ?? '';
  final address = await db.readSetting('shop.address') ?? '';
  final footer = await db.readSetting('shop.footer') ?? '';
  final ps = await printService();
  return ps.invoicePdf(
    shopName: shop,
    shopPhone: phone,
    shopAddress: address,
    footer: footer,
    number: s.displayNumber,
    at: s.at,
    source: s.fromThisDevice ? t['thisDevice'] : (s.deviceName ?? t['phoneDevice']),
    lines: [for (final l in lines) (name: l.productName, qty: l.qty, unitPriceCentimes: l.unitPriceCentimes)],
    totalCentimes: s.totalCentimes,
    returnedCentimes: s.returnedCentimes,
    cancelled: s.cancelled,
    format: paperFormat(paper),
    paidCentimes: paidCentimes,
    changeCentimes: changeCentimes,
    debtCentimes: debt,
    lang: lang,
  );
}

/// Prints a sale invoice (reprint included) on the chosen paper.
Future<void> printSaleInvoice(BuildContext context, String saleId,
    {int? paidCentimes, int changeCentimes = 0}) async {
  final bytes = await saleInvoicePdf(context, saleId, paidCentimes: paidCentimes, changeCentimes: changeCentimes);
  if (bytes == null || !context.mounted) return;
  final s = await InvoiceService(ServicesScope.of(context).db).byId(saleId);
  if (!context.mounted) return;
  await printPdf(context, bytes, 'invoice-${s?.displayNumber ?? saleId}');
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

import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../domain/barcode.dart';
import '../domain/money.dart';

/// Label sizes. 40×30 mm is the usual roll of the Xprinter XP-370B; the
/// A4 sheet prints 3 × 8 labels on any office printer.
enum LabelSize {
  mm40x30(40, 30),
  mm50x30(50, 30),
  mm58x40(58, 40),
  mm60x40(60, 40),
  a4Sheet(210, 297);

  const LabelSize(this.widthMm, this.heightMm);
  final double widthMm;
  final double heightMm;

  PdfPageFormat get format => PdfPageFormat(
      widthMm * PdfPageFormat.mm, heightMm * PdfPageFormat.mm,
      marginAll: (this == a4Sheet ? 8 : 1.5) * PdfPageFormat.mm);

  String get label => this == a4Sheet ? 'A4 (3×8)' : '${widthMm.toInt()}×${heightMm.toInt()} mm';
}

class LabelItem {
  const LabelItem({required this.code, required this.name, this.priceCentimes});
  final String code;
  final String name;
  final int? priceCentimes;
}

/// The symbology a code is printed with: EAN/UPC when the code is a valid
/// one (leading zeros kept), Code 128 for everything else (internal MLK
/// codes, letters).
pw.Barcode symbologyFor(String code) {
  final c = normalizeBarcode(code);
  if (checkBarcode(c) == BarcodeCheck.valid) {
    switch (c.length) {
      case 13:
        return pw.Barcode.ean13();
      case 12:
        return pw.Barcode.upcA();
      case 8:
        return pw.Barcode.ean8();
    }
  }
  return pw.Barcode.code128();
}

class PrintService {
  PrintService({this.regular, this.bold});

  /// Arabic font (null in tests: default font).
  final pw.Font? regular;
  final pw.Font? bold;

  pw.ThemeData get _theme => regular == null
      ? pw.ThemeData.base()
      : pw.ThemeData.withFont(base: regular, bold: bold ?? regular, fontFallback: [regular!]);

  static bool _arabic(String s) => RegExp(r'[؀-ۿ]').hasMatch(s);

  pw.Widget _label(LabelItem it, {required double heightMm, String lang = 'ar'}) {
    final small = heightMm <= 30;
    return pw.Column(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(it.name,
            maxLines: 1,
            textDirection: _arabic(it.name) ? pw.TextDirection.rtl : pw.TextDirection.ltr,
            style: pw.TextStyle(fontSize: small ? 7 : 9, fontWeight: pw.FontWeight.bold)),
        pw.Expanded(
          child: pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 1),
            child: pw.BarcodeWidget(
              barcode: symbologyFor(it.code),
              data: normalizeBarcode(it.code),
              drawText: true,
              textStyle: pw.TextStyle(fontSize: small ? 6 : 8),
            ),
          ),
        ),
        if (it.priceCentimes != null)
          pw.Text(formatDzd(it.priceCentimes!, lang),
              textDirection: lang == 'ar' ? pw.TextDirection.rtl : pw.TextDirection.ltr,
              style: pw.TextStyle(fontSize: small ? 8 : 11, fontWeight: pw.FontWeight.bold)),
      ],
    );
  }

  /// Labels: [copies] of each item, one per page on label rolls, 3 × 8 on A4.
  Future<Uint8List> labelsPdf(List<LabelItem> items, LabelSize size,
      {int copies = 1, String lang = 'ar'}) async {
    final doc = pw.Document(theme: _theme, title: 'MLK labels');
    final all = [
      for (final it in items)
        for (var i = 0; i < copies; i++) it,
    ];
    if (size == LabelSize.a4Sheet) {
      const perPage = 24;
      for (var start = 0; start < all.length; start += perPage) {
        final page = all.sublist(start, start + perPage > all.length ? all.length : start + perPage);
        doc.addPage(pw.Page(
          pageFormat: size.format,
          build: (_) => pw.GridView(
            crossAxisCount: 3,
            childAspectRatio: 0.55,
            children: [
              for (final it in page)
                pw.Container(
                  padding: const pw.EdgeInsets.all(4),
                  decoration: pw.BoxDecoration(
                      border: pw.Border.all(color: PdfColors.grey400, width: 0.3)),
                  child: _label(it, heightMm: 37, lang: lang),
                ),
            ],
          ),
        ));
      }
    } else {
      for (final it in all) {
        doc.addPage(pw.Page(
          pageFormat: size.format,
          build: (_) => _label(it, heightMm: size.heightMm, lang: lang),
        ));
      }
    }
    return doc.save();
  }

  /// A sale invoice (80 mm receipt roll by default, or A4).
  Future<Uint8List> invoicePdf({
    required String shopName,
    required String number,
    required DateTime at,
    required String source,
    required List<({String name, int qty, int unitPriceCentimes})> lines,
    required int totalCentimes,
    int returnedCentimes = 0,
    bool cancelled = false,
    bool a4 = false,
    String lang = 'ar',
  }) async {
    final rtl = lang == 'ar';
    String t(String ar, String fr) => rtl ? ar : fr;
    String two(int n) => n.toString().padLeft(2, '0');
    final when = '${two(at.day)}/${two(at.month)}/${at.year} ${two(at.hour)}:${two(at.minute)}';
    final doc = pw.Document(theme: _theme, title: 'MLK $number');
    doc.addPage(pw.Page(
      pageFormat: a4 ? PdfPageFormat.a4 : PdfPageFormat.roll80,
      textDirection: rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        if (shopName.isNotEmpty)
          pw.Text(shopName,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
        pw.Text('${t('فاتورة', 'Facture')} $number', textAlign: pw.TextAlign.center),
        pw.Text(when, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9)),
        pw.Text('${t('المصدر', 'Origine')}: $source',
            textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9)),
        if (cancelled)
          pw.Text(t('ملغاة', 'ANNULÉE'),
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.red)),
        pw.Divider(),
        for (final l in lines)
          pw.Row(children: [
            pw.Expanded(
                child: pw.Text('${l.name}  ${l.qty} × ${formatDzd(l.unitPriceCentimes, lang)}',
                    style: const pw.TextStyle(fontSize: 9))),
            pw.Text(formatDzd(l.qty * l.unitPriceCentimes, lang), style: const pw.TextStyle(fontSize: 9)),
          ]),
        pw.Divider(),
        pw.Row(children: [
          pw.Expanded(child: pw.Text(t('المجموع', 'Total'), style: pw.TextStyle(fontWeight: pw.FontWeight.bold))),
          pw.Text(formatDzd(totalCentimes, lang), style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        ]),
        if (returnedCentimes > 0)
          pw.Row(children: [
            pw.Expanded(child: pw.Text(t('مرتجع', 'Retour'))),
            pw.Text('− ${formatDzd(returnedCentimes, lang)}'),
          ]),
      ]),
    ));
    return doc.save();
  }
}

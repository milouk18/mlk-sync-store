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

  /// A sale invoice: 80 mm receipt roll by default, or [format] (58 mm
  /// roll, A5, A4…).
  Future<Uint8List> invoicePdf({
    required String shopName,
    String shopPhone = '',
    String shopAddress = '',
    String footer = '',
    required String number,
    required DateTime at,
    required String source,
    required List<({String name, int qty, int unitPriceCentimes})> lines,
    required int totalCentimes,
    int returnedCentimes = 0,
    bool cancelled = false,
    bool a4 = false,
    PdfPageFormat? format,
    int? paidCentimes,
    int changeCentimes = 0,
    int debtCentimes = 0,
    String lang = 'ar',
  }) async {
    final rtl = lang == 'ar';
    String t(String ar, String fr, [String? en]) => rtl ? ar : (lang == 'en' && en != null ? en : fr);
    String two(int n) => n.toString().padLeft(2, '0');
    final when = '${two(at.day)}/${two(at.month)}/${at.year} ${two(at.hour)}:${two(at.minute)}';
    final page = format ?? (a4 ? PdfPageFormat.a4 : PdfPageFormat.roll80);
    // Narrow 58 mm rolls: smaller text so names and prices fit.
    final fs = page.width < 60 * PdfPageFormat.mm ? 7.5 : (page.width > 120 * PdfPageFormat.mm ? 11.0 : 9.0);
    final doc = pw.Document(theme: _theme, title: 'MLK $number');
    doc.addPage(pw.Page(
      pageFormat: page,
      textDirection: rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        if (shopName.isNotEmpty)
          pw.Text(shopName,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
        if (shopAddress.isNotEmpty)
          pw.Text(shopAddress, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: fs)),
        if (shopPhone.isNotEmpty)
          pw.Text(shopPhone, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: fs)),
        pw.Text('${t('فاتورة', 'Facture', 'Invoice')} $number', textAlign: pw.TextAlign.center),
        pw.Text(when, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9)),
        pw.Text('${t('المصدر', 'Origine', 'Source')}: $source',
            textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 9)),
        if (cancelled)
          pw.Text(t('ملغاة', 'ANNULÉE', 'CANCELLED'),
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.red)),
        pw.Divider(),
        for (final l in lines)
          pw.Row(children: [
            pw.Expanded(
                child: pw.Text('${l.name}  ${l.qty} × ${formatDzd(l.unitPriceCentimes, lang)}',
                    style: pw.TextStyle(fontSize: fs))),
            pw.Text(formatDzd(l.qty * l.unitPriceCentimes, lang), style: pw.TextStyle(fontSize: fs)),
          ]),
        pw.Divider(),
        pw.Row(children: [
          pw.Expanded(child: pw.Text(t('المجموع', 'Total', 'Total'), style: pw.TextStyle(fontWeight: pw.FontWeight.bold))),
          pw.Text(formatDzd(totalCentimes, lang), style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        ]),
        if (paidCentimes != null)
          pw.Row(children: [
            pw.Expanded(child: pw.Text(t('المدفوع', 'Payé', 'Paid'), style: pw.TextStyle(fontSize: fs))),
            pw.Text(formatDzd(paidCentimes, lang), style: pw.TextStyle(fontSize: fs)),
          ]),
        if (changeCentimes > 0)
          pw.Row(children: [
            pw.Expanded(child: pw.Text(t('الباقي للزبون', 'Rendu', 'Change'), style: pw.TextStyle(fontSize: fs))),
            pw.Text(formatDzd(changeCentimes, lang), style: pw.TextStyle(fontSize: fs)),
          ]),
        if (debtCentimes > 0)
          pw.Row(children: [
            pw.Expanded(child: pw.Text(t('بالدين', 'À crédit', 'On credit'), style: pw.TextStyle(fontSize: fs))),
            pw.Text(formatDzd(debtCentimes, lang), style: pw.TextStyle(fontSize: fs)),
          ]),
        if (returnedCentimes > 0)
          pw.Row(children: [
            pw.Expanded(child: pw.Text(t('مرتجع', 'Retour', 'Return'))),
            pw.Text('− ${formatDzd(returnedCentimes, lang)}'),
          ]),
        if (footer.isNotEmpty) ...[
          pw.SizedBox(height: 6),
          pw.Text(footer, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: fs)),
        ],
      ]),
    ));
    return doc.save();
  }

  /// A customer's statement: debt invoices, returns and payments with the
  /// running balance (A4 or 80 mm roll).
  Future<Uint8List> statementPdf({
    required String shopName,
    required String customerName,
    String? customerPhone,
    required List<({DateTime at, String kind, int amountCentimes, int balanceCentimes, String? reference})> lines,
    required int balanceCentimes,
    required DateTime printedAt,
    bool a4 = true,
    String lang = 'ar',
  }) async {
    final rtl = lang == 'ar';
    String t(String ar, String fr) => rtl ? ar : fr;
    String two(int n) => n.toString().padLeft(2, '0');
    String day(DateTime d) => '${two(d.day)}/${two(d.month)}/${d.year}';
    String kind(String k) => switch (k) {
          'sale' => t('فاتورة بالدين', 'Facture à crédit'),
          'return' => t('مرتجع', 'Retour'),
          _ => t('دفعة', 'Versement'),
        };
    final small = pw.TextStyle(fontSize: a4 ? 10 : 8);
    final bold = pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: a4 ? 11 : 9);
    final doc = pw.Document(theme: _theme, title: 'MLK $customerName');
    final header = <pw.Widget>[
      if (shopName.isNotEmpty)
        pw.Text(shopName,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
      pw.Text(t('كشف حساب زبون', 'Relevé de compte client'),
          textAlign: pw.TextAlign.center, style: bold),
      pw.Text(customerName + (customerPhone == null ? '' : '  $customerPhone'),
          textAlign: pw.TextAlign.center),
      pw.Text('${day(printedAt)} ${two(printedAt.hour)}:${two(printedAt.minute)}',
          textAlign: pw.TextAlign.center, style: small),
      pw.Divider(),
    ];
    final body = <pw.Widget>[
      for (final l in lines)
        pw.Row(children: [
          pw.SizedBox(width: a4 ? 70 : 52, child: pw.Text(day(l.at), style: small)),
          pw.Expanded(
              child: pw.Text('${kind(l.kind)}${l.reference == null ? '' : ' ${l.reference}'}',
                  style: small)),
          pw.SizedBox(
              width: a4 ? 90 : 56,
              child: pw.Text(formatDzd(l.amountCentimes, lang), style: small)),
          pw.SizedBox(
              width: a4 ? 90 : 56,
              child: pw.Text(formatDzd(l.balanceCentimes, lang), style: small)),
        ]),
      pw.Divider(),
      pw.Row(children: [
        pw.Expanded(child: pw.Text(t('المتبقي', 'Reste dû'), style: bold)),
        pw.Text(formatDzd(balanceCentimes, lang), style: bold),
      ]),
    ];
    if (a4) {
      doc.addPage(pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          textDirection: rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
          build: (_) => [...header, ...body]));
    } else {
      doc.addPage(pw.Page(
          pageFormat: PdfPageFormat.roll80,
          textDirection: rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
          build: (_) => pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [...header, ...body])));
    }
    return doc.save();
  }

  /// A report: title, period, then label/value rows and optional sections
  /// (best sellers…). A4.
  Future<Uint8List> reportPdf({
    required String shopName,
    required String title,
    required String period,
    required List<(String, String)> rows,
    List<(String, List<(String, String)>)> sections = const [],
    String lang = 'ar',
  }) async {
    final rtl = lang == 'ar';
    final doc = pw.Document(theme: _theme, title: 'MLK $title');
    pw.Widget line((String, String) r, {bool head = false}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 2),
        child: pw.Row(children: [
          pw.Expanded(child: pw.Text(r.$1)),
          pw.Text(r.$2, style: head ? pw.TextStyle(fontWeight: pw.FontWeight.bold) : null),
        ]));
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      textDirection: rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
      build: (_) => [
        if (shopName.isNotEmpty)
          pw.Text(shopName,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
        pw.Text(title, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
        pw.Text(period, textAlign: pw.TextAlign.center),
        pw.Divider(),
        for (final r in rows) line(r, head: true),
        for (final sec in sections) ...[
          pw.SizedBox(height: 12),
          pw.Text(sec.$1, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.Divider(),
          for (final r in sec.$2) line(r),
        ],
      ],
    ));
    return doc.save();
  }
}

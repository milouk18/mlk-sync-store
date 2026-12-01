import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/services/print_service.dart';
import 'package:pdf/widgets.dart' as pw;

void main() {
  bool isPdf(List<int> b) => b.length > 500 && ascii.decode(b.sublist(0, 5)) == '%PDF-';

  test('labels: every size, Code 128 internal code, EAN with leading zeros', () async {
    final ps = PrintService();
    const items = [
      LabelItem(code: 'MLK0010000042', name: 'Huile', priceCentimes: 18000),
      LabelItem(code: '0012345678905', name: 'Lait', priceCentimes: 9000),
      LabelItem(code: '96385074', name: 'Eau'),
    ];
    for (final size in LabelSize.values) {
      final pdf = await ps.labelsPdf(items, size, copies: 2, lang: 'fr');
      expect(isPdf(pdf), isTrue, reason: size.name);
    }
  });

  test('symbology: EAN/UPC when valid, else Code 128', () {
    expect(symbologyFor('0012345678905').name, pw.Barcode.ean13().name);
    expect(symbologyFor('96385074').name, pw.Barcode.ean8().name);
    expect(symbologyFor('036000291452').name, pw.Barcode.upcA().name);
    expect(symbologyFor('MLK0010000042').name, pw.Barcode.code128().name);
    expect(symbologyFor('4006381333932').name, pw.Barcode.code128().name, reason: 'bad check digit');
  });

  test('invoice PDF, Arabic text with the app font', () async {
    final font = pw.Font.ttf(File('assets/fonts/IBMPlexSansArabic-Regular.ttf').readAsBytesSync().buffer.asByteData());
    final ps = PrintService(regular: font, bold: font);
    final pdf = await ps.invoicePdf(
      shopName: 'محل الاختبار',
      number: '001-000123',
      at: DateTime(2026, 12, 1, 10, 30),
      source: 'Samsung M36',
      lines: [(name: 'زيت', qty: 2, unitPriceCentimes: 18000)],
      totalCentimes: 36000,
      returnedCentimes: 18000,
    );
    expect(isPdf(pdf), isTrue);
    final labels = await ps.labelsPdf(
        const [LabelItem(code: 'MLK0000000001', name: 'زيت تجربة', priceCentimes: 18000)], LabelSize.mm40x30);
    expect(isPdf(labels), isTrue);
  });
}

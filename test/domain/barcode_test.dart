import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/domain/barcode.dart';

void main() {
  test('check digit uses weights 1 and 3', () {
    expect(ean13CheckDigit('200000000001'), 5);
  });

  test('validates real codes', () {
    expect(isValidEan13('4006381333931'), isTrue);
    expect(isValidEan13('4006381333932'), isFalse);
    expect(isValidEan13('12345'), isFalse);
    expect(isValidEan13('abcdefghijklm'), isFalse);
  });

  test('internal codes start with 20 and are valid', () {
    final code = nextInternalEan13(seq: 1);
    expect(code, '2000000000015');
    expect(code.length, 13);
    expect(isValidEan13(code), isTrue);
    expect(isValidEan13(nextInternalEan13(seq: 9999999999)), isTrue);
  });

  test('out of range sequence is rejected', () {
    expect(() => nextInternalEan13(seq: 0), throwsRangeError);
  });

  group('normalizeBarcode (scanner, camera, Arabic keyboard)', () {
    test('Enter, CR, Tab, spaces and GS removed', () {
      expect(normalizeBarcode(' 6130000000011\r\n'), '6130000000011');
      expect(normalizeBarcode('6130000000011\t'), '6130000000011');
      expect(normalizeBarcode('613 0000 000011'), '6130000000011');
      expect(normalizeBarcode('\u001d6130000000011'), '6130000000011');
    });

    test('Arabic-Indic and Persian digits become 0-9', () {
      expect(normalizeBarcode('٦١٣٠٠٠٠٠٠٠٠١١'), '6130000000011');
      expect(normalizeBarcode('۶۱۳۰۰۰۰۰۰۰۰۱۱'), '6130000000011');
      expect(normalizeBarcode('\u200f٦١٣٠٠٠٠٠٠٠٠١١\u200e'), '6130000000011');
    });

    test('AIM symbology prefix removed', () {
      expect(normalizeBarcode(']E06130000000011'), '6130000000011');
    });

    test('letters of Code 128 kept', () {
      expect(normalizeBarcode('AB-12/x'), 'AB-12/x');
    });
  });

  test('UPC-A and EAN-13 are the same code', () {
    expect(barcodeVariants('036000291452'), ['036000291452', '0036000291452']);
    expect(barcodeVariants('0036000291452'), ['0036000291452', '036000291452']);
    expect(barcodeVariants('6130000000011'), ['6130000000011']);
    expect(barcodeVariants('  '), isEmpty);
  });
}

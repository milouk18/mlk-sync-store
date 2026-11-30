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
}

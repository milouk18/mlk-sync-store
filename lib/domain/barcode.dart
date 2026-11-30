/// EAN-13 helpers. Internal codes start with `20`; prefixes 21–29 stay
/// free for weighing-scale labels (spec §7.9.1).
library;

/// Check digit for the first 12 digits of an EAN-13 (weights 1,3,1,3…).
int ean13CheckDigit(String twelveDigits) {
  if (!RegExp(r'^\d{12}$').hasMatch(twelveDigits)) {
    throw ArgumentError.value(twelveDigits, 'twelveDigits', 'needs 12 digits');
  }
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    final d = twelveDigits.codeUnitAt(i) - 48;
    sum += i.isEven ? d : d * 3;
  }
  return (10 - sum % 10) % 10;
}

bool isValidEan13(String code) {
  if (!RegExp(r'^\d{13}$').hasMatch(code)) return false;
  return ean13CheckDigit(code.substring(0, 12)) == code.codeUnitAt(12) - 48;
}

/// Internal barcode number [seq] (1 … 9 999 999 999): `20` + 10 digits + check.
String nextInternalEan13({required int seq}) {
  if (seq < 1 || seq > 9999999999) {
    throw RangeError.range(seq, 1, 9999999999, 'seq');
  }
  final body = '20${seq.toString().padLeft(10, '0')}';
  return '$body${ean13CheckDigit(body)}';
}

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

/// Cleans what a scanner, the camera or the keyboard gave us so it matches
/// the code saved with the product:
/// - spaces, tabs, Enter/CR and control characters (GS separator) removed,
/// - Arabic-Indic digits (٠١٢…) and Persian digits (۰۱۲…) turned into 0-9
///   (an Arabic keyboard or a scanner set to Arabic types those),
/// - the AIM symbology prefix some scanners add (`]E0`, `]C1`…) removed.
String normalizeBarcode(String raw) {
  final b = StringBuffer();
  for (final r in raw.runes) {
    if (r >= 0x0660 && r <= 0x0669) {
      b.writeCharCode(48 + r - 0x0660);
    } else if (r >= 0x06F0 && r <= 0x06F9) {
      b.writeCharCode(48 + r - 0x06F0);
    } else if (r <= 0x20 || r == 0x7F || r == 0xA0 || r == 0x200E || r == 0x200F || r == 0xFEFF) {
      // whitespace, control characters, RTL/LTR marks: dropped
    } else {
      b.writeCharCode(r);
    }
  }
  var s = b.toString();
  if (RegExp(r'^\][A-Za-z][0-9A-Za-z]').hasMatch(s) && s.length > 3) s = s.substring(3);
  return s;
}

/// The same product code written the other ways scanners report it:
/// a UPC-A (12 digits) is also the EAN-13 `0` + UPC-A, and the reverse.
List<String> barcodeVariants(String raw) {
  final c = normalizeBarcode(raw);
  if (c.isEmpty) return const [];
  final out = <String>[c];
  if (RegExp(r'^\d{12}$').hasMatch(c)) out.add('0$c');
  if (RegExp(r'^0\d{12}$').hasMatch(c)) out.add(c.substring(1));
  return out;
}

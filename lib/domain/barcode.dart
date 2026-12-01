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

/// What a code is, and whether its check digit is right.
enum BarcodeCheck {
  /// EAN-13, EAN-8, UPC-A or UPC-E with a correct check digit.
  valid,

  /// Looks like EAN/UPC (8, 12 or 13 digits) but the check digit is wrong:
  /// probably a typing or reading mistake.
  badChecksum,

  /// Any other code (Code 128, Code 39, QR, internal MLK…): no check digit
  /// that we can verify here.
  noChecksum,
}

/// Check digit of any EAN/UPC body (weights 3,1,3,1… from the right).
int gtinCheckDigit(String body) {
  if (!RegExp(r'^\d+$').hasMatch(body)) {
    throw ArgumentError.value(body, 'body', 'digits only');
  }
  var sum = 0;
  for (var i = 0; i < body.length; i++) {
    final d = body.codeUnitAt(body.length - 1 - i) - 48;
    sum += i.isEven ? d * 3 : d;
  }
  return (10 - sum % 10) % 10;
}

bool _gtinOk(String c) =>
    gtinCheckDigit(c.substring(0, c.length - 1)) == c.codeUnitAt(c.length - 1) - 48;

/// UPC-E (8 digits, number system 0 or 1) expanded to its UPC-A.
String? upcEToUpcA(String e) {
  if (!RegExp(r'^[01]\d{7}$').hasMatch(e)) return null;
  final ns = e[0], d = e.substring(1, 7), check = e[7];
  final last = d[5];
  final String body;
  switch (last) {
    case '0':
    case '1':
    case '2':
      body = '${d.substring(0, 2)}${last}0000${d.substring(2, 5)}';
    case '3':
      body = '${d.substring(0, 3)}00000${d.substring(3, 5)}';
    case '4':
      body = '${d.substring(0, 4)}00000${d[4]}';
    default:
      body = '${d.substring(0, 5)}0000$last';
  }
  return '$ns$body$check';
}

/// Checks an EAN-13 / EAN-8 / UPC-A / UPC-E code. Leading zeros are part of
/// the code and are never removed.
BarcodeCheck checkBarcode(String raw) {
  final c = normalizeBarcode(raw);
  if (!RegExp(r'^\d+$').hasMatch(c)) return BarcodeCheck.noChecksum;
  switch (c.length) {
    case 13:
    case 12:
      return _gtinOk(c) ? BarcodeCheck.valid : BarcodeCheck.badChecksum;
    case 8:
      // EAN-8, or a UPC-E (starts with 0/1) whose check is that of its UPC-A.
      if (_gtinOk(c)) return BarcodeCheck.valid;
      final a = upcEToUpcA(c);
      return a != null && _gtinOk(a) ? BarcodeCheck.valid : BarcodeCheck.badChecksum;
    default:
      return BarcodeCheck.noChecksum;
  }
}

/// Internal shop code printed as Code 128: `MLK` + 3-digit device block +
/// 7-digit sequence, e.g. `MLK0010000042`. The computer uses block 000;
/// each linked phone gets its own block from the computer when it pairs, so
/// codes made on different devices never collide.
String internalCode128({required int block, required int seq}) {
  if (block < 0 || block > 999) throw RangeError.range(block, 0, 999, 'block');
  if (seq < 1 || seq > 9999999) throw RangeError.range(seq, 1, 9999999, 'seq');
  return 'MLK${block.toString().padLeft(3, '0')}${seq.toString().padLeft(7, '0')}';
}

bool isInternalCode(String code) =>
    RegExp(r'^MLK\d{10}$').hasMatch(code) || RegExp(r'^2\d{12}$').hasMatch(code);

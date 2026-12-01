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

/// A code read by the camera or a scanner, cleaned but kept as text:
/// leading zeros stay (`0012` is not `12`). Spaces and control characters
/// that some scanners add (Enter, tab, GS) are removed.
String cleanScannedCode(String raw) =>
    raw.replaceAll(RegExp(r'[\s\x00-\x1F\x7F]'), '');

/// Other spellings of the same printed code to try when the exact text is
/// not found: a UPC-A label (12 digits) is read as EAN-13 with a leading
/// `0` by some readers, and the other way round.
List<String> barcodeVariants(String code) {
  final c = cleanScannedCode(code);
  if (RegExp(r'^\d{12}$').hasMatch(c)) return ['0$c'];
  if (RegExp(r'^0\d{12}$').hasMatch(c)) return [c.substring(1)];
  return const [];
}

/// Stops one label from being counted again and again while the camera
/// stays pointed at it: a code is accepted, then ignored as long as it
/// keeps being seen; it counts again only after it left the camera for
/// [gap] (or when another code was accepted in between).
class ScanDeduper {
  ScanDeduper({this.gap = const Duration(milliseconds: 1500)});
  final Duration gap;
  String? _last;
  DateTime? _lastSeen;

  /// True when [code] seen at [now] is a new reading to act on.
  bool accept(String code, DateTime now) {
    final same = code == _last &&
        _lastSeen != null &&
        now.difference(_lastSeen!) < gap;
    _lastSeen = now;
    if (same) return false;
    _last = code;
    return true;
  }

  void reset() {
    _last = null;
    _lastSeen = null;
  }
}

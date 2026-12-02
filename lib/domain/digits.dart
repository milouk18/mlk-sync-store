/// Numbers typed on an Arabic keyboard.
///
/// A Samsung (or any) keyboard set to Arabic types Arabic-Indic digits
/// (٠١٢٣…), sometimes Persian ones (۰۱۲۳…), the Arabic decimal separator
/// «٫» and thousands separator «٬». Every number field goes through
/// [normalizeDigits] before it is read, so «١٢٠٫٥» is 120.5 like «120.5».
library;

/// Arabic-Indic / Persian digits → 0-9, «٫» → «.», «٬» and RTL/LTR marks
/// removed. Everything else is kept as it is.
String normalizeDigits(String raw) {
  final b = StringBuffer();
  for (final r in raw.runes) {
    if (r >= 0x0660 && r <= 0x0669) {
      b.writeCharCode(48 + r - 0x0660);
    } else if (r >= 0x06F0 && r <= 0x06F9) {
      b.writeCharCode(48 + r - 0x06F0);
    } else if (r == 0x066B) {
      b.write('.'); // ٫ Arabic decimal separator
    } else if (r == 0x066C || r == 0x200E || r == 0x200F || r == 0x061C) {
      // ٬ Arabic thousands separator, direction marks: dropped
    } else {
      b.writeCharCode(r);
    }
  }
  return b.toString();
}

/// A whole quantity typed by the user (Arabic digits accepted, spaces
/// ignored). Null when empty, not a whole number, or negative.
int? parseQty(String raw) {
  final s = normalizeDigits(raw).replaceAll(RegExp(r'\s'), '');
  if (!RegExp(r'^\d{1,9}$').hasMatch(s)) return null;
  return int.parse(s);
}

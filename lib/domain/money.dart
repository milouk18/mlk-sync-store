/// Money helpers. All amounts are integer centimes (1 DA = 100 centimes).
library;

import 'digits.dart';

/// Integer division rounded toward positive infinity, correct for negatives.
int ceilDiv(int numerator, int denominator) {
  if (denominator <= 0) {
    throw ArgumentError.value(denominator, 'denominator', 'must be > 0');
  }
  final q = numerator ~/ denominator;
  final r = numerator - q * denominator;
  return r > 0 ? q + 1 : q;
}

/// Narrow no-break space used between thousands.
const thousandsSeparator = '\u202F';

/// Formats [centimes] as Algerian dinars.
///
/// `formatDzd(18000, 'ar')` → `180 دج`, `formatDzd(18000, 'fr')` → `180 DA`.
/// Thousands are separated by a narrow no-break space (U+202F): unlike a
/// plain space it keeps the digits together inside Arabic right-to-left text,
/// so `1 200` never shows as `200 1`. Centimes are shown only when not zero
/// (`formatDzd(12345, 'fr')` → `123,45 DA`).
String formatDzd(int centimes, String locale) {
  final negative = centimes < 0;
  final abs = centimes.abs();
  final dinars = abs ~/ 100;
  final cents = abs % 100;

  final digits = dinars.toString();
  final grouped = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) grouped.write(thousandsSeparator);
    grouped.write(digits[i]);
  }

  var amount = grouped.toString();
  if (cents != 0) amount = '$amount,${cents.toString().padLeft(2, '0')}';
  // LRM keeps the minus sign on the left inside Arabic text.
  if (negative) amount = '\u200E-$amount';

  final symbol = locale.startsWith('ar') ? 'دج' : 'DA';
  return '$amount $symbol';
}

/// [centimes] as text to put in an amount field: «180», or «123.45» when
/// there are centimes (never rounded away, unlike `toStringAsFixed(0)`).
String dzdInput(int centimes) {
  final neg = centimes < 0 ? '-' : '';
  final a = centimes.abs();
  final cents = a % 100;
  return cents == 0
      ? '$neg${a ~/ 100}'
      : '$neg${a ~/ 100}.${cents.toString().padLeft(2, '0')}';
}

/// Reads an amount typed in dinars ("180", "180,5", "1 200", or with
/// Arabic digits "١٨٠٫٥") as centimes.
/// Returns null for empty or invalid input and for negative amounts.
int? parseDzd(String input) {
  final s = normalizeDigits(input)
      .trim()
      .replaceAll(' ', '')
      .replaceAll(thousandsSeparator, '')
      .replaceAll(',', '.');
  // Digits and one decimal point only (no «1e3», «Infinity», «-5»), and
  // never more than ten billion dinars: a typing slip, not a price.
  if (!RegExp(r'^(\d{1,10}(\.\d*)?|\.\d+)$').hasMatch(s)) return null;
  final v = double.tryParse(s);
  if (v == null || v < 0) return null;
  return (v * 100).round();
}

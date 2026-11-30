/// Money helpers. All amounts are integer centimes (1 DA = 100 centimes).
library;

/// Integer division rounded toward positive infinity, correct for negatives.
int ceilDiv(int numerator, int denominator) {
  if (denominator <= 0) {
    throw ArgumentError.value(denominator, 'denominator', 'must be > 0');
  }
  final q = numerator ~/ denominator;
  final r = numerator - q * denominator;
  return r > 0 ? q + 1 : q;
}

/// Formats [centimes] as Algerian dinars.
///
/// `formatDzd(18000, 'ar')` → `180 دج`, `formatDzd(18000, 'fr')` → `180 DA`.
/// Thousands are separated by a space; centimes are shown only when not zero
/// (`formatDzd(12345, 'fr')` → `123,45 DA`).
String formatDzd(int centimes, String locale) {
  final negative = centimes < 0;
  final abs = centimes.abs();
  final dinars = abs ~/ 100;
  final cents = abs % 100;

  final digits = dinars.toString();
  final grouped = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) grouped.write(' ');
    grouped.write(digits[i]);
  }

  var amount = grouped.toString();
  if (cents != 0) amount = '$amount,${cents.toString().padLeft(2, '0')}';
  if (negative) amount = '-$amount';

  final symbol = locale.startsWith('ar') ? 'دج' : 'DA';
  return '$amount $symbol';
}

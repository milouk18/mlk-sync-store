/// How a sale is paid (spec §7.3): cash, bank card via TPE (CIB / Edahabia),
/// debt on a customer account, or a mix of these.
library;

enum PaymentMethod { cash, card, debt, mixed }

class PaymentMismatchException implements Exception {
  PaymentMismatchException({required this.expected, required this.actual});
  final int expected;
  final int actual;
  @override
  String toString() =>
      'PaymentMismatchException: parts sum to $actual, total is $expected';
}

class MissingCustomerException implements Exception {
  @override
  String toString() => 'MissingCustomerException: debt needs a customer';
}

class Payment {
  const Payment({
    required this.method,
    this.cashCentimes = 0,
    this.cardCentimes = 0,
    this.debtCentimes = 0,
    this.cardReference,
    this.customerId,
  });

  factory Payment.cash(int total) =>
      Payment(method: PaymentMethod.cash, cashCentimes: total);

  factory Payment.card(int total, {String? reference}) => Payment(
        method: PaymentMethod.card,
        cardCentimes: total,
        cardReference: reference,
      );

  factory Payment.debt(int total, {required String customerId}) => Payment(
        method: PaymentMethod.debt,
        debtCentimes: total,
        customerId: customerId,
      );

  final PaymentMethod method;
  final int cashCentimes;
  final int cardCentimes;
  final int debtCentimes;

  /// Optional TPE transaction number.
  final String? cardReference;
  final String? customerId;

  int get paidCentimes => cashCentimes + cardCentimes + debtCentimes;
}

/// Throws unless the payment parts add up exactly to [totalCentimes].
void validatePayment(Payment p, int totalCentimes) {
  for (final (name, v) in [
    ('cashCentimes', p.cashCentimes),
    ('cardCentimes', p.cardCentimes),
    ('debtCentimes', p.debtCentimes),
  ]) {
    if (v < 0) throw ArgumentError.value(v, name, 'must be ≥ 0');
  }
  if (p.paidCentimes != totalCentimes) {
    throw PaymentMismatchException(
        expected: totalCentimes, actual: p.paidCentimes);
  }
  if (p.debtCentimes > 0 && (p.customerId == null || p.customerId!.isEmpty)) {
    throw MissingCustomerException();
  }
}

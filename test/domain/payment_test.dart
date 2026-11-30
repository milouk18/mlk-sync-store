import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/domain/payment.dart';

void main() {
  test('mixed 100 cash + 80 card on 180 is valid', () {
    validatePayment(
      const Payment(
          method: PaymentMethod.mixed, cashCentimes: 10000, cardCentimes: 8000),
      18000,
    );
  });

  test('parts that do not add up are rejected', () {
    expect(
      () => validatePayment(
        const Payment(
            method: PaymentMethod.mixed, cashCentimes: 10000, cardCentimes: 7000),
        18000,
      ),
      throwsA(isA<PaymentMismatchException>()
          .having((e) => e.actual, 'actual', 17000)),
    );
  });

  test('debt needs a customer', () {
    expect(
      () => validatePayment(
          const Payment(method: PaymentMethod.debt, debtCentimes: 5000), 5000),
      throwsA(isA<MissingCustomerException>()),
    );
    validatePayment(Payment.debt(5000, customerId: 'c1'), 5000);
  });

  test('negative part is rejected', () {
    expect(
      () => validatePayment(
        const Payment(
            method: PaymentMethod.mixed, cashCentimes: 20000, cardCentimes: -2000),
        18000,
      ),
      throwsArgumentError,
    );
  });

  test('card keeps the optional TPE reference', () {
    final p = Payment.card(18000, reference: 'TPE-4471');
    validatePayment(p, 18000);
    expect(p.cardReference, 'TPE-4471');
  });
}

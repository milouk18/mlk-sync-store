// A linked phone sells on credit and records the customer's payments while
// cut off from the shop computer; the answer to the payment is lost once.
// The computer must count each payment once and the phone must show the
// computer's balance (all devices) afterwards.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/services/cash_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';

import 'two_phones_count_test.dart' show Store, one, report;

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  const t = Timeout(Duration(minutes: 3));

  test('debt + payments on the phone, answer lost: counted once, balances agree', () async {
    final s = await Store.open(['Samsung A']);
    final a = s.phones.single;
    await a.cable.unplug();
    final c = await a.services.customers.addCustomer(name: 'كريم', phone: '0555123456');
    await a.services.sales.recordSale(
        lines: [SaleLineInput(s.oil, 2, 18000)],
        payment: Payment.debt(36000, customerId: c),
        allowBelowCost: true);
    expect(await a.services.customers.balanceOf(c), 36000, reason: 'offline: own data');
    await a.services.customers.recordPayment(c, 10000);
    expect(await a.services.customers.balanceOf(c), 26000);
    await a.services.cash.addEntry(kind: CashService.expense, category: 'نقل', amountCentimes: 2000);

    s.hub.dropAcksAfterSave = 1;
    await a.cable.plug();
    await a.sync();
    await a.restart();
    await a.sync(times: 2);

    final hubC = s.computer.customers;
    final r = {
      'hubBalance': await hubC.balanceOf(c),
      'phoneBalance': await a.services.customers.balanceOf(c),
      'hubPayments': await one(s.hubDb, 'SELECT count(*) AS n FROM customer_payments'),
      'hubExpenses': await one(s.hubDb, "SELECT count(*) AS n FROM cash_entries WHERE kind = 'expense'"),
      'phonePending': await a.services.sync.pendingCount(),
    };
    report('customerPayment_lostAck', r);
    expect(r['hubBalance'], 26000);
    expect(r['phoneBalance'], 26000);
    expect(r['hubPayments'], 1);
    expect(r['hubExpenses'], 1);
    expect(r['phonePending'], 0);
    expect(await one(s.hubDb, 'SELECT count(*) AS n FROM customers'), 1);

    // The computer takes a payment too: the phone sees the new balance.
    await hubC.recordPayment(c, 6000);
    await a.sync(times: 2);
    expect(await a.services.customers.balanceOf(c), 20000);

    // The phone cannot take more than what is owed in total.
    await expectLater(a.services.customers.recordPayment(c, 20001),
        throwsA(isA<Exception>()));
    await a.services.customers.recordPayment(c, 20000);
    await a.sync(times: 2);
    expect(await hubC.balanceOf(c), 0);
    expect(await a.services.customers.balanceOf(c), 0);

    final report2 = await s.computer.cash.report(
        DateTime.now().subtract(const Duration(days: 1)), DateTime.now().add(const Duration(days: 1)));
    expect(report2.expensesCentimes, 2000, reason: 'phone expense in the shop report');
    expect(report2.paymentsCentimes, 36000);
    await s.close();
  }, timeout: t);
}

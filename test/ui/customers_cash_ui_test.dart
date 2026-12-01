import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';
import 'package:mlk_sync_store/ui/cash/cash_page.dart';
import 'package:mlk_sync_store/ui/customers/customers_page.dart';
import 'package:mlk_sync_store/ui/dashboard/dashboard_page.dart';

import 'helpers.dart';

void main() {
  testWidgets('customers: debt shown, duplicate warned, partial payment lowers the balance',
      timeout: const Timeout(Duration(seconds: 90)), (tester) async {
    final s = newServices();
    late String karim;
    await tester.runAsync(() async {
      final oil = await s.catalog.saveProduct(
          const ProductInput(nameAr: 'زيت', tierPrices: {PriceTier.retail: 18000}));
      final sup = await s.catalog.addSupplier(name: 'م');
      await s.purchases.recordPurchase(supplierId: sup, lines: [PurchaseLineInput(oil, 10, 12000)]);
      karim = await s.customers.addCustomer(name: 'كريم', phone: '0555123456');
      await s.sales.recordSale(
          lines: [SaleLineInput(oil, 2, 18000)],
          payment: Payment.debt(36000, customerId: karim),
          allowBelowCost: true);
    });
    await pumpPage(tester, s, const CustomersPage(), size: const Size(412, 900));
    expect(find.byKey(const Key('totalDebts')), findsOneWidget);
    expect(find.text('360 دج'), findsWidgets);

    // Same phone again → warning, keep the existing one.
    await tester.tap(find.byKey(const Key('addCustomer')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('customerName')), 'كريم ب');
    await tester.enterText(find.byKey(const Key('customerPhone')), '0555 12 34 56');
    await tester.tap(find.byKey(const Key('saveCustomer')));
    await settle(tester);
    expect(find.byKey(const Key('useExistingCustomer')), findsOneWidget);
    await tester.tap(find.byKey(const Key('useExistingCustomer')));
    await settle(tester);
    expect((await tester.runAsync(() => s.customers.list()))!.length, 1);

    // Open the customer, pay 100 DA.
    await tester.tap(find.byKey(Key('customer-$karim')));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1)); // page transition
    await settle(tester);
    expect(find.byKey(const Key('customerBalance')), findsOneWidget);
    await tester.tap(find.byKey(const Key('addPayment')));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(find.byKey(const Key('paymentAmount')), '100');
    await tester.tap(find.byKey(const Key('savePayment')));
    await settle(tester);
    expect(tester.widget<Text>(find.byKey(const Key('customerBalance'))).data, '260 دج');
    expect(find.text('دفعة'), findsWidgets, reason: 'payment on the statement');
  });

  testWidgets('cash: open, expense, expected amount; dashboard shows the day',
      timeout: const Timeout(Duration(seconds: 90)), (tester) async {
    final s = newServices();
    await pumpPage(tester, s, const CashPage(), size: const Size(412, 900));
    expect(find.byKey(const Key('drawerClosed')), findsOneWidget);
    await tester.tap(find.byKey(const Key('openDrawer')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('cashAmount')), '1000');
    await tester.tap(find.byKey(const Key('cashOk')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('addExpense')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('entryAmount')), '150');
    await tester.enterText(find.byKey(const Key('entryCategory')), 'كهرباء');
    await tester.tap(find.byKey(const Key('saveEntry')));
    await settle(tester);
    expect(tester.widget<Text>(find.byKey(const Key('expectedCash'))).data, '850 دج');
    expect(find.text('كهرباء'), findsOneWidget);

    await pumpPage(tester, s, const DashboardPage(), size: const Size(1280, 800));
    expect(find.byKey(const Key('dashNetProfit')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('dashNetProfit'))).data, contains('-150'));
  });
}

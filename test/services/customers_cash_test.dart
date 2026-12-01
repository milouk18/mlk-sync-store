import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/cash_service.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/customer_service.dart';
import 'package:mlk_sync_store/services/print_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late AppDatabase db;
  late SaleService sales;
  late CustomerService customers;
  late CashService cash;
  late String oil, tea;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    sales = SaleService(db);
    customers = CustomerService(db);
    cash = CashService(db);
    final cat = CatalogService(db);
    oil = await cat.saveProduct(const ProductInput(nameAr: 'زيت', tierPrices: {PriceTier.retail: 18000}));
    tea = await cat.saveProduct(const ProductInput(nameAr: 'شاي', tierPrices: {PriceTier.retail: 5000}));
    final sup = await cat.addSupplier(name: 'م');
    await PurchaseService(db).recordPurchase(
        supplierId: sup, lines: [PurchaseLineInput(oil, 10, 12000), PurchaseLineInput(tea, 10, 3000)]);
  });
  tearDown(() => db.close());

  Future<String> sellOnDebt(String customerId, {DateTime? at}) async => (await sales.recordSale(
          lines: [SaleLineInput(oil, 2, 18000)],
          payment: Payment.debt(36000, customerId: customerId),
          allowBelowCost: true,
          at: at))
      .saleId;

  group('customers', () {
    test('duplicate name or phone is caught; can be saved anyway', () async {
      await customers.addCustomer(name: 'أحمد  بن علي', phone: '0555 12 34 56');
      expect(await customers.findDuplicate('أحمد بن علي', null), isNotNull);
      expect(await customers.findDuplicate('آخر', '0555123456'), isNotNull);
      expect(await customers.findDuplicate('آخر', '05'), isNull, reason: 'short phone not compared');
      await expectLater(customers.addCustomer(name: 'أحمد بن علي'),
          throwsA(isA<DuplicateCustomerException>()));
      await customers.addCustomer(name: 'أحمد بن علي', allowDuplicate: true);
      expect((await customers.list()).length, 2);
    });

    test('debt, partial payment, return on the invoice, full payment, statement', () async {
      final c = await customers.addCustomer(name: 'كريم');
      final sale = await sellOnDebt(c, at: DateTime(2026, 11, 1, 9));
      expect(await customers.balanceOf(c), 36000);
      await customers.recordPayment(c, 10000, note: 'نقدًا', at: DateTime(2026, 11, 2));
      expect(await customers.balanceOf(c), 26000);
      await expectLater(customers.recordPayment(c, 26001), throwsA(isA<InvalidPaymentException>()));
      await expectLater(customers.recordPayment(c, 0), throwsA(isA<InvalidPaymentException>()));
      expect(await customers.balanceOf(c), 26000, reason: 'refused payment changes nothing');

      // One oil brought back: the debt goes down by its price.
      await sales.returnItems(sale, qtyByProduct: {oil: 1}, at: DateTime(2026, 11, 3));
      expect(await customers.balanceOf(c), 8000);
      expect(await customers.totalDebts(), 8000);
      expect((await customers.list(debtorsOnly: true)).single.customer.id, c);

      await customers.recordPayment(c, 8000, at: DateTime(2026, 11, 4));
      expect(await customers.balanceOf(c), 0);
      expect(await customers.list(debtorsOnly: true), isEmpty);

      final st = await customers.statement(c);
      expect([for (final l in st) l.kind], ['sale', 'payment', 'return', 'payment']);
      expect([for (final l in st) l.balanceCentimes], [36000, 26000, 8000, 0]);
      expect(st.first.reference, isNotNull, reason: 'invoice number on the statement');

      final pdf = await PrintService().statementPdf(
        shopName: 'محل',
        customerName: 'كريم',
        lines: [
          for (final l in st)
            (at: l.at, kind: l.kind, amountCentimes: l.amountCentimes, balanceCentimes: l.balanceCentimes, reference: l.reference)
        ],
        balanceCentimes: 0,
        printedAt: DateTime(2026, 11, 5),
        lang: 'fr',
      );
      expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    });

    test('a cancelled debt invoice is no longer owed', () async {
      final c = await customers.addCustomer(name: 'سمير');
      final sale = await sellOnDebt(c);
      await sellOnDebt(c);
      expect(await customers.balanceOf(c), 72000);
      await sales.returnItems(sale, cancelAll: true);
      expect(await customers.balanceOf(c), 36000);
    });
  });

  group('cash drawer and reports', () {
    test('open, sales, payment, expense, income, refund → expected; close gives the gap', () async {
      final t0 = DateTime.now().subtract(const Duration(minutes: 10));
      await cash.open(500000, at: t0);
      await expectLater(cash.open(1), throwsA(isA<CashDrawerStateException>()));
      final cashSale = (await sales.recordSale(
              lines: [SaleLineInput(tea, 2, 5000)], payment: Payment.cash(10000), allowBelowCost: true))
          .saleId;
      final c = await customers.addCustomer(name: 'نبيل');
      await sellOnDebt(c);
      await customers.recordPayment(c, 6000);
      await cash.addEntry(kind: CashService.expense, category: 'كهرباء', amountCentimes: 3000);
      await cash.addEntry(kind: CashService.income, category: 'خدمة', amountCentimes: 1500, note: 'شحن');
      await sales.returnItems(cashSale, qtyByProduct: {tea: 1}); // 50 DA given back
      final st = (await cash.status())!;
      expect(st.cashSalesCentimes, 10000);
      expect(st.paymentsCentimes, 6000);
      expect(st.expensesCentimes, 3000);
      expect(st.incomesCentimes, 1500);
      expect(st.refundsCentimes, 5000);
      expect(st.expectedCentimes, 500000 + 10000 + 6000 + 1500 - 3000 - 5000);
      expect(await cash.categories(CashService.expense), ['كهرباء']);
      final gap = await cash.close(509000);
      expect(gap, -500);
      expect(await cash.status(), isNull);
      expect((await cash.closedSessions()).single.countedCentimes, 509000);
      await expectLater(cash.close(1), throwsA(isA<CashDrawerStateException>()));
    });

    test('a return on a debt invoice lowers the debt, not the drawer', () async {
      await cash.open(0, at: DateTime.now().subtract(const Duration(minutes: 1)));
      final c = await customers.addCustomer(name: 'رضا');
      final sale = await sellOnDebt(c);
      await sales.returnItems(sale, qtyByProduct: {oil: 1});
      expect((await cash.status())!.refundsCentimes, 0);
      expect(await customers.balanceOf(c), 18000);
    });

    test('period report: sales, returns, profit, expenses, net; best/slow; stock value', () async {
      final day = DateTime(2026, 11, 10);
      final a = (await sales.recordSale(
              lines: [SaleLineInput(oil, 3, 18000), SaleLineInput(tea, 1, 5000)],
              payment: Payment.cash(59000),
              allowBelowCost: true,
              at: day.add(const Duration(hours: 9))))
          .saleId;
      await sales.returnItems(a, qtyByProduct: {oil: 1}, at: day.add(const Duration(hours: 10)));
      await cash.addEntry(
          kind: CashService.expense, category: 'كراء', amountCentimes: 4000, at: day.add(const Duration(hours: 11)));
      await cash.addEntry(
          kind: CashService.income, category: 'خدمة', amountCentimes: 1000, at: day.add(const Duration(hours: 12)));
      // Outside the period: ignored.
      await cash.addEntry(kind: CashService.expense, category: 'كراء', amountCentimes: 99900, at: DateTime(2026, 11, 11, 8));

      final r = await cash.report(day, day.add(const Duration(days: 1)));
      expect(r.salesCount, 1);
      expect(r.salesCentimes, 59000);
      expect(r.returnsCentimes, 18000);
      expect(r.netSalesCentimes, 41000);
      // Profit: oil 3×(180−120) + tea (50−30) − returned oil (180−120) = 140 DA.
      expect(r.grossProfitCentimes, 14000);
      expect(r.expensesCentimes, 4000);
      expect(r.incomesCentimes, 1000);
      expect(r.netProfitCentimes, 11000);

      final best = await cash.topProducts(day, day.add(const Duration(days: 1)));
      expect(best.first.$1, oil);
      expect(best.first.$3, 2, reason: 'net of the return');
      final slow = await cash.topProducts(day, day.add(const Duration(days: 1)), desc: false);
      expect(slow.first.$1, tea);

      // Stock left: oil 8 × 120 + tea 9 × 30 = 1230 DA.
      expect(await cash.stockValueCentimes(), 123000);

      final pdf = await PrintService().reportPdf(
          shopName: 'x', title: 'r', period: 'p', rows: [('a', 'b')], sections: [('s', [('c', 'd')])]);
      expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    });

    test('bad entries are refused', () async {
      await expectLater(cash.addEntry(kind: 'x', category: 'a', amountCentimes: 1), throwsArgumentError);
      await expectLater(cash.addEntry(kind: CashService.expense, category: ' ', amountCentimes: 1),
          throwsArgumentError);
      await expectLater(cash.addEntry(kind: CashService.expense, category: 'a', amountCentimes: 0),
          throwsArgumentError);
    });
  });
}

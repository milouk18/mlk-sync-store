import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/customer_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;
  late CatalogService catalog;
  late PurchaseService purchases;
  late SaleService sales;
  late String oil, ayoub;
  final day = DateTime(2026, 11, 30, 10);

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    catalog = CatalogService(db);
    purchases = PurchaseService(db);
    sales = SaleService(db);
    oil = await catalog.saveProduct(const ProductInput(
      nameAr: 'زيت',
      tierPrices: {PriceTier.retail: 18000},
    ));
    ayoub = await catalog.addSupplier(name: 'أيوب');
    await purchases.recordPurchase(
      supplierId: ayoub,
      lines: [PurchaseLineInput(oil, 20, 12000)],
      at: day.subtract(const Duration(days: 1)),
    );
  });

  tearDown(() => db.close());

  Future<int> saleRows() async => (await db.select(db.sales).get()).length;

  test('mixed 100 cash + 80 card on 180 is recorded', () async {
    final r = await sales.recordSale(
      lines: [SaleLineInput(oil, 1, 18000)],
      payment: const Payment(
          method: PaymentMethod.mixed, cashCentimes: 10000, cardCentimes: 8000),
      allowBelowCost: false,
      at: day,
    );
    expect(r.negativeStockProductIds, isEmpty);
    expect((await catalog.productView(oil)).stock, 19);
    final v = await catalog.productView(oil);
    expect(v.product.lastSalePriceCentimes, 18000);
    expect(v.product.lastSaleAt, day);
  });

  test('payment mismatch writes nothing', () async {
    expect(
      () => sales.recordSale(
        lines: [SaleLineInput(oil, 1, 18000)],
        payment: const Payment(
            method: PaymentMethod.mixed, cashCentimes: 10000, cardCentimes: 7000),
        allowBelowCost: false,
      ),
      throwsA(isA<PaymentMismatchException>()),
    );
    expect(await saleRows(), 0);
    expect((await catalog.productView(oil)).stock, 20);
  });

  test('selling below the actual cost is blocked unless allowed', () async {
    await expectLater(
      () => sales.recordSale(
        lines: [SaleLineInput(oil, 1, 11000)],
        payment: Payment.cash(11000),
        allowBelowCost: false,
      ),
      throwsA(isA<BelowCostException>()
          .having((e) => e.costCentimes, 'cost', 12000)),
    );
    expect(await saleRows(), 0);
    expect((await catalog.productView(oil)).stock, 20);

    await sales.recordSale(
      lines: [SaleLineInput(oil, 1, 11000)],
      payment: Payment.cash(11000),
      allowBelowCost: true,
    );
    expect(await saleRows(), 1);
  });

  test('selling more than stock is allowed and flagged', () async {
    final r = await sales.recordSale(
      lines: [SaleLineInput(oil, 25, 18000)],
      payment: Payment.cash(25 * 18000),
      allowBelowCost: false,
    );
    expect(r.negativeStockProductIds, [oil]);
    expect((await catalog.productView(oil)).stock, -5);
  });

  test('debt sale on a customer account', () async {
    final c = await CustomerService(db).addCustomer(name: 'محمد');
    await sales.recordSale(
      lines: [SaleLineInput(oil, 2, 18000)],
      payment: Payment.debt(36000, customerId: c),
      allowBelowCost: false,
      at: day,
    );
    final s = await sales.daySummary(day);
    expect(s.debtCentimes, 36000);
    expect(s.cashCentimes, 0);
  });

  group('expiry (FEFO)', () {
    late String milk;

    setUp(() async {
      milk = await catalog.saveProduct(const ProductInput(
        nameAr: 'حليب',
        tracksExpiry: true,
        tierPrices: {PriceTier.retail: 12000},
      ));
      // January batch entered first on purpose: FEFO follows the expiry date.
      await purchases.recordPurchase(supplierId: ayoub, lines: [
        PurchaseLineInput(milk, 10, 9000, expiresOn: DateTime(2027, 1, 5)),
      ]);
      await purchases.recordPurchase(supplierId: ayoub, lines: [
        PurchaseLineInput(milk, 10, 9000, expiresOn: DateTime(2026, 12, 10)),
      ]);
    });

    test('sell 12 → 10 from December, 2 from January', () async {
      await sales.recordSale(
        lines: [SaleLineInput(milk, 12, 12000)],
        payment: Payment.cash(12 * 12000),
        allowBelowCost: false,
        at: day,
      );
      final b = await sales.batchStock(milk);
      expect(b[0].expiresOn, DateTime(2026, 12, 10));
      expect(b[0].remainingQty, 0);
      expect(b[1].expiresOn, DateTime(2027, 1, 5));
      expect(b[1].remainingQty, 8);
    });

    test('expiringSoon lists only the December batch', () async {
      final soon = await sales.expiringSoon(today: day);
      expect(soon.length, 1);
      expect(soon.single.expiresOn, DateTime(2026, 12, 10));
      expect(soon.single.productName, 'حليب');
      expect(await sales.expired(today: day), isEmpty);
    });

    test('only expired stock left → blocked unless allowed', () async {
      final later = DateTime(2027, 2, 1);
      expect((await sales.expired(today: later)).length, 2);
      await expectLater(
        () => sales.recordSale(
          lines: [SaleLineInput(milk, 1, 12000)],
          payment: Payment.cash(12000),
          allowBelowCost: false,
          at: later,
        ),
        throwsA(isA<ExpiredBatchException>()),
      );
      await sales.recordSale(
        lines: [SaleLineInput(milk, 1, 12000)],
        payment: Payment.cash(12000),
        allowBelowCost: false,
        allowExpired: true,
        at: later,
      );
      expect((await catalog.productView(milk)).stock, 19);
    });
  });

  test('daySummary: cash 180 + card 180, real profit 120', () async {
    await sales.recordSale(
      lines: [SaleLineInput(oil, 1, 18000)],
      payment: Payment.cash(18000),
      allowBelowCost: false,
      at: day,
    );
    await sales.recordSale(
      lines: [SaleLineInput(oil, 1, 18000)],
      payment: Payment.card(18000, reference: 'TPE-1'),
      allowBelowCost: false,
      at: day.add(const Duration(hours: 3)),
    );
    // A sale on another day is not counted.
    await sales.recordSale(
      lines: [SaleLineInput(oil, 1, 18000)],
      payment: Payment.cash(18000),
      allowBelowCost: false,
      at: day.add(const Duration(days: 1)),
    );
    final s = await sales.daySummary(day);
    expect(s.salesCount, 2);
    expect(s.cashCentimes, 18000);
    expect(s.cardCentimes, 18000);
    expect(s.profitCentimes, 12000);
  });
}

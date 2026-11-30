import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;
  late CatalogService catalog;
  late PurchaseService purchases;
  late String oil, hossam, khaled, ayoub;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    catalog = CatalogService(db);
    purchases = PurchaseService(db);
    oil = await catalog.saveProduct(const ProductInput(
      nameAr: 'زيت',
      tierPrices: {PriceTier.retail: 18000, PriceTier.wholesale: 11000},
    ));
    hossam = await catalog.addSupplier(name: 'حسام');
    khaled = await catalog.addSupplier(name: 'خالد');
    ayoub = await catalog.addSupplier(name: 'أيوب');
    await catalog.setSupplierPrice(oil, hossam, 13000);
    await catalog.setSupplierPrice(oil, khaled, 15000);
    await catalog.setSupplierPrice(oil, ayoub, 12000);
  });

  tearDown(() => db.close());

  test('purchase adds stock, updates supplier price and last purchase', () async {
    await purchases.recordPurchase(
      supplierId: hossam,
      lines: [PurchaseLineInput(oil, 20, 12500)],
    );
    final v = await catalog.productView(oil);
    expect(v.stock, 20);
    expect(
      v.supplierPrices.firstWhere((p) => p.supplierId == hossam).unitCostCentimes,
      12500,
    );
    expect(v.product.lastPurchaseSupplierId, hossam);
    expect(v.product.lastPurchaseCostCentimes, 12500);
    expect(v.product.lastPurchaseAt, isNotNull);
    // أيوب stays the cheapest.
    expect(v.best!.supplierId, ayoub);
  });

  test('two purchases accumulate stock', () async {
    await purchases.recordPurchase(
        supplierId: ayoub, lines: [PurchaseLineInput(oil, 5, 12000)]);
    await purchases.recordPurchase(
        supplierId: khaled, lines: [PurchaseLineInput(oil, 7, 15000)]);
    expect((await catalog.productView(oil)).stock, 12);
  });

  test('qty ≤ 0 or negative cost throws ArgumentError and writes nothing', () async {
    expect(
      () => purchases.recordPurchase(
          supplierId: hossam, lines: [PurchaseLineInput(oil, 0, 12500)]),
      throwsArgumentError,
    );
    expect(
      () => purchases.recordPurchase(
          supplierId: hossam, lines: [PurchaseLineInput(oil, 3, -1)]),
      throwsArgumentError,
    );
    expect((await catalog.productView(oil)).stock, 0);
  });

  test('expiry-tracked product needs an expiry date', () async {
    final milk = await catalog.saveProduct(
        const ProductInput(nameAr: 'حليب', tracksExpiry: true));
    await expectLater(
      () => purchases.recordPurchase(
          supplierId: hossam,
          lines: [
            PurchaseLineInput(oil, 4, 12000),
            PurchaseLineInput(milk, 10, 9000),
          ]),
      throwsA(isA<MissingExpiryException>()),
    );
    // Whole invoice rolled back.
    expect((await catalog.productView(oil)).stock, 0);

    await purchases.recordPurchase(supplierId: hossam, lines: [
      PurchaseLineInput(milk, 10, 9000, expiresOn: DateTime(2026, 12, 10)),
    ]);
    expect((await catalog.productView(milk)).stock, 10);
  });

  test('proposeOrder groups by cheapest supplier, unknown under ""', () async {
    final sugar = await catalog.saveProduct(const ProductInput(nameAr: 'سكر'));
    final order = await purchases.proposeOrder([
      (productId: oil, qty: 10),
      (productId: sugar, qty: 5),
    ]);
    expect(order.keys.toSet(), {ayoub, ''});
    expect(order[ayoub]!.single.productId, oil);
    expect(order[ayoub]!.single.unitCostCentimes, 12000);
    expect(order[ayoub]!.single.supplierName, 'أيوب');
    expect(order['']!.single.productName, 'سكر');
    expect(order['']!.single.unitCostCentimes, isNull);
  });

  test('previewProfit: 20 × زيت at 12000 with retail 18000', () async {
    final p = await purchases.previewProfit([PurchaseLineInput(oil, 20, 12000)]);
    final line = p.lines.single;
    expect(line.unitProfitCentimes, 6000);
    expect(line.lineProfitCentimes, 120000);
    expect(line.marginPercent, closeTo(50, 0.001));
    expect(line.belowCost, isFalse);
    expect(p.expectedProfitCentimes, 120000);
    expect(p.expectedMarginPercent, closeTo(50, 0.001));
  });

  test('previewProfit flags a tier price below cost', () async {
    final p = await purchases.previewProfit(
      [PurchaseLineInput(oil, 2, 12000)],
      tier: PriceTier.wholesale,
    );
    final line = p.lines.single;
    expect(line.belowCost, isTrue);
    expect(line.lineProfitCentimes, -2000);
  });

  test('previewProfit with no tier price gives null profit, no crash', () async {
    final p = await purchases.previewProfit(
      [PurchaseLineInput(oil, 2, 12000)],
      tier: PriceTier.semiWholesale,
    );
    expect(p.lines.single.unitProfitCentimes, isNull);
    expect(p.lines.single.belowCost, isFalse);
    expect(p.expectedProfitCentimes, 0);
  });
}

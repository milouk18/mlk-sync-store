import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/domain/period.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/inventory_service.dart';
import 'package:mlk_sync_store/services/invoice_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late AppDatabase db;
  late SaleService sales;
  late InventoryService inv;
  late String oil, tea;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    sales = SaleService(db);
    inv = InventoryService(db);
    final cat = CatalogService(db);
    oil = await cat.saveProduct(const ProductInput(nameAr: 'زيت', tierPrices: {PriceTier.retail: 18000}));
    tea = await cat.saveProduct(const ProductInput(nameAr: 'شاي', tierPrices: {PriceTier.retail: 5000}));
    final sup = await cat.addSupplier(name: 'م');
    await PurchaseService(db).recordPurchase(
        supplierId: sup, lines: [PurchaseLineInput(oil, 10, 12000), PurchaseLineInput(tea, 10, 3000)]);
  });
  tearDown(() => db.close());

  Future<String> sell() async => (await sales.recordSale(
          lines: [SaleLineInput(oil, 3, 18000), SaleLineInput(tea, 2, 5000)],
          payment: Payment.cash(64000),
          allowBelowCost: true))
      .saleId;

  test('invoice numbers: device block + sequence, never repeated', () async {
    final a = await sell(), b = await sell();
    final list = await InvoiceService(db).recent();
    final byId = {for (final s in list) s.id: s.number};
    expect(byId[a], '000-000001');
    expect(byId[b], '000-000002');
    await db.writeSetting(barcodeBlockKey, '7'); // a phone with block 007
    final c = await sell();
    expect((await InvoiceService(db).byId(c))!.number, '007-000003');
    expect((await InvoiceService(db).byId(c))!.displayNumber, '007-000003');
  });

  test('return part of an invoice: stock back, never more than sold', () async {
    final id = await sell();
    expect(await inv.stockOf(oil), 7);
    await sales.returnItems(id, qtyByProduct: {oil: 2});
    expect(await inv.stockOf(oil), 9);
    expect(await inv.stockOf(tea), 8);
    final left = {for (final r in await sales.returnable(id)) r.productId: r.left};
    expect(left[oil], 1);
    await expectLater(sales.returnItems(id, qtyByProduct: {oil: 2}),
        throwsA(isA<ReturnTooLargeException>()));
    expect(await inv.stockOf(oil), 9, reason: 'refused return changes nothing');
    final s = (await InvoiceService(db).byId(id))!;
    expect(s.returnedCentimes, 36000);
    expect(s.cancelled, isFalse);
  });

  test('cancel an invoice: everything left comes back, invoice kept and marked', () async {
    final id = await sell();
    await sales.returnItems(id, qtyByProduct: {oil: 1});
    await sales.returnItems(id, cancelAll: true);
    expect(await inv.stockOf(oil), 10);
    expect(await inv.stockOf(tea), 10);
    final s = (await InvoiceService(db).byId(id))!;
    expect(s.cancelled, isTrue);
    expect(s.returnedCentimes, 64000);
    await expectLater(sales.returnItems(id, cancelAll: true), throwsA(isA<SaleCancelledException>()));
    // Inventory: sold net = 0.
    final r = await inv.report(Period.days(DateTime.now(), DateTime.now()));
    expect(r.line(oil)!.sold, 0);
    expect(r.line(oil)!.closing, 10);
  });
}

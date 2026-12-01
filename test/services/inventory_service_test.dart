import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/domain/period.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/inventory_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;
  late CatalogService catalog;
  late InventoryService inv;
  late String oil;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    catalog = CatalogService(db);
    inv = InventoryService(db);
    oil = await catalog.saveProduct(
        const ProductInput(nameAr: 'زيت', tierPrices: {PriceTier.retail: 18000}));
  });

  tearDown(() => db.close());

  Future<void> buy(int qty, DateTime at) async {
    final sup = await catalog.addSupplier(name: 'مورد');
    await PurchaseService(db)
        .recordPurchase(supplierId: sup, lines: [PurchaseLineInput(oil, qty, 12000)], at: at);
  }

  Future<void> sell(int qty, DateTime at) => SaleService(db).recordSale(
      lines: [SaleLineInput(oil, qty, 18000)],
      payment: Payment.cash(qty * 18000),
      allowBelowCost: true,
      at: at);

  test('out 2 then a count of 7: 10 → 8 → 7, count kept in history', () async {
    await buy(10, DateTime(2026, 11, 2, 9));
    expect(await inv.stockOf(oil), 10);
    final out = await inv.adjustStock(oil, -2, at: DateTime(2026, 11, 3, 9));
    expect(out.delta, -2);
    expect(await inv.stockOf(oil), 8);
    final c = await inv.recordCount(oil, 7, at: DateTime(2026, 11, 4, 9));
    expect(c.delta, -1);
    expect(await inv.stockOf(oil), 7);
    final counts = await inv.countsOf(oil);
    expect(counts.single.expectedQty, 8);
    expect(counts.single.countedQty, 7);
    // a count equal to the stock changes nothing but is remembered
    final same = await inv.recordCount(oil, 7);
    expect(same.delta, 0);
    expect(await inv.stockOf(oil), 7);
    expect(await inv.countsOf(oil), hasLength(2));
    await expectLater(inv.adjustStock(oil, 0), throwsArgumentError);
    await expectLater(inv.recordCount(oil, -1), throwsArgumentError);
  });

  test('weekly, monthly, yearly and date-to-date inventory', () async {
    await buy(10, DateTime(2026, 10, 20, 9)); // October
    await sell(3, DateTime(2026, 11, 2, 10)); // Monday, week of 31 Oct
    await buy(5, DateTime(2026, 11, 10, 10)); // week of 7 Nov
    await inv.adjustStock(oil, -2, at: DateTime(2026, 11, 11, 10));
    await inv.recordCount(oil, 9, at: DateTime(2026, 11, 12, 10)); // expected 10 → −1
    await sell(1, DateTime(2026, 12, 1, 10)); // December

    final week = await inv.report(Period.weekOf(DateTime(2026, 11, 10)));
    var l = week.line(oil)!;
    expect([l.opening, l.purchased, l.sold, l.adjusted, l.counted, l.closing],
        [7, 5, 0, -2, -1, 9]);
    expect(week.countsInPeriod, 1);

    final month = await inv.report(Period.monthOf(DateTime(2026, 11, 20)));
    l = month.line(oil)!;
    expect([l.opening, l.purchased, l.sold, l.adjusted, l.counted, l.closing],
        [10, 5, 3, -2, -1, 9]);
    expect(l.lastCountQty, 9);

    final year = await inv.report(Period.yearOf(DateTime(2026, 6)));
    l = year.line(oil)!;
    expect([l.opening, l.purchased, l.sold, l.closing], [0, 15, 4, 8]);

    final range = await inv.report(Period.days(DateTime(2026, 11, 2), DateTime(2026, 11, 10)));
    l = range.line(oil)!;
    expect([l.opening, l.purchased, l.sold, l.closing], [10, 5, 3, 12]);

    // report survives the trip to the phone
    final back = InventoryReport.fromJson(month.toJson());
    expect(back.line(oil)!.closing, 9);
    expect(back.period, month.period);
  });

  test('archived product without stock leaves the inventory', () async {
    await catalog.setArchived(oil, true);
    final p = Period.monthOf(DateTime.now());
    expect((await inv.report(p)).lines, isEmpty);
    expect((await inv.report(p, includeArchived: true)).lines.single.archived, isTrue);
  });

  test('stock movements of a product, newest first', () async {
    await buy(10, DateTime(2026, 11, 2, 9));
    await inv.adjustStock(oil, -2, at: DateTime(2026, 11, 3, 9));
    await inv.recordCount(oil, 7, at: DateTime(2026, 11, 4, 9));
    final m = await inv.movementsOf(oil);
    expect(m.map((x) => x.kind), ['count', 'adjust', 'purchase']);
    expect(m.map((x) => x.qty), [-1, -2, 10]);
  });
}

import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/domain/periods.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/inventory_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;
  late InventoryService inv;
  late SaleService sales;
  final ops = <(String, String)>[];

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    ops.clear();
    inv = InventoryService(db, onOp: (id, kind, productId, payload, at) async {
      ops.add((id, kind));
    });
    sales = SaleService(db);
  });

  tearDown(() => db.close());

  Future<String> oil() => inv.createProduct(const ProductInput(
      nameAr: 'زيت', barcodes: ['0012345'], tierPrices: {PriceTier.retail: 18000}));

  test('barcode is text: 0012345 found, 12345 is another code', () async {
    final id = await oil();
    expect((await inv.catalog.findByBarcode('0012345'))!.product.id, id);
    expect(await inv.catalog.findByBarcode('12345'), isNull);
    expect(await inv.catalog.findByBarcode(' 0012345\n'), isNotNull, reason: 'scanner Enter');
  });

  test('stock out keeps the product listed; archive hides it and keeps its history', () async {
    final id = await oil();
    await inv.moveStock(id, 10);
    await inv.moveStock(id, -2);
    expect(await inv.stockOf(id), 8);
    expect((await inv.catalog.searchProducts('زيت')).single.stock, 8);

    await sales.recordSale(
        lines: [SaleLineInput(id, 1, 18000)], payment: Payment.cash(18000), allowBelowCost: true);
    await inv.setArchived(id, true);
    expect(await inv.catalog.searchProducts('زيت'), isEmpty, reason: 'not in the sale list');
    expect(await inv.catalog.searchProducts('0012'), isEmpty);
    expect((await inv.catalog.searchProducts('زيت', includeArchived: true)).single.product.archived,
        isTrue);
    expect(await inv.stockOf(id), 7, reason: 'archiving does not touch the stock');
    expect(await db.select(db.sales).get(), hasLength(1), reason: 'invoice kept');
    expect(await db.select(db.stockMovements).get(), hasLength(3), reason: 'moves kept');
    expect(ops.map((o) => o.$2).toList(), [
      OpKind.productCreate,
      OpKind.stockMove,
      OpKind.stockMove,
      OpKind.productArchive,
    ]);
  });

  test('period report: opening, in, out, closing; last day included completely', () async {
    final id = await oil();
    // Algiers wall clock = UTC+1.
    DateTime algiers(int m, int d, int h, [int min = 0]) =>
        DateTime.utc(2026, m, d, h, min).subtract(algiersOffset);
    await inv.moveStock(id, 10, at: algiers(11, 25, 9)); // before
    await inv.moveStock(id, 5, at: algiers(12, 1, 0, 0)); // first minute
    await inv.moveStock(id, -3, at: algiers(12, 3, 23, 59)); // last minute
    await inv.moveStock(id, -1, at: algiers(12, 4, 0, 0)); // after
    final r = (await inv.periodReport(Period.days(DateTime(2026, 12, 1), DateTime(2026, 12, 3))))
        .single;
    expect((r.opening, r.inQty, r.outQty, r.closing), (10, 5, 3, 12));

    final month = (await inv.periodReport(Period.month(2026, 12))).single;
    expect((month.opening, month.inQty, month.outQty, month.closing), (10, 5, 4, 11));
    final year = (await inv.periodReport(Period.year(2026))).single;
    expect((year.opening, year.closing), (0, 11));
  });

  test('physical count: theoretical kept at counting time, a sale during the count keeps its '
      'effect, one adjustment per product, approving twice is refused', () async {
    final id = await oil();
    final sugar = await inv.createProduct(const ProductInput(nameAr: 'سكر'));
    await inv.moveStock(id, 10);
    await inv.moveStock(sugar, 4);

    final c = await inv.startCount();
    expect(await inv.startCount(), c, reason: 'one open count at a time');
    await inv.setCounted(c, id, 7); // system shows 10
    expect(await inv.countOne(c, sugar), 1);
    expect(await inv.countOne(c, sugar), 2);
    await inv.setCounted(c, sugar, 4); // corrected by hand: no difference

    // Sold 2 after counting, before approving.
    await sales.recordSale(
        lines: [SaleLineInput(id, 2, 18000)], payment: Payment.cash(36000), allowBelowCost: true);

    final lines = await inv.countLines(c);
    expect({for (final l in lines) l.line.productId: l.difference}, {id: -3, sugar: 0});

    await inv.commitCount(c);
    expect(await inv.stockOf(id), 5, reason: '7 counted − 2 sold after the count');
    expect(await inv.stockOf(sugar), 4);
    final adj = await (db.select(db.stockMovements)..where((m) => m.kind.equals('count'))).get();
    expect(adj.single.qty, -3);
    expect(adj.single.refId, c);
    expect(await inv.openCount(), isNull);
    await expectLater(inv.commitCount(c), throwsA(isA<CountAlreadyClosedException>()));
    expect(ops.where((o) => o.$2 == OpKind.countCommit).single.$1, c,
        reason: 'the count id is the change id');

    final history = await inv.counts(period: Period.days(algiersToday(), algiersToday()));
    expect(history.single.status, 'committed');
    expect((await inv.countLines(c)).firstWhere((l) => l.line.productId == id).line.adjustmentQty,
        -3);
  });

  test('database of the previous version (2) keeps its data and gets archive and counts',
      () async {
    final dir = await Directory.systemTemp.createTemp('mlk_mig3');
    addTearDown(() => dir.delete(recursive: true));
    final f = File('${dir.path}/v2.sqlite');
    var old = AppDatabase(NativeDatabase(f));
    final p = await CatalogService(old).saveProduct(const ProductInput(nameAr: 'قديم'));
    for (final t in ['sync_ops', 'applied_ops', 'inventory_count_lines', 'inventory_counts']) {
      await old.customStatement('DROP TABLE $t');
    }
    await old.customStatement('ALTER TABLE products DROP COLUMN archived');
    await old.customStatement('PRAGMA user_version = 2');
    await old.close();

    old = AppDatabase(NativeDatabase(f));
    addTearDown(old.close);
    final v = await CatalogService(old).productView(p);
    expect(v.product.nameAr, 'قديم');
    expect(v.product.archived, isFalse);
    expect(await old.select(old.syncOps).get(), isEmpty);
    expect(await InventoryService(old).startCount(), isNotEmpty);
  });
}

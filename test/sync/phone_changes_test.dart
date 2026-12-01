// Phone changes reaching the computer: names, barcodes, archive, conflicts
// when the same field changed on both, period sync with dependencies.
import 'package:drift/drift.dart' show driftRuntimeOptions, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/domain/periods.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';
import 'package:mlk_sync_store/sync/hub_identity.dart';
import 'package:mlk_sync_store/sync/protocol.dart';
import 'package:mlk_sync_store/sync/sync_client.dart';
import 'package:mlk_sync_store/sync/sync_server.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';

import 'lan_cable.dart';

late HubIdentity identity;

class Shop {
  Shop(this.hubDb, this.hub, this.cable, this.phoneDb, this.phone, this.client);
  final AppDatabase hubDb, phoneDb;
  final SyncServer hub;
  final LanCable cable;
  final Services phone;
  final SyncClient client;
  CatalogService get hubCatalog => CatalogService(hubDb);

  Future<void> close() async {
    client.dispose();
    await cable.unplug();
    await hub.stop();
    await hubDb.close();
    await phoneDb.close();
  }
}

/// Computer with «سكر» (5 units), phone linked and synced.
Future<(Shop, String)> linkedShop() async {
  final hubDb = AppDatabase(NativeDatabase.memory());
  final sugar = await CatalogService(hubDb).saveProduct(const ProductInput(
      nameAr: 'سكر', nameFr: 'Sucre', barcodes: ['111'], tierPrices: {PriceTier.retail: 10000}));
  await InventoryHelper.put(hubDb, sugar, 5);
  final hub = SyncServer(hubDb, port: 0, identity: identity, discovery: false);
  await hub.start();
  final cable = LanCable(hub.boundPort);
  await cable.plug();
  final phoneDb = AppDatabase(NativeDatabase.memory());
  final client = SyncClient(phoneDb, useDiscovery: false);
  final qr = await hub.pairingInfo(hosts: ['127.0.0.1']);
  final st = await client.pair(PairingInfo2.of(qr, cable.port!));
  expect(st.state, LinkState.connected);
  return (Shop(hubDb, hub, cable, phoneDb, Services(phoneDb, client: client), client), sugar);
}

abstract final class InventoryHelper {
  static Future<void> put(AppDatabase db, String productId, int qty) =>
      db.into(db.stockMovements).insert(
          StockMovementsCompanion.insert(productId: productId, qty: qty, kind: 'adjust'));
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUpAll(() async => identity = await HubIdentity.create());

  test('name, barcode and archive changed on the phone reach the computer', () async {
    final (shop, sugar) = await linkedShop();
    final v = await shop.phone.catalog.productView(sugar);
    await shop.phone.inventory.updateProduct(ProductInput(
        id: sugar,
        nameAr: 'سكر أبيض',
        nameFr: v.product.nameFr,
        barcodes: const ['00222'],
        tierPrices: v.tierPrices));
    await shop.phone.inventory.setArchived(sugar, true);
    final s = await shop.client.syncNow();
    expect(s.allSynced, isTrue);

    final p = (await shop.hubCatalog.productView(sugar)).product;
    expect(p.nameAr, 'سكر أبيض');
    expect(p.archived, isTrue);
    expect(await shop.hubCatalog.barcodesOf(sugar), ['00222'], reason: 'leading zeros kept');
    expect(await shop.hubCatalog.searchProducts('سكر'), isEmpty, reason: 'archived: not for sale');
    expect(await shop.hubCatalog.stockOf(sugar), 5, reason: 'archiving keeps the stock');
    // Phone still shows its own values after the computer's copy.
    expect((await shop.phone.catalog.productView(sugar)).product.nameAr, 'سكر أبيض');
    await shop.close();
  });

  test('same name changed on both while apart: conflict shown, nothing replaced until chosen',
      () async {
    for (final keepPhone in [true, false]) {
      final (shop, sugar) = await linkedShop();
      await shop.cable.unplug();
      final v = await shop.phone.catalog.productView(sugar);
      await shop.phone.inventory.updateProduct(ProductInput(
          id: sugar, nameAr: 'سكر الهاتف', nameFr: 'Sucre', barcodes: v.barcodes,
          tierPrices: v.tierPrices));
      await (shop.hubDb.update(shop.hubDb.products)..where((p) => p.id.equals(sugar)))
          .write(const ProductsCompanion(nameAr: Value('سكر الحاسوب')));
      await shop.cable.plug();

      final s = await shop.client.syncNow();
      expect(s.conflicts, 1);
      final c = (await shop.phone.sync.conflicts()).single;
      expect(c.fields['nameAr']!.phone, 'سكر الهاتف');
      expect(c.fields['nameAr']!.computer, 'سكر الحاسوب');
      expect((await shop.hubCatalog.productView(sugar)).product.nameAr, 'سكر الحاسوب',
          reason: 'not replaced before the owner chooses');

      await shop.phone.sync.resolveConflict(c.opId, keepPhone: keepPhone);
      final after = await shop.client.syncNow();
      expect(after.conflicts, 0);
      expect(after.allSynced, isTrue);
      final want = keepPhone ? 'سكر الهاتف' : 'سكر الحاسوب';
      expect((await shop.hubCatalog.productView(sugar)).product.nameAr, want);
      expect((await shop.phone.catalog.productView(sugar)).product.nameAr, want);
      await shop.close();
    }
  });

  test('period sync: only the period (with the product it needs), the rest waits; '
      'running it again changes nothing', () async {
    final (shop, _) = await linkedShop();
    await shop.cable.unplug();
    final inv = shop.phone.inventory;
    // Product created on the phone two days ago (outside the period).
    final tea = await inv.createProduct(
        const ProductInput(nameAr: 'شاي', tierPrices: {PriceTier.retail: 5000}));
    final twoDaysAgo = DateTime.now().subtract(const Duration(days: 2));
    await (shop.phoneDb.update(shop.phoneDb.syncOps)..where((o) => o.productId.equals(tea)))
        .write(SyncOpsCompanion(at: Value(twoDaysAgo)));
    await inv.moveStock(tea, 4, at: twoDaysAgo); // outside the period
    await inv.moveStock(tea, 6); // today
    await shop.phone.sales.recordSale(
        lines: [SaleLineInput(tea, 1, 5000)],
        payment: Payment.cash(5000),
        allowBelowCost: true); // today
    expect(await inv.stockOf(tea), 9);

    final today = algiersToday();
    final period = Period.days(today, today);
    expect(await shop.phone.sync.pendingInPeriod(period), 2, reason: 'today: 1 move + 1 sale');
    await shop.cable.plug();

    for (var i = 0; i < 2; i++) {
      final r = await shop.client.syncPeriod(period);
      expect(r.problem, isNull);
      // Today's move and sale + the new product they need; the second run
      // sends them again and the computer recognises them.
      expect(r.selected, 3);
      expect(r.confirmed, 3);
      expect(r.leftInPeriod, 0);
      expect(r.leftTotal, 1, reason: 'the old stock-in still waits');
      expect(await shop.hubDb.customSelect('SELECT count(*) AS n FROM sales').getSingle()
          .then((x) => x.read<int>('n')), 1);
      expect(await shop.hubCatalog.stockOf(tea), 5, reason: '6 in − 1 sold');
      expect(await inv.stockOf(tea), 9, reason: 'phone: computer + its waiting 4');
      final moves = await shop.hubDb
          .customSelect("SELECT count(*) AS n FROM stock_movements WHERE product_id = '$tea'")
          .getSingle();
      expect(moves.read<int>('n'), 2);
    }

    // Normal sync sends the rest.
    final s = await shop.client.syncNow();
    expect(s.allSynced, isTrue);
    expect(await shop.hubCatalog.stockOf(tea), 9);
    expect(await inv.stockOf(tea), 9);
    await shop.close();
  });
}

/// The QR info pointing at the test cable's port.
abstract final class PairingInfo2 {
  static PairingInfo of(PairingInfo qr, int port) => PairingInfo(
      hosts: qr.hosts, port: port, code: qr.code, fingerprint: qr.fingerprint);
}

// «زيت» from start to end between the shop computer and a linked phone:
// 10 on the computer → the phone takes 2 out → 8 on both → syncing again
// (also after a lost confirmation and «sync a period») keeps 8 → physical
// count of 7 approved on the phone while it is off the network, app
// restarted → 7 on both. Product changes made on the phone (add, barcode
// typed in Arabic digits, archive) reach the computer by themselves.
//
// Real SyncServer / SyncClient, real HTTPS, real SQLite files.
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/period.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/inventory_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
import 'package:mlk_sync_store/sync/hub_identity.dart';
import 'package:mlk_sync_store/sync/protocol.dart';
import 'package:mlk_sync_store/sync/sync_client.dart';
import 'package:mlk_sync_store/sync/sync_server.dart';
import 'package:mlk_sync_store/sync/sync_store.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';

import 'lan_cable.dart';

Future<int> one(AppDatabase db, String sql) async =>
    (await db.customSelect(sql).getSingle()).read<int>('n');

/// Waits until [ok] is true (the phone syncs by itself, no button).
Future<void> waitUntil(Future<bool> Function() ok, String what,
    {Duration max = const Duration(seconds: 20)}) async {
  final end = DateTime.now().add(max);
  while (!await ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting for: $what');
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test(
      '«زيت» 10 → out 2 → 8 on both → resync stays 8 → count 7 offline → 7 on both',
      () async {
    final dir = await Directory.systemTemp.createTemp('mlk_oil_inventory');
    final hubFile = File('${dir.path}/computer.sqlite');
    final phoneFile = File('${dir.path}/phone.sqlite');

    // ---- Computer: «زيت», 10 units bought.
    final hubDb = AppDatabase(NativeDatabase(hubFile));
    final hubCatalog = CatalogService(hubDb);
    final hubInv = InventoryService(hubDb);
    final oil = await hubCatalog.saveProduct(const ProductInput(
        nameAr: 'زيت',
        barcodes: ['6130000000011'],
        tierPrices: {PriceTier.retail: 18000}));
    final sup = await hubCatalog.addSupplier(name: 'مورد الزيت');
    await PurchaseService(hubDb)
        .recordPurchase(supplierId: sup, lines: [PurchaseLineInput(oil, 10, 12000)]);
    final hub = SyncServer(hubDb, port: 0, identity: await HubIdentity.create(), discovery: false);
    await hub.start();
    final cable = LanCable(hub.boundPort);
    await cable.plug();

    // ---- Phone linked to the computer.
    var phoneDb = AppDatabase(NativeDatabase(phoneFile));
    SyncClient newClient(AppDatabase db) => SyncClient(db,
        interval: const Duration(milliseconds: 300),
        useDiscovery: false,
        deviceName: 'Samsung M36');
    var client = newClient(phoneDb);
    var phone = Services(phoneDb, client: client);
    final qr = await hub.pairingInfo(hosts: ['127.0.0.1']);
    final paired = await client.pair(PairingInfo(
        hosts: qr.hosts, port: cable.port!, code: qr.code, fingerprint: qr.fingerprint));
    expect(paired.state, LinkState.connected);
    expect(await phone.inventory.stockOf(oil), 10);
    expect(await hubInv.stockOf(oil), 10);
    expect(phone.sendsChangesToComputer, isTrue);

    Future<int> phonePending() async => phone.sync.pendingCount();

    // ---- Product added on the phone (barcode typed with Arabic digits),
    //      then archived: the computer gets both, nothing pressed.
    final sugar = await phone.catalog.saveProduct(const ProductInput(
        nameAr: 'سكر', barcodes: ['٦١٣٠٠٠٠٠٠٠٠٢٨'], tierPrices: {PriceTier.retail: 12000}));
    await phone.catalog.setArchived(sugar, true);
    await waitUntil(() async {
      final p = await (hubDb.select(hubDb.products)..where((x) => x.id.equals(sugar)))
          .getSingleOrNull();
      return p != null && p.archived && await phonePending() == 0;
    }, 'sugar archived on the computer');
    expect((await hubCatalog.findByBarcode('6130000000028'))!.product.nameAr, 'سكر');
    expect((await hubCatalog.searchProducts('سكر')), isEmpty, reason: 'archived');

    // ---- Phone takes 2 «زيت» out → 8 on the phone, then on the computer.
    final out = await phone.inventory.adjustStock(oil, -2);
    expect(await phone.inventory.stockOf(oil), 8);
    await waitUntil(() async => await hubInv.stockOf(oil) == 8 && await phonePending() == 0,
        'computer at 8');
    expect(await phone.inventory.stockOf(oil), 8);

    Future<void> checkOut(AppDatabase db) async {
      final moves =
          await (db.select(db.stockMovements)..where((m) => m.refId.equals(out.opId))).get();
      expect(moves.fold<int>(0, (a, m) => a + m.qty), -2, reason: 'the out is there once');
    }

    // ---- Sync again: still 8.
    for (var i = 0; i < 2; i++) {
      final s = await client.syncNow();
      expect(s.allSynced, isTrue);
      expect(await phone.inventory.stockOf(oil), 8);
      expect(await hubInv.stockOf(oil), 8);
    }

    // ---- «Sync a period» with the computer's answer lost on the way:
    //      everything of the period is sent again, the computer keeps one copy.
    hub.dropAcksAfterSave = 1;
    final again = await client.syncPeriod(Period.monthOf(DateTime.now()));
    expect(again.requeued, greaterThanOrEqualTo(2), reason: 'sugar + the out');
    expect(hub.dropAcksAfterSave, 0, reason: 'the computer really cut the answer');
    expect(again.status.pending, greaterThan(0), reason: 'kept until confirmed');
    expect(await phone.inventory.stockOf(oil), 8);
    final s2 = await client.syncNow(); // next round: resent, answered «duplicate»
    expect(s2.allSynced, isTrue);
    expect(await phonePending(), 0);
    expect(await phone.inventory.stockOf(oil), 8);
    expect(await hubInv.stockOf(oil), 8);
    await checkOut(hubDb);
    expect(await one(hubDb, "SELECT count(*) AS n FROM applied_ops WHERE id = '${out.opId}'"), 1);

    // ---- Off the shop network: physical count of 7 on the phone.
    await cable.unplug();
    final count = await phone.inventory.recordCount(oil, 7);
    expect(count.delta, -1);
    expect(await phone.inventory.stockOf(oil), 7);
    var s = await client.syncNow();
    expect(s.state, LinkState.offline);
    expect(s.pending, 1);
    expect(await hubInv.stockOf(oil), 8, reason: 'the computer does not have it yet');

    // ---- Phone app closed and opened again: the count is still waiting.
    client.dispose();
    await phoneDb.close();
    phoneDb = AppDatabase(NativeDatabase(phoneFile));
    client = newClient(phoneDb);
    phone = Services(phoneDb, client: client);
    await client.refresh();
    expect(client.status.value.pending, 1);
    final waiting = await phone.sync.pendingOpPayloads(OpKinds.stock);
    expect(waiting.single['id'], count.opId);
    expect(await phone.inventory.stockOf(oil), 7);

    // ---- Back on the network: sent by the phone's timer.
    await cable.plug();
    await client.start();
    await waitUntil(() async => await hubInv.stockOf(oil) == 7 && await phonePending() == 0,
        'computer at 7');
    client.dispose();
    for (var i = 0; i < 2; i++) {
      s = await client.syncNow();
      expect(s.allSynced, isTrue);
      expect(await phone.inventory.stockOf(oil), 7, reason: 'phone 7 after sync #$i');
      expect(await hubInv.stockOf(oil), 7, reason: 'computer 7 after sync #$i');
    }
    await checkOut(hubDb);
    final hubCount = (await hubInv.countsOf(oil)).single;
    expect(hubCount.id, count.opId);
    expect(hubCount.expectedQty, 8);
    expect(hubCount.countedQty, 7);
    expect(hubCount.deltaQty, -1);
    expect(hubCount.deviceId, isNot('local'), reason: 'made on the phone');

    // ---- Inventory of the period, on the computer and seen from the phone.
    final now = DateTime.now();
    final period = Period.days(now.subtract(const Duration(days: 1)), now.add(const Duration(days: 1)));
    final onHub = (await hubInv.report(period)).line(oil)!;
    expect([onHub.opening, onHub.purchased, onHub.sold, onHub.adjusted, onHub.counted, onHub.closing],
        [0, 10, 0, -2, -1, 7]);
    expect(onHub.lastCountQty, 7);
    final fromPhone = (await client.fetchInventory(period)).line(oil)!;
    expect(fromPhone.closing, 7);
    expect(fromPhone.counted, -1);
    expect(fromPhone.adjusted, -2);

    await cable.unplug();
    await hub.stop();
    await hubDb.close();
    await phoneDb.close();
    await dir.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 2)));
}

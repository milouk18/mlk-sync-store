// Acceptance scenario «زيت», phone (Samsung) ⇄ shop computer, real HTTPS,
// real SQLite files (both apps can be closed and opened again):
//
// 1. On the phone: new product «زيت», 10 units in → on the computer by
//    itself (no «مزامنة الآن»), its open product list updated.
// 2. Network cut; 2 units out on the phone; phone restarted.
// 3. Network back (and the first confirmation lost): 8 on both, ONE
//    stock-out movement.
// 4. «مزامنة فترة» of the same day, twice: still 8, same movements.
// 5. Physical count of 7 approved: 7 on both, ONE adjustment of −1.
import 'dart:io';

import 'package:drift/drift.dart' show BooleanExpressionOperators, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/periods.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/sync/hub_identity.dart';
import 'package:mlk_sync_store/sync/protocol.dart';
import 'package:mlk_sync_store/sync/sync_client.dart';
import 'package:mlk_sync_store/sync/sync_server.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';

import 'lan_cable.dart';

Future<int> one(AppDatabase db, String sql) async =>
    (await db.customSelect(sql).getSingle()).read<int>('n');

Future<void> until(Future<bool> Function() ok, String what,
    {Duration timeout = const Duration(seconds: 25)}) async {
  final end = DateTime.now().add(timeout);
  while (!await ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting: $what');
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('«زيت»: 10 in on the phone → computer by itself; −2 offline + restart → 8 on both '
      'with one stock-out; period sync twice keeps 8; count of 7 → 7 with one −1 adjustment',
      () async {
    final dir = await Directory.systemTemp.createTemp('mlk_oil');
    final hubFile = File('${dir.path}/computer.sqlite');
    final phoneFile = File('${dir.path}/phone.sqlite');

    // ---- Computer: empty shop, link service on.
    final hubDb = AppDatabase(NativeDatabase(hubFile));
    final hub =
        SyncServer(hubDb, port: 0, identity: await HubIdentity.create(), discovery: false);
    await hub.start();
    final cable = LanCable(hub.boundPort);
    await cable.plug();
    final hubCatalog = CatalogService(hubDb);

    // The computer's open product list: a live query, never refreshed by hand.
    final seenOnComputer = <String>[];
    final live = hubDb.select(hubDb.products).watch().listen(
        (rows) => seenOnComputer
          ..clear()
          ..addAll(rows.map((p) => p.nameAr)));

    // ---- Phone: link (QR) with an automatic sync timer.
    var phoneDb = AppDatabase(NativeDatabase(phoneFile));
    var phone = Services(phoneDb);
    SyncClient newClient(AppDatabase db) => SyncClient(db,
        interval: const Duration(milliseconds: 300),
        useDiscovery: false,
        deviceName: 'Samsung M36');
    var client = newClient(phoneDb);
    final qr = await hub.pairingInfo(hosts: ['127.0.0.1']);
    expect(
        (await client.pair(PairingInfo(
                hosts: qr.hosts, port: cable.port!, code: qr.code, fingerprint: qr.fingerprint)))
            .state,
        LinkState.connected);
    await client.start();

    // ---- 1. «زيت» created on the phone, 10 units in.
    final oil = await phone.inventory.createProduct(const ProductInput(
        nameAr: 'زيت',
        nameFr: 'Huile',
        barcodes: ['0613000000017'],
        tierPrices: {PriceTier.retail: 18000}));
    await phone.inventory.moveStock(oil, 10);
    expect(await phone.inventory.stockOf(oil), 10);

    await until(() async => await hubCatalog.stockOf(oil) == 10, 'computer stock 10');
    await until(() async => seenOnComputer.contains('زيت'), 'computer list shows «زيت»');
    expect((await hubCatalog.findByBarcode('0613000000017'))!.product.id, oil,
        reason: 'barcode kept as text with its leading zero');
    // Confirmed in the phone's database (the status alone may be from an
    // earlier round).
    await until(() async => await phone.sync.pendingCount() == 0, 'phone: all confirmed');
    expect(await phone.inventory.stockOf(oil), 10);

    // ---- 2. Network cut, 2 out, phone app restarted.
    await cable.unplug();
    await phone.inventory.moveStock(oil, -2);
    expect(await phone.inventory.stockOf(oil), 8, reason: 'product stays, stock 8');
    final s = await client.syncNow();
    client.dispose();
    await client.syncNow(); // waits for any round the timer started
    expect(s.state, LinkState.offline);
    expect(s.pending, 1, reason: '«بانتظار المزامنة»');
    expect(await phone.sync.pendingProductIds(), {oil});
    expect(await hubCatalog.stockOf(oil), 10);

    await phoneDb.close();
    phoneDb = AppDatabase(NativeDatabase(phoneFile));
    phone = Services(phoneDb);
    client = newClient(phoneDb);
    await client.refresh();
    expect(client.status.value.pending, 1, reason: 'still waiting after the restart');
    expect(await phone.inventory.stockOf(oil), 8);

    // ---- 3. Network back; the computer saves but its answer is lost once.
    hub.dropAcksAfterSave = 1;
    await cable.plug();
    await client.start(); // automatic: timer only, no button
    await until(() async => await phone.sync.pendingCount() == 0 && client.status.value.allSynced,
        'phone: stock-out confirmed');
    expect(hub.dropAcksAfterSave, 0, reason: 'the confirmation really was lost once');

    Future<void> checkBoth(int stock, {required int outs, int counts = 0}) async {
      expect(await hubCatalog.stockOf(oil), stock, reason: 'computer');
      expect(await phone.inventory.stockOf(oil), stock, reason: 'phone');
      expect(
          await one(hubDb,
              "SELECT count(*) AS n FROM stock_movements WHERE product_id = '$oil' AND kind = 'manual_out'"),
          outs,
          reason: 'stock-out movements on the computer');
      expect(
          await one(hubDb,
              "SELECT count(*) AS n FROM stock_movements WHERE product_id = '$oil' AND kind = 'manual_in'"),
          1);
      expect(
          await one(hubDb,
              "SELECT count(*) AS n FROM stock_movements WHERE product_id = '$oil' AND kind = 'count'"),
          counts);
      expect(await one(hubDb, "SELECT count(*) AS n FROM products WHERE name_ar = 'زيت'"), 1);
    }

    await until(() async => await phone.inventory.stockOf(oil) == 8 &&
        await hubCatalog.stockOf(oil) == 8, 'both 8');
    await checkBoth(8, outs: 1);
    final outMove = await (hubDb.select(hubDb.stockMovements)
          ..where((m) => m.productId.equals(oil) & m.kind.equals('manual_out')))
        .getSingle();
    expect(outMove.qty, -2);
    expect(outMove.deviceId, isNot('local'), reason: 'traced to the phone');

    // ---- 4. Same period synced again, twice.
    client.dispose(); // no timer: only the period sync talks to the computer
    final today = algiersToday();
    final movesBefore = await one(hubDb, 'SELECT count(*) AS n FROM stock_movements');
    for (var i = 0; i < 2; i++) {
      final r = await client.syncPeriod(Period.days(today, today));
      expect(r.problem, isNull);
      expect(r.leftInPeriod, 0);
      expect(r.leftTotal, 0);
      await checkBoth(8, outs: 1);
      expect(await one(hubDb, 'SELECT count(*) AS n FROM stock_movements'), movesBefore);
    }

    // ---- 5. Physical count on the phone: 7 counted, approved.
    final count = await phone.inventory.startCount();
    await phone.inventory.setCounted(count, oil, 7);
    final line = (await phone.inventory.countLines(count)).single;
    expect(line.line.theoreticalQty, 8);
    expect(line.difference, -1, reason: 'difference shown before approving');
    await phone.inventory.commitCount(count);
    expect(await phone.inventory.stockOf(oil), 7);
    await client.syncNow();
    await checkBoth(7, outs: 1, counts: 1);
    final adj = await (hubDb.select(hubDb.stockMovements)
          ..where((m) => m.productId.equals(oil) & m.kind.equals('count')))
        .getSingle();
    expect(adj.qty, -1);
    expect(adj.refId, count, reason: 'adjustment traced to the count');
    expect(
        (await (hubDb.select(hubDb.inventoryCounts)..where((c) => c.id.equals(count)))
                .getSingle())
            .status,
        'committed',
        reason: 'count history on the computer');
    // Sending the count again changes nothing.
    await client.syncNow();
    await checkBoth(7, outs: 1, counts: 1);

    // Period report on the computer for today: 0 → in 10, out 3 → 7.
    final report = await phone.inventory.periodReport(Period.days(today, today));
    expect(report.singleWhere((x) => x.productId == oil).closing, 7);
    final hubReport = await client.remoteStockReport(Period.days(today, today));
    final r = hubReport.singleWhere((x) => x.productId == oil);
    expect((r.opening, r.inQty, r.outQty, r.closing), (0, 10, 3, 7));

    await live.cancel();
    await cable.unplug();
    await hub.stop();
    await hubDb.close();
    await phoneDb.close();
    await dir.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 3)));
}

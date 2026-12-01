// A real sale made on the phone and a physical count typed on the shop
// computer (Windows), with the phone's invoice reaching the computer only
// AFTER the counted quantity was entered.
//
// Each case prints one `RESULT` line with what really happened, then checks
// what the shop owner expects.
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';
import 'package:mlk_sync_store/sync/hub_identity.dart';
import 'package:mlk_sync_store/sync/protocol.dart';
import 'package:mlk_sync_store/sync/sync_client.dart';
import 'package:mlk_sync_store/sync/sync_server.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';

import 'lan_cable.dart';

Future<int> one(AppDatabase db, String sql) async =>
    (await db.customSelect(sql).getSingle()).read<int>('n');

/// Dates are stored to the second: steps of a case are this far apart so
/// «before» and «after» stay clear.
const gap = Duration(milliseconds: 3500);

/// Computer + phone linked over a local "cable", «زيت» 10 on both.
class Shop {
  Shop._(this.dir, this.hubDb, this.hub, this.cable, this.phoneDb, this.client, this.oil);

  final Directory dir;
  AppDatabase hubDb;
  SyncServer hub;
  final LanCable cable;
  final AppDatabase phoneDb;
  final SyncClient client;
  final String oil;

  late final phone = Services(phoneDb);
  Services get computer => Services(hubDb, hub: hub);

  static Future<Shop> open({Duration phoneClockShift = Duration.zero}) async {
    final dir = await Directory.systemTemp.createTemp('mlk_count_order');
    final hubDb = AppDatabase(NativeDatabase(File('${dir.path}/computer.sqlite')));
    // Small windows so the test runs in seconds (the app uses minutes).
    await hubDb.writeSetting('inventory.countWindowSec', '1');
    await hubDb.writeSetting('inventory.clockMarginSec', '1');
    final cat = CatalogService(hubDb);
    final oil = await cat.saveProduct(
        const ProductInput(nameAr: 'زيت', tierPrices: {PriceTier.retail: 18000}));
    final sup = await cat.addSupplier(name: 'مورد');
    await PurchaseService(hubDb).recordPurchase(
        supplierId: sup,
        lines: [PurchaseLineInput(oil, 10, 12000)],
        at: DateTime.now().subtract(const Duration(hours: 3)));
    final hub = SyncServer(hubDb, port: 0, identity: await HubIdentity.create(), discovery: false);
    await hub.start();
    final cable = LanCable(hub.boundPort);
    await cable.plug();
    final phoneDb = AppDatabase(NativeDatabase(File('${dir.path}/phone.sqlite')));
    final client = SyncClient(phoneDb, useDiscovery: false, deviceName: 'Samsung M36');
    final qr = await hub.pairingInfo(hosts: ['127.0.0.1']);
    final s = await client.pair(PairingInfo(
        hosts: qr.hosts, port: cable.port!, code: qr.code, fingerprint: qr.fingerprint));
    expect(s.state, LinkState.connected);
    final shop = Shop._(dir, hubDb, hub, cable, phoneDb, client, oil);
    shop.phoneClockShift = phoneClockShift;
    expect(await shop.phone.inventory.stockOf(oil), 10);
    return shop;
  }

  Duration phoneClockShift = Duration.zero;
  DateTime phoneNow() => DateTime.now().add(phoneClockShift);

  /// Phone sells 2 (handed to the customer now), while off the network.
  Future<String> phoneSells2() async => (await phone.sales.recordSale(
          lines: [SaleLineInput(oil, 2, 18000)],
          payment: Payment.cash(36000),
          allowBelowCost: true,
          at: phoneNow()))
      .saleId;

  Future<void> sync({int times = 2}) async {
    for (var i = 0; i < times; i++) {
      await client.syncNow();
    }
  }

  Future<Map<String, Object?>> result() async {
    final counts = await computer.inventory.countsOf(oil);
    return {
      'hub': await computer.inventory.stockOf(oil),
      'phone': await phone.inventory.stockOf(oil),
      'invoicesHub': await one(hubDb, 'SELECT count(*) AS n FROM sales'),
      'invoicesPhone': await one(phoneDb, 'SELECT count(*) AS n FROM sales'),
      'countDiff': counts.isEmpty ? null : counts.first.deltaQty,
      'pending': client.status.value.pending,
    };
  }

  Future<void> close() async {
    client.dispose();
    await cable.unplug();
    await hub.stop();
    await hubDb.close();
    await phoneDb.close();
    await dir.delete(recursive: true);
  }
}

void report(String name, Map<String, Object?> r) =>
    // ignore: avoid_print
    print('RESULT $name: ${r.entries.map((e) => '${e.key}=${e.value}').join(' ')}');

void expectShop(Map<String, Object?> r, {required int stock, required int diff}) {
  expect(r['hub'], stock, reason: 'stock on the computer');
  expect(r['phone'], stock, reason: 'stock on the phone');
  expect(r['invoicesHub'], 1, reason: 'one invoice on the computer');
  expect(r['invoicesPhone'], 1, reason: 'one invoice on the phone');
  expect(r['countDiff'], diff, reason: 'count difference');
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  const t = Timeout(Duration(minutes: 2));

  test('case 1: sold 2 before the count, counted 8 → 8, one invoice, difference 0', () async {
    final shop = await Shop.open();
    await shop.cable.unplug();
    await shop.phoneSells2();
    await Future<void>.delayed(gap);
    await shop.computer.inventory.recordCount(shop.oil, 8);
    await Future<void>.delayed(gap);
    await shop.cable.plug();
    await shop.sync();
    final r = await shop.result();
    report('case1', r);
    await shop.close();
    expectShop(r, stock: 8, diff: 0);
  }, timeout: t);

  test('case 2: counted 10 first, then sold 2 → 8, one invoice, difference 0', () async {
    final shop = await Shop.open();
    await shop.cable.unplug();
    await shop.computer.inventory.recordCount(shop.oil, 10);
    await Future<void>.delayed(gap);
    await shop.phoneSells2();
    await Future<void>.delayed(gap);
    await shop.cable.plug();
    await shop.sync();
    final r = await shop.result();
    report('case2', r);
    await shop.close();
    expectShop(r, stock: 8, diff: 0);
  }, timeout: t);

  test('case 3: sold 2 before the count, counted 7 → 7, one invoice, 1 missing', () async {
    final shop = await Shop.open();
    await shop.cable.unplug();
    await shop.phoneSells2();
    await Future<void>.delayed(gap);
    await shop.computer.inventory.recordCount(shop.oil, 7);
    await Future<void>.delayed(gap);
    await shop.cable.plug();
    await shop.sync();
    final r = await shop.result();
    report('case3', r);
    await shop.close();
    expectShop(r, stock: 7, diff: -1);
  }, timeout: t);

  test('phone clock 2 h ahead: case 1 still gives 8, difference 0', () async {
    final shop = await Shop.open(phoneClockShift: const Duration(hours: 2));
    await shop.cable.unplug();
    await shop.phoneSells2();
    await Future<void>.delayed(gap);
    await shop.computer.inventory.recordCount(shop.oil, 8);
    await Future<void>.delayed(gap);
    await shop.cable.plug();
    await shop.sync();
    final r = await shop.result();
    report('clockAhead2h_case1', r);
    await shop.close();
    expectShop(r, stock: 8, diff: 0);
  }, timeout: t);

  test('phone clock 2 h behind: case 2 still gives 8, difference 0', () async {
    final shop = await Shop.open(phoneClockShift: const Duration(hours: -2));
    await shop.cable.unplug();
    await shop.computer.inventory.recordCount(shop.oil, 10);
    await Future<void>.delayed(gap);
    await shop.phoneSells2();
    await Future<void>.delayed(gap);
    await shop.cable.plug();
    await shop.sync();
    final r = await shop.result();
    report('clockBehind2h_case2', r);
    await shop.close();
    expectShop(r, stock: 8, diff: 0);
  }, timeout: t);
}

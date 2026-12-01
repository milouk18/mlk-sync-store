// A real sale made on the phone and a physical count typed on the shop
// computer (Windows), with the phone's invoice reaching the computer only
// AFTER the counted quantity was entered.
//
// Each case prints one `RESULT` line with what really happened, then checks
// what the shop owner expects. Before the fix (commit a976666, CI run
// 46611574041) the results were:
//   case1: 6 on both, count difference −2   (expected 8, 0)
//   case2: 8 on both, difference 0           (ok)
//   case3: 5 on both, difference −3          (expected 7, −1)
//   phone clock +2 h, case 1: 6, −2          (expected 8, 0)
//   phone clock −2 h, case 2: 8, 0           (ok)
// always one invoice on each device.
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/inventory_service.dart';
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
  Shop._(this.dir, this.phoneClockShift);

  final Directory dir;
  final Duration phoneClockShift;
  late AppDatabase hubDb;
  late SyncServer hub;
  late int hubPort;
  late LanCable cable;
  late AppDatabase phoneDb;
  late SyncClient client;
  late String oil;

  Services get phone => Services(phoneDb);
  Services get computer => Services(hubDb, hub: hub);

  File get _hubFile => File('${dir.path}/computer.sqlite');
  File get _phoneFile => File('${dir.path}/phone.sqlite');

  /// The phone's clock (wrong by [phoneClockShift]).
  DateTime phoneNow() => DateTime.now().add(phoneClockShift);

  SyncClient _newClient() => SyncClient(phoneDb,
      useDiscovery: false, deviceName: 'Samsung M36', clock: phoneNow);

  static Future<Shop> open({Duration phoneClockShift = Duration.zero}) async {
    final shop = Shop._(await Directory.systemTemp.createTemp('mlk_count_order'), phoneClockShift);
    final hubDb = shop.hubDb = AppDatabase(NativeDatabase(shop._hubFile));
    // Small windows so the test runs in seconds (the app uses minutes).
    await hubDb.writeSetting(CountSettings.windowKey, '1');
    await hubDb.writeSetting(CountSettings.marginKey, '1');
    final cat = CatalogService(hubDb);
    shop.oil = await cat.saveProduct(
        const ProductInput(nameAr: 'زيت', tierPrices: {PriceTier.retail: 18000}));
    final sup = await cat.addSupplier(name: 'مورد');
    await PurchaseService(hubDb).recordPurchase(
        supplierId: sup,
        lines: [PurchaseLineInput(shop.oil, 10, 12000)],
        at: DateTime.now().subtract(const Duration(hours: 3)));
    shop.hub = SyncServer(hubDb, port: 0, identity: await HubIdentity.create(), discovery: false);
    await shop.hub.start();
    shop.hubPort = shop.hub.boundPort;
    shop.cable = LanCable(shop.hubPort);
    await shop.cable.plug();
    shop.phoneDb = AppDatabase(NativeDatabase(shop._phoneFile));
    shop.client = shop._newClient();
    final qr = await shop.hub.pairingInfo(hosts: ['127.0.0.1']);
    final s = await shop.client.pair(PairingInfo(
        hosts: qr.hosts, port: shop.cable.port!, code: qr.code, fingerprint: qr.fingerprint));
    expect(s.state, LinkState.connected);
    expect(await shop.phone.inventory.stockOf(shop.oil), 10);
    return shop;
  }

  /// Phone sells 2 (handed to the customer now), while off the network.
  Future<String> phoneSells2() async => (await phone.sales.recordSale(
          lines: [SaleLineInput(oil, 2, 18000)],
          payment: Payment.cash(36000),
          allowBelowCost: true,
          at: phoneNow()))
      .saleId;

  /// Count typed on the computer while the phone is off the network: kept
  /// as a draft that waits for the phone.
  Future<StockChange> countOnComputer(int qty) async {
    final c = await computer.inventory.recordCount(oil, qty);
    expect(c.status, CountStatus.waiting, reason: 'the phone may still hold sales');
    expect(c.waitingFor, ['Samsung M36']);
    expect(await computer.inventory.stockOf(oil), 10 - await _hubSold(),
        reason: 'a draft does not change the stock');
    return c;
  }

  Future<int> _hubSold() async =>
      -(await one(hubDb, "SELECT coalesce(sum(qty), 0) AS n FROM stock_movements WHERE kind = 'sale'"));

  Future<void> sync({int times = 2}) async {
    for (var i = 0; i < times; i++) {
      await client.syncNow();
    }
  }

  Future<void> restartComputer() async {
    await hub.stop();
    await hubDb.close();
    hubDb = AppDatabase(NativeDatabase(_hubFile));
    hub = SyncServer(hubDb, port: hubPort, discovery: false); // identity from its database
    await hub.start();
  }

  Future<void> restartPhone() async {
    client.dispose();
    await phoneDb.close();
    phoneDb = AppDatabase(NativeDatabase(_phoneFile));
    client = _newClient();
    await client.refresh();
  }

  Future<Map<String, Object?>> result() async {
    final counts = await computer.inventory.countsOf(oil);
    return {
      'hub': await computer.inventory.stockOf(oil),
      'phone': await phone.inventory.stockOf(oil),
      'invoicesHub': await one(hubDb, 'SELECT count(*) AS n FROM sales'),
      'invoicesPhone': await one(phoneDb, 'SELECT count(*) AS n FROM sales'),
      'countDiff': counts.isEmpty ? null : counts.first.deltaQty,
      'countStatus': counts.isEmpty ? null : counts.first.status,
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
  expect(r['countStatus'], CountStatus.approved);
  expect(r['pending'], 0);
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  const t = Timeout(Duration(minutes: 2));

  test('case 1: sold 2 before the count, counted 8 → 8, one invoice, difference 0', () async {
    final shop = await Shop.open();
    await shop.cable.unplug();
    await shop.phoneSells2();
    await Future<void>.delayed(gap);
    await shop.countOnComputer(8);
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
    await shop.countOnComputer(10);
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
    await shop.countOnComputer(7);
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
    await shop.countOnComputer(8);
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
    await shop.countOnComputer(10);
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

  test('draft survives restarts of both apps; phone named; then 8, one invoice, stable',
      () async {
    final shop = await Shop.open();
    await shop.cable.unplug();
    await shop.phoneSells2();
    await Future<void>.delayed(gap);
    await shop.countOnComputer(8);
    await Future<void>.delayed(gap);

    await shop.restartComputer();
    await shop.restartPhone();
    var drafts = await shop.computer.inventory.drafts();
    expect(drafts.single.count.status, CountStatus.waiting);
    expect(drafts.single.waitingFor, ['Samsung M36']);
    expect(drafts.single.productName, 'زيت');
    expect(shop.client.status.value.pending, 1, reason: 'the invoice still waits on the phone');
    expect(await shop.computer.inventory.stockOf(shop.oil), 10);

    await shop.cable.plug();
    await shop.sync();
    drafts = await shop.computer.inventory.drafts();
    expect(drafts, isEmpty);
    var r = await shop.result();
    report('restarts', r);
    expectShop(r, stock: 8, diff: 0);

    // Synced again (and again after restarting both): nothing moves.
    await shop.sync(times: 3);
    await shop.restartComputer();
    await shop.restartPhone();
    await shop.sync(times: 2);
    r = await shop.result();
    report('restarts_resync', r);
    expectShop(r, stock: 8, diff: 0);
    expect(await one(shop.hubDb, "SELECT count(*) AS n FROM stock_counts"), 1);
    await shop.close();
  }, timeout: t);

  test('sale too close to the count: recount asked after the phone synced, then approved',
      () async {
    final shop = await Shop.open();
    await shop.cable.unplug();
    await shop.phoneSells2();
    await shop.countOnComputer(8); // same moment: was the sold oil counted?
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    await shop.cable.plug();
    await shop.sync();
    var drafts = await shop.computer.inventory.drafts();
    expect(drafts.single.count.status, CountStatus.recount);
    expect(drafts.single.waitingFor, isEmpty, reason: 'the phone has synced');
    var r = await shop.result();
    report('tooClose_beforeRecount', r);
    expect(r['hub'], 8, reason: 'the sale counts, the uncertain count does not');
    expect(r['phone'], 8);
    expect(r['countDiff'], 0);
    expect(r['invoicesHub'], 1);

    // The owner counts «زيت» again a bit later: 8.
    await Future<void>.delayed(gap);
    final again = await shop.computer.inventory.recordCount(shop.oil, 8);
    expect(again.status, CountStatus.waiting);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    await shop.sync();
    drafts = await shop.computer.inventory.drafts();
    expect(drafts, isEmpty);
    final counts = await shop.computer.inventory.countsOf(shop.oil);
    expect(counts.map((c) => c.status), [CountStatus.approved, CountStatus.superseded]);
    r = await shop.result();
    report('tooClose_afterRecount', r);
    expectShop(r, stock: 8, diff: 0);
    await shop.close();
  }, timeout: t);

  test('unlinking the awaited phone releases the draft', () async {
    final shop = await Shop.open();
    await shop.cable.unplug();
    await shop.countOnComputer(9);
    final phoneId = (await shop.hub.devices()).single.id;
    await shop.hub.unlink(phoneId);
    expect(await shop.computer.inventory.drafts(), isEmpty);
    expect(await shop.computer.inventory.stockOf(shop.oil), 9);
    await shop.close();
  }, timeout: t);
}

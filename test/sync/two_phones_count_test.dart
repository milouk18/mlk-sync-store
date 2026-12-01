// Shop computer (Windows) + two phones on a local network with no internet.
// Real SyncServer / SyncClient, real HTTPS, real SQLite files; each phone
// reaches the computer through its own local "cable" that the test unplugs.
//
// Times «10 minutes before / after the count» are the invoices' dates (the
// test does not wait 10 minutes). Each case prints one `RESULT` line.
//
// Before the fix (commit f9510a9, CI run 46616057553), the phone clock
// changed while cut off was taken at face value:
//   clock moved 2 h back,  sale 10 min before the count: 6, diff −2, approved
//   clock moved 2 h ahead, sale 10 min after the count: 10, diff +2, approved
// (the two other clock cases, two phones in both orders, the lost answer
// and the upgrades already gave the expected numbers).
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
import 'package:mlk_sync_store/sync/sync_store.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';

import 'lan_cable.dart';

Future<int> one(AppDatabase db, String sql) async =>
    (await db.customSelect(sql).getSingle()).read<int>('n');

const tenMin = Duration(minutes: 10);

/// Lets «now» move past the count (dates are stored to the second).
Future<void> pause() => Future<void>.delayed(const Duration(milliseconds: 1600));

class Phone {
  Phone(this.store, this.name);
  final Store store;
  final String name;
  late AppDatabase db;
  late SyncClient client;
  late LanCable cable;

  /// How wrong this phone's clock is (can change while it is unplugged).
  Duration clockShift = Duration.zero;
  DateTime now() => DateTime.now().add(clockShift);

  File get file => File('${store.dir.path}/phone-${name.replaceAll(' ', '_')}.sqlite');
  Services get services => Services(db);

  SyncClient newClient() =>
      SyncClient(db, useDiscovery: false, deviceName: name, clock: () => now());

  /// Sale handed to the customer at [at] (this phone's clock).
  Future<String> sell(int qty, {required DateTime at}) async =>
      (await services.sales.recordSale(
              lines: [SaleLineInput(store.oil, qty, 18000)],
              payment: Payment.cash(qty * 18000),
              allowBelowCost: true,
              at: at))
          .saleId;

  Future<SyncStatus> sync({int times = 1}) async {
    late SyncStatus s;
    for (var i = 0; i < times; i++) {
      s = await client.syncNow();
    }
    return s;
  }

  Future<int> stock() => services.inventory.stockOf(store.oil);

  Future<void> restart() async {
    client.dispose();
    await db.close();
    db = AppDatabase(NativeDatabase(file));
    client = newClient();
    await client.refresh();
  }
}

/// «زيت» 10 on the computer, phones linked to it.
class Store {
  Store._(this.dir);
  final Directory dir;
  late AppDatabase hubDb;
  late SyncServer hub;
  late int hubPort;
  late String oil;
  final phones = <Phone>[];

  File get hubFile => File('${dir.path}/computer.sqlite');
  Services get computer => Services(hubDb, hub: hub);

  static Future<Store> open(List<String> phoneNames) async {
    final s = Store._(await Directory.systemTemp.createTemp('mlk_two_phones'));
    s.hubDb = AppDatabase(NativeDatabase(s.hubFile));
    // Small windows so the test runs in seconds (the app uses minutes).
    await s.hubDb.writeSetting(CountSettings.windowKey, '1');
    await s.hubDb.writeSetting(CountSettings.marginKey, '1');
    final cat = CatalogService(s.hubDb);
    s.oil = await cat.saveProduct(
        const ProductInput(nameAr: 'زيت', tierPrices: {PriceTier.retail: 18000}));
    final sup = await cat.addSupplier(name: 'مورد');
    await PurchaseService(s.hubDb).recordPurchase(
        supplierId: sup,
        lines: [PurchaseLineInput(s.oil, 10, 12000)],
        at: DateTime.now().subtract(const Duration(hours: 5)));
    s.hub = SyncServer(s.hubDb, port: 0, identity: await HubIdentity.create(), discovery: false);
    await s.hub.start();
    s.hubPort = s.hub.boundPort;
    for (final name in phoneNames) {
      final p = Phone(s, name);
      p.db = AppDatabase(NativeDatabase(p.file));
      p.client = p.newClient();
      p.cable = LanCable(s.hubPort);
      await p.cable.plug();
      final qr = await s.hub.pairingInfo(hosts: ['127.0.0.1']);
      final st = await p.client.pair(PairingInfo(
          hosts: qr.hosts, port: p.cable.port!, code: qr.code, fingerprint: qr.fingerprint));
      expect(st.state, LinkState.connected, reason: name);
      expect(await p.stock(), 10);
      s.phones.add(p);
    }
    return s;
  }

  Phone phone(String name) => phones.firstWhere((p) => p.name == name);

  Future<int> hubStock() => computer.inventory.stockOf(oil);

  Future<void> restartComputer() async {
    await hub.stop();
    await hubDb.close();
    hubDb = AppDatabase(NativeDatabase(hubFile));
    hub = SyncServer(hubDb, port: hubPort, discovery: false);
    await hub.start();
  }

  Future<Map<String, Object?>> result() async {
    final counts = await computer.inventory.countsOf(oil);
    final drafts = await computer.inventory.drafts();
    return {
      'hub': await hubStock(),
      for (final p in phones) 'phone[${p.name}]': await p.stock(),
      'invoicesHub': await one(hubDb, 'SELECT count(DISTINCT id) AS n FROM sales'),
      'countDiff': counts.isEmpty ? null : counts.first.deltaQty,
      'countStatus': counts.isEmpty ? null : counts.first.status,
      'approvedCounts': await one(hubDb, "SELECT count(*) AS n FROM stock_counts WHERE status = 'approved'"),
      'waitingFor': drafts.isEmpty ? '' : drafts.first.waitingFor.join('+'),
    };
  }

  Future<void> close() async {
    for (final p in phones) {
      p.client.dispose();
      await p.cable.unplug();
      await p.db.close();
    }
    await hub.stop();
    await hubDb.close();
    await dir.delete(recursive: true);
  }
}

void report(String name, Map<String, Object?> r) =>
    // ignore: avoid_print
    print('RESULT $name: ${r.entries.map((e) => '${e.key}=${e.value}').join(' ')}');

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  const t = Timeout(Duration(minutes: 3));

  // ------------------------------------------------- 2. two phones, a count
  for (final order in [
    ['Samsung A', 'Samsung B'],
    ['Samsung B', 'Samsung A'],
  ]) {
    final tag = order.map((n) => n.substring(8)).join();
    test('two phones, ${order.join(' then ')} reconnects first: draft waits, then 7, diff 0',
        () async {
      final s = await Store.open(['Samsung A', 'Samsung B']);
      final a = s.phone('Samsung A'), b = s.phone('Samsung B');
      for (final p in s.phones) {
        await p.cable.unplug();
      }
      final saleA = await a.sell(2, at: a.now().subtract(tenMin));
      final c = await s.computer.inventory.recordCount(s.oil, 8);
      expect(c.status, CountStatus.waiting);
      expect(c.waitingFor.toSet(), {'Samsung A', 'Samsung B'});
      final saleB = await b.sell(1, at: b.now().add(tenMin));
      await pause();

      final first = s.phone(order[0]), second = s.phone(order[1]);
      await first.cable.plug();
      await first.sync();
      var r = await s.result();
      report('twoPhones_$tag/afterFirst', r);
      expect(r['countStatus'], CountStatus.waiting, reason: 'still a draft after the first phone');
      expect(r['waitingFor'], second.name);

      await second.cable.plug();
      await second.sync();
      await first.sync(); // gets the final stock
      r = await s.result();
      report('twoPhones_$tag/afterBoth', r);
      Future<void> check(String when) async {
        final r = await s.result();
        expect(r['hub'], 7, reason: '$when: computer');
        expect(r['phone[Samsung A]'], 7, reason: '$when: phone A');
        expect(r['phone[Samsung B]'], 7, reason: '$when: phone B');
        expect(r['countDiff'], 0, reason: when);
        expect(r['countStatus'], CountStatus.approved, reason: when);
        expect(r['approvedCounts'], 1, reason: when);
        expect(r['invoicesHub'], 2, reason: when);
        final ids = (await s.hubDb.select(s.hubDb.sales).get()).map((x) => x.id).toSet();
        expect(ids, {saleA, saleB}, reason: '$when: two different invoices');
      }

      await check('after both phones');
      for (final p in s.phones) {
        await p.sync(times: 2);
      }
      await check('synced again');
      await s.restartComputer();
      for (final p in s.phones) {
        await p.restart();
        await p.sync(times: 2);
      }
      report('twoPhones_$tag/afterRestart', await s.result());
      await check('after restarting everything');
      await s.close();
    }, timeout: t);
  }

  // -------------------------------------- 3. link cut at the critical moment
  test('answer lost after the computer saved the invoice, both restarted: no double '
      'deduction, draft waits for the phone', () async {
    final s = await Store.open(['Samsung A']);
    final a = s.phones.single;
    await a.cable.unplug();
    final sale = await a.sell(2, at: a.now().subtract(tenMin));
    await s.computer.inventory.recordCount(s.oil, 8);
    await pause();

    s.hub.dropAcksAfterSave = 1;
    await a.cable.plug();
    final st = await a.sync();
    expect(s.hub.dropAcksAfterSave, 0, reason: 'the computer really cut the answer');
    expect(st.pending, 1, reason: 'the phone did not get the confirmation');
    var r = await s.result();
    report('lostAck/afterCut', r);
    expect(r['invoicesHub'], 1, reason: 'the computer saved it');
    expect(r['hub'], 8, reason: '10 − 2, the count is not applied yet');
    expect(r['countStatus'], CountStatus.waiting,
        reason: 'the phone has not said everything arrived');

    await s.restartComputer();
    await a.restart();
    expect(a.client.status.value.pending, 1);
    await a.sync(times: 2);
    r = await s.result();
    report('lostAck/afterResend', r);
    expect(r['invoicesHub'], 1);
    expect(r['hub'], 8, reason: 'not deducted twice');
    expect(r['phone[Samsung A]'], 8);
    expect(r['countDiff'], 0);
    expect(r['countStatus'], CountStatus.approved);
    expect(await one(s.hubDb, "SELECT coalesce(sum(qty), 0) AS n FROM stock_movements WHERE ref_id = '$sale'"), -2);
    await s.close();
  }, timeout: t);

  test('«everything sent» from an old round arriving late does not approve a count', () async {
    final s = await Store.open(['Samsung A']);
    final a = s.phones.single;
    final link = (await LinkSettings.load(a.db))!;
    // A second way to the computer, used to deliver the late message.
    final lateWay = LanCable(s.hubPort);
    await lateWay.plug();
    final api = HubApi(
        hosts: link.hosts, port: lateWay.port!, fingerprint: link.fingerprint,
        token: link.token, clock: a.now);
    Future<void> oldDone(DateTime checkedAt) async => HubApi.ok(await api.call(
        'POST', '/v1/done', body: {'checkedAt': checkedAt.millisecondsSinceEpoch}));

    final oldRound = a.now(); // a round checked «nothing waiting» here…
    await pause();
    await a.cable.unplug();
    await a.sell(2, at: a.now()); // …then the phone sold, off the network
    // Clearly before the count (closer than the window would ask a recount).
    await Future<void>.delayed(const Duration(milliseconds: 3500));
    await s.computer.inventory.recordCount(s.oil, 8);
    await pause();

    await oldDone(oldRound); // the old round's message arrives late
    var r = await s.result();
    report('lateDone/beforeNewRound', r);
    expect(r['countStatus'], CountStatus.waiting, reason: 'the sale has not arrived');

    await a.cable.plug();
    final round = a.sync(); // new round starts…
    await oldDone(oldRound); // …and the old message arrives again meanwhile
    await round;
    r = await s.result();
    report('lateDone/afterNewRound', r);
    expect(r['countStatus'], CountStatus.approved);
    expect(r['countDiff'], 0);
    expect(r['hub'], 8);
    final until = (await s.hubDb.select(s.hubDb.pairedDevices).getSingle()).completeUntil!;
    await oldDone(oldRound);
    final after = (await s.hubDb.select(s.hubDb.pairedDevices).getSingle()).completeUntil!;
    expect(after, until, reason: 'an old message never moves «sent until» back');
    expect(r['invoicesHub'], 1);
    await lateWay.unplug();
    await s.close();
  }, timeout: t);

  // ---------------------------- 4. phone clock changed while it was cut off
  for (final shift in [const Duration(hours: 2), const Duration(hours: -2)]) {
    final sign = shift.isNegative ? 'back' : 'ahead';
    test('sale 10 min BEFORE the count, then phone clock moved 2 h $sign while cut off', () async {
      final s = await Store.open(['Samsung A']);
      final a = s.phones.single;
      await a.cable.unplug();
      await a.sell(2, at: a.now().subtract(tenMin));
      await s.computer.inventory.recordCount(s.oil, 8);
      a.clockShift = shift;
      await pause();
      await a.cable.plug();
      await a.sync(times: 2);
      final r = await s.result();
      report('clockMoved_${sign}_saleBefore', r);
      expect(r['invoicesHub'], 1);
      if (r['countStatus'] == CountStatus.recount) {
        // Order unknown: nothing approved, owner asked to count again.
        expect(r['hub'], 8, reason: 'the sale counts, the uncertain count does not');
        expect(r['phone[Samsung A]'], 8);
        await Future<void>.delayed(const Duration(seconds: 3));
        expect((await s.computer.inventory.recordCount(s.oil, 8)).status, CountStatus.waiting);
        await pause();
        await a.sync(times: 2);
        final again = await s.result();
        report('clockMoved_${sign}_saleBefore/recount', again);
        expect(again['countStatus'], CountStatus.approved);
        expect(again['countDiff'], 0);
        expect(again['hub'], 8);
        expect(again['phone[Samsung A]'], 8);
      } else {
        expect(r['countStatus'], CountStatus.approved);
        expect(r['hub'], 8, reason: 'sold before the count: counted 8 is right');
        expect(r['countDiff'], 0);
        expect(r['phone[Samsung A]'], 8);
      }
      await s.close();
    }, timeout: t);

    test('sale 10 min AFTER the count, then phone clock moved 2 h $sign while cut off', () async {
      final s = await Store.open(['Samsung A']);
      final a = s.phones.single;
      await a.cable.unplug();
      await s.computer.inventory.recordCount(s.oil, 10);
      await a.sell(2, at: a.now().add(tenMin));
      a.clockShift = shift;
      await pause();
      await a.cable.plug();
      await a.sync(times: 2);
      final r = await s.result();
      report('clockMoved_${sign}_saleAfter', r);
      expect(r['invoicesHub'], 1);
      if (r['countStatus'] == CountStatus.recount) {
        expect(r['hub'], 8);
        expect(r['phone[Samsung A]'], 8);
      } else {
        expect(r['countStatus'], CountStatus.approved);
        expect(r['hub'], 8, reason: 'counted 10 before the sale of 2');
        expect(r['countDiff'], 0);
        expect(r['phone[Samsung A]'], 8);
      }
      await s.close();
    }, timeout: t);
  }

  // ------------------- smart barcode / numbers / returns across two phones
  test('two phones: own barcode blocks and invoice numbers, never the same', () async {
    final s = await Store.open(['Samsung A', 'Samsung B']);
    final a = s.phone('Samsung A'), b = s.phone('Samsung B');
    final blockA = await a.db.readSetting(barcodeBlockKey);
    final blockB = await b.db.readSetting(barcodeBlockKey);
    expect({blockA, blockB}, {'1', '2'}, reason: 'given by the computer, in pairing order');
    // Codes made on each device for new products.
    final hubCode = await s.computer.catalog.generateBarcode(s.oil);
    final pa = await a.services.catalog.saveProduct(const ProductInput(nameAr: 'منتج أ'));
    final pb = await b.services.catalog.saveProduct(const ProductInput(nameAr: 'منتج ب'));
    final codeA = await a.services.catalog.generateBarcode(pa);
    final codeB = await b.services.catalog.generateBarcode(pb);
    expect(hubCode, 'MLK0000000001');
    expect(codeA, 'MLK0010000001');
    expect(codeB, 'MLK0020000001');
    // Invoices.
    await a.sell(1, at: a.now());
    await b.sell(1, at: b.now());
    await a.sync(times: 2);
    await b.sync(times: 2);
    final numbers = (await s.hubDb.select(s.hubDb.sales).get()).map((x) => x.number).toSet();
    expect(numbers, {'001-000001', '002-000001'});
    // The products made on the phones reached the computer with their codes.
    expect((await s.computer.catalog.findByBarcode(codeA))!.product.nameAr, 'منتج أ');
    expect((await s.computer.catalog.findByBarcode(codeB))!.product.nameAr, 'منتج ب');
    await s.close();
  }, timeout: t);

  test('return on the phone, answer lost: stock corrected once on both', () async {
    final s = await Store.open(['Samsung A']);
    final a = s.phones.single;
    final sale = await a.sell(3, at: a.now());
    await a.sync(times: 2);
    expect(await s.hubStock(), 7);
    await a.cable.unplug();
    await a.services.sales.returnItems(sale, qtyByProduct: {s.oil: 2});
    expect(await a.stock(), 9);
    s.hub.dropAcksAfterSave = 1;
    await a.cable.plug();
    final st = await a.sync();
    expect(st.pending, 1, reason: 'answer lost: still waiting on the phone');
    expect(await s.hubStock(), 9, reason: 'the computer saved it');
    await a.restart();
    await a.sync(times: 2);
    final r = await s.result();
    report('phoneReturn_lostAck', r);
    expect(r['hub'], 9);
    expect(r['phone[Samsung A]'], 9);
    expect(await one(s.hubDb, 'SELECT count(*) AS n FROM sale_returns'), 1);
    expect(await one(s.hubDb, "SELECT coalesce(sum(qty), 0) AS n FROM stock_movements WHERE kind = 'return'"), 2);
    // Cancel what is left: back to 10, invoice marked on the computer.
    await a.services.sales.returnItems(sale, cancelAll: true);
    await a.sync(times: 2);
    expect(await s.hubStock(), 10);
    expect(await a.stock(), 10);
    expect((await (s.hubDb.select(s.hubDb.sales)..where((x) => x.id.equals(sale))).getSingle()).cancelledAt,
        isNotNull);
    await s.close();
  }, timeout: t);
}

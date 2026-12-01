// Phone ⇄ shop computer over the local network, with real TLS on this
// machine. CI also runs this file in a network namespace that has no
// internet at all (only the local link), see .github/workflows/ci.yml.
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/invoice_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';
import 'package:mlk_sync_store/sync/hub_identity.dart';
import 'package:mlk_sync_store/sync/protocol.dart';
import 'package:mlk_sync_store/sync/sync_client.dart';
import 'package:mlk_sync_store/sync/sync_server.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';

late HubIdentity identity;

Future<SyncServer> startHub(AppDatabase db, {int port = 0}) async {
  final hub = SyncServer(db, port: port, identity: identity, discovery: false);
  await hub.start();
  return hub;
}

Future<PairingInfo> qr(SyncServer hub) => hub.pairingInfo(hosts: ['127.0.0.1']);

SyncClient phoneClient(AppDatabase db) => SyncClient(db, useDiscovery: false);

/// A shop computer with one product bought 10 times.
Future<(AppDatabase, String)> shopWithTenChargers() async {
  final db = AppDatabase(NativeDatabase.memory());
  final cat = CatalogService(db);
  final p = await cat.saveProduct(const ProductInput(
      nameAr: 'شاحن تجريبي', nameFr: 'Chargeur test', tierPrices: {PriceTier.retail: 150000}));
  final sup = await cat.addSupplier(name: 'مورد تجريبي');
  await PurchaseService(db).recordPurchase(
      supplierId: sup, lines: [PurchaseLineInput(p, 10, 100000)]);
  return (db, p);
}

Future<int> count(AppDatabase db, String sql) async =>
    (await db.customSelect(sql).getSingle()).read<int>('n');

Future<int> saleMoves(AppDatabase db, String productId) => count(db,
    "SELECT count(*) AS n FROM stock_movements WHERE kind = 'sale' AND product_id = '$productId'");

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUpAll(() async {
    identity = await HubIdentity.create();
  });

  test('the test machine has no internet when CI asks for it', () async {
    if (Platform.environment['MLK_EXPECT_NO_INTERNET'] != '1') return;
    await expectLater(InternetAddress.lookup('github.com'), throwsA(anything));
    expect(await lanAddresses(), isEmpty); // only the loopback link exists
  });

  test('QR code round-trips and rejects foreign codes', () {
    final info = PairingInfo(
        hosts: ['192.168.1.5', '10.0.0.4'],
        port: 47321,
        code: '042137',
        fingerprint: identity.fingerprint,
        shopName: 'محل جيجل');
    final back = PairingInfo.parse(info.toUri())!;
    expect(back.hosts, info.hosts);
    expect(back.port, 47321);
    expect(back.code, '042137');
    expect(back.fingerprint, identity.fingerprint);
    expect(back.shopName, 'محل جيجل');
    expect(PairingInfo.parse('https://example.com'), isNull);
    expect(PairingInfo.parse('mlksync://pair?h=x&p=1&c=1&f=1'), isNull);
    expect(parseManualAddress('192.168.1.5'), (host: '192.168.1.5', port: defaultHubPort));
    expect(parseManualAddress(' 192.168.1.5:5000 '), (host: '192.168.1.5', port: 5000));
    expect(parseManualAddress('shop.local'), isNull);
  });

  group('pairing', () {
    late AppDatabase hubDb, phoneDb;
    late SyncServer hub;

    setUp(() async {
      hubDb = AppDatabase(NativeDatabase.memory());
      phoneDb = AppDatabase(NativeDatabase.memory());
      hub = await startHub(hubDb);
    });
    tearDown(() async {
      await hub.stop();
      await hubDb.close();
      await phoneDb.close();
    });

    test('valid code → connected after a real request; code is single use', () async {
      final client = phoneClient(phoneDb);
      final info = await qr(hub);
      final s = await client.pair(info);
      expect(s.state, LinkState.connected);
      expect(client.status.value.state, LinkState.connected);
      expect((await hub.devices()).single.lastSeenAt, isNotNull);
      expect(SyncServer.isOnline((await hub.devices()).single), isTrue);

      // The same code can't pair a second phone.
      final other = AppDatabase(NativeDatabase.memory());
      addTearDown(other.close);
      await expectLater(phoneClient(other).pair(info),
          throwsA(isA<SyncFailure>().having((e) => e.problem, 'problem', SyncProblem.codeExpired)));
    });

    test('wrong code is refused, 5 wrong codes kill the code', () async {
      final good = await qr(hub);
      final bad = PairingInfo(
          hosts: good.hosts, port: good.port, code: good.code == '000000' ? '111111' : '000000',
          fingerprint: good.fingerprint);
      final client = phoneClient(phoneDb);
      for (var i = 0; i < maxPairingAttempts - 1; i++) {
        await expectLater(client.pair(bad),
            throwsA(isA<SyncFailure>().having((e) => e.problem, 'p', SyncProblem.badCode)));
      }
      await expectLater(client.pair(bad),
          throwsA(isA<SyncFailure>().having((e) => e.problem, 'p', SyncProblem.tooManyAttempts)));
      await expectLater(client.pair(good), throwsA(isA<SyncFailure>()));
      expect(client.status.value.state, LinkState.unlinked);
      // A fresh code works.
      expect((await phoneClient(phoneDb).pair(await qr(hub))).state, LinkState.connected);
    });

    test('expired code is refused', () async {
      final info = await qr(hub);
      // Expire it without waiting 5 minutes.
      hub.renewCode();
      final client = phoneClient(phoneDb);
      await expectLater(client.pair(info),
          throwsA(isA<SyncFailure>().having((e) => e.problem, 'p', SyncProblem.codeExpired)));
    });

    test('another computer (other certificate) is refused before sending anything', () async {
      final info = await qr(hub);
      final fake = PairingInfo(
          hosts: info.hosts, port: info.port, code: info.code,
          fingerprint: 'ab' * 32);
      await expectLater(phoneClient(phoneDb).pair(fake),
          throwsA(isA<SyncFailure>().having((e) => e.problem, 'p', SyncProblem.wrongHub)));
      expect(await hub.devices(), isEmpty);
    });

    test('nobody listening → hubUnreachable (with a next step)', () async {
      final info = await qr(hub);
      await hub.stop();
      await expectLater(phoneClient(phoneDb).pair(info),
          throwsA(isA<SyncFailure>().having((e) => e.problem, 'p',
              anyOf(SyncProblem.hubUnreachable, SyncProblem.noNetwork))));
    });

    test('manual entry: probe shows the same security code as the computer', () async {
      final p = await HubApi.probe('127.0.0.1', hub.boundPort);
      expect(p.fingerprint, hub.fingerprint);
      expect(shortFingerprint(p.fingerprint), shortFingerprint(identity.fingerprint));
    });

    test('owner unlinks the phone on the computer → phone shows unpaired', () async {
      final client = phoneClient(phoneDb);
      await client.pair(await qr(hub));
      await hub.unlink((await hub.devices()).single.id);
      final s = await client.syncNow();
      expect(s.state, LinkState.unpaired);
      expect(s.problem, SyncProblem.unpaired);
    });
  });

  test(
      'offline sale → restart → lost confirmation → sync twice: '
      'one invoice, one sale movement, 8 left on both devices', () async {
    final (hubDb, charger) = await shopWithTenChargers();
    addTearDown(hubDb.close);
    var hub = await startHub(hubDb);
    final port = hub.boundPort;

    final dir = await Directory.systemTemp.createTemp('mlk_phone');
    addTearDown(() => dir.delete(recursive: true));
    final phoneFile = File('${dir.path}/phone.sqlite');
    var phoneDb = AppDatabase(NativeDatabase(phoneFile));
    var phone = Services(phoneDb);
    var client = phoneClient(phoneDb);

    // First pairing: products, prices and stock come from the computer.
    expect((await client.pair(await qr(hub))).state, LinkState.connected);
    expect(await phone.catalog.stockOf(charger), 10);
    expect((await phone.catalog.productView(charger)).tierPrices[PriceTier.retail], 150000);

    // Phone loses the network, sells 2.
    await hub.stop();
    await phone.sales.recordSale(
        lines: [SaleLineInput(charger, 2, 150000)],
        payment: Payment.cash(300000),
        allowBelowCost: false);
    var s = await client.syncNow();
    expect(s.state, LinkState.offline);
    expect(s.pending, 1);
    expect(s.allSynced, isFalse);
    expect(await phone.catalog.stockOf(charger), 8);

    // App closed and opened again before the network comes back.
    client.dispose();
    await phoneDb.close();
    phoneDb = AppDatabase(NativeDatabase(phoneFile));
    phone = Services(phoneDb);
    client = phoneClient(phoneDb);
    await client.refresh();
    expect(client.status.value.pending, 1, reason: 'still waiting after restart');
    expect(await phone.sync.pendingCount(), 1);
    expect(await phone.catalog.stockOf(charger), 8);

    // Network back; the computer saves the sale but the answer is lost.
    hub = await startHub(hubDb, port: port);
    addTearDown(hub.stop);
    hub.dropAcksAfterSave = 1;
    s = await client.syncNow();
    expect(s.state, isNot(LinkState.connected));
    expect(s.pending, 1, reason: 'no confirmation → still pending');
    expect(await count(hubDb, 'SELECT count(*) AS n FROM sales'), 1);

    // Sync twice: the computer recognises the sale and confirms again.
    s = await client.syncNow();
    expect(s.state, LinkState.connected);
    expect(s.pending, 0);
    expect(s.allSynced, isTrue);
    s = await client.syncNow();
    expect(s.allSynced, isTrue);

    for (final (name, db) in [('computer', hubDb), ('phone', phoneDb)]) {
      expect(await count(db, 'SELECT count(*) AS n FROM sales'), 1, reason: '$name invoices');
      expect(await count(db, 'SELECT count(*) AS n FROM sale_lines'), 1, reason: '$name lines');
      expect(await saleMoves(db, charger), 1, reason: '$name sale movements');
      expect(await CatalogService(db).stockOf(charger), 8, reason: '$name stock');
    }
    // Same ids on both sides.
    final hubSale = (await hubDb.select(hubDb.sales).get()).single;
    final phoneSale = (await phoneDb.select(phoneDb.sales).get()).single;
    expect(hubSale.id, phoneSale.id);
    expect((await hubDb.select(hubDb.saleLines).get()).single.id,
        (await phoneDb.select(phoneDb.saleLines).get()).single.id);
    // The computer's FEFO batch is used for the phone's movement.
    expect((await SaleService(hubDb).batchStock(charger)).single.remainingQty, 8);

    // «الفواتير» on the computer shows it as coming from the phone;
    // on the phone it is marked as confirmed.
    final onHub = (await InvoiceService(hubDb).recent()).single;
    expect(onHub.fromThisDevice, isFalse);
    expect(onHub.deviceName, startsWith('Android'));
    expect(onHub.itemCount, 2);
    expect(onHub.totalCentimes, 300000);
    final onPhone = (await InvoiceService(phoneDb).recent()).single;
    expect(onPhone.fromThisDevice, isTrue);
    expect(onPhone.syncState, 'synced');

    await phoneDb.close();
  });

  test('a sale sent twice in one request is saved once', () async {
    final (hubDb, charger) = await shopWithTenChargers();
    addTearDown(hubDb.close);
    final phoneDb = AppDatabase(NativeDatabase.memory());
    addTearDown(phoneDb.close);
    final hub = await startHub(hubDb);
    addTearDown(hub.stop);
    final client = phoneClient(phoneDb);
    await client.pair(await qr(hub));
    final phone = Services(phoneDb);
    await phone.sales.recordSale(
        lines: [SaleLineInput(charger, 3, 150000)],
        payment: Payment.cash(450000),
        allowBelowCost: false);
    final payload = (await phone.sync.pendingSalePayloads()).single;
    final device = (await hub.devices()).single.id;
    expect(await hub.store.applySale(payload, device), 'saved');
    expect(await hub.store.applySale(payload, device), 'duplicate');
    expect(await saleMoves(hubDb, charger), 1);
    expect(await CatalogService(hubDb).stockOf(charger), 7);
    final s = await client.syncNow();
    expect(s.allSynced, isTrue);
    expect(await CatalogService(phoneDb).stockOf(charger), 7);
    expect(await CatalogService(hubDb).stockOf(charger), 7);
  });

  test('database from the previous version keeps its data and gets the link tables', () async {
    final dir = await Directory.systemTemp.createTemp('mlk_mig');
    addTearDown(() => dir.delete(recursive: true));
    final f = File('${dir.path}/old.sqlite');
    var db = AppDatabase(NativeDatabase(f));
    final p = await CatalogService(db).saveProduct(const ProductInput(nameAr: 'قديم'));
    await db.customStatement('DROP TABLE sync_outbox');
    await db.customStatement('DROP TABLE paired_devices');
    await db.customStatement('PRAGMA user_version = 1');
    await db.close();

    db = AppDatabase(NativeDatabase(f));
    addTearDown(db.close);
    expect((await CatalogService(db).productView(p)).product.nameAr, 'قديم');
    expect(await db.select(db.syncOutbox).get(), isEmpty);
    expect(await db.select(db.pairedDevices).get(), isEmpty);
  });

  test('database of version 2 gets archive, counts and the change queue, data kept',
      () async {
    final dir = await Directory.systemTemp.createTemp('mlk_mig3');
    addTearDown(() => dir.delete(recursive: true));
    final f = File('${dir.path}/v2.sqlite');
    var db = AppDatabase(NativeDatabase(f));
    final p = await CatalogService(db).saveProduct(const ProductInput(nameAr: 'قديم'));
    await db.customStatement('DROP TABLE stock_counts');
    await db.customStatement('DROP TABLE sync_ops');
    await db.customStatement('DROP TABLE applied_ops');
    await db.customStatement('ALTER TABLE products DROP COLUMN archived');
    await db.customStatement('PRAGMA user_version = 2');
    await db.close();

    db = AppDatabase(NativeDatabase(f));
    addTearDown(db.close);
    final v = await CatalogService(db).productView(p);
    expect(v.product.nameAr, 'قديم');
    expect(v.product.archived, isFalse);
    expect(await db.select(db.stockCounts).get(), isEmpty);
    expect(await db.select(db.syncOps).get(), isEmpty);
    expect(await db.select(db.appliedOps).get(), isEmpty);
  });
}

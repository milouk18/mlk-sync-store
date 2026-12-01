// A phone invoice reaches the computer exactly once, even when the link
// breaks after the computer saved it and before the phone got the answer.
//
// Real SyncServer / SyncClient / SyncStore, real HTTPS, real SQLite files
// (so both apps can be closed and opened again). The phone reaches the
// computer through a local TCP "cable" that the test unplugs to cut the
// phone off the shop network while the computer keeps running.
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

/// The phone's way to the computer on the shop network.
class LanCable {
  LanCable(this.targetPort);
  int targetPort;
  int? port;
  ServerSocket? _server;
  final _open = <Socket>{};

  Future<void> plug() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, port ?? 0);
    port = _server!.port;
    _server!.listen((phoneSide) async {
      Socket hubSide;
      try {
        hubSide = await Socket.connect(InternetAddress.loopbackIPv4, targetPort);
      } catch (_) {
        phoneSide.destroy();
        return;
      }
      _open
        ..add(phoneSide)
        ..add(hubSide);
      void pipe(Socket from, Socket to) => from.listen(
            (data) {
              try {
                to.add(data);
              } catch (_) {}
            },
            onDone: to.destroy,
            onError: (_) => to.destroy(),
          );
      pipe(phoneSide, hubSide);
      pipe(hubSide, phoneSide);
    });
  }

  Future<void> unplug() async {
    await _server?.close();
    _server = null;
    for (final s in _open) {
      s.destroy();
    }
    _open.clear();
  }
}

Future<int> one(AppDatabase db, String sql) async =>
    (await db.customSelect(sql).getSingle()).read<int>('n');

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test(
      'lost confirmation: phone resends automatically with the same id, '
      'computer keeps one invoice, −2 «زيت», 8 left, still true after both apps restart',
      () async {
    final dir = await Directory.systemTemp.createTemp('mlk_lost_ack');
    final hubFile = File('${dir.path}/computer.sqlite');
    final phoneFile = File('${dir.path}/phone.sqlite');

    // ---- Computer: «زيت», 10 units.
    var hubDb = AppDatabase(NativeDatabase(hubFile));
    final cat = CatalogService(hubDb);
    final oil = await cat.saveProduct(const ProductInput(
        nameAr: 'زيت', nameFr: 'Huile', tierPrices: {PriceTier.retail: 18000}));
    final sup = await cat.addSupplier(name: 'مورد الزيت');
    await PurchaseService(hubDb)
        .recordPurchase(supplierId: sup, lines: [PurchaseLineInput(oil, 10, 12000)]);
    var hub = SyncServer(hubDb, port: 0, identity: await HubIdentity.create(), discovery: false);
    await hub.start();
    final hubPort = hub.boundPort;
    final cable = LanCable(hubPort);
    await cable.plug();

    // ---- Phone: link and first sync.
    var phoneDb = AppDatabase(NativeDatabase(phoneFile));
    var phone = Services(phoneDb);
    SyncClient newClient(AppDatabase db) => SyncClient(db,
        interval: const Duration(milliseconds: 300),
        useDiscovery: false,
        deviceName: 'Samsung M36');
    var client = newClient(phoneDb);
    final qr = await hub.pairingInfo(hosts: ['127.0.0.1']);
    final paired = await client.pair(PairingInfo(
        hosts: qr.hosts, port: cable.port!, code: qr.code, fingerprint: qr.fingerprint));
    expect(paired.state, LinkState.connected);
    expect(await phone.catalog.stockOf(oil), 10);

    // ---- Phone off the shop network; sell 2.
    await cable.unplug();
    final saleId = (await phone.sales.recordSale(
            lines: [SaleLineInput(oil, 2, 18000)],
            payment: Payment.cash(36000),
            allowBelowCost: false))
        .saleId;
    var s = await client.syncNow();
    expect(s.state, LinkState.offline);
    expect(s.pending, 1);
    expect(await one(hubDb, 'SELECT count(*) AS n FROM sales'), 0);

    // ---- Phone app restarted: the invoice is still waiting.
    client.dispose();
    await phoneDb.close();
    phoneDb = AppDatabase(NativeDatabase(phoneFile));
    phone = Services(phoneDb);
    client = newClient(phoneDb);
    await client.refresh();
    expect(client.status.value.pending, 1);
    var history = await InvoiceService(phoneDb).recent();
    expect(history.single.id, saleId);
    expect(history.single.syncState, 'pending');

    // ---- Back on the network; the computer saves, the answer is lost.
    hub.dropAcksAfterSave = 1;
    await cable.plug();
    s = await client.syncNow();
    expect(hub.dropAcksAfterSave, 0, reason: 'the computer really cut the answer');
    expect(s.pending, 1, reason: 'no confirmation → still waiting on the phone');
    expect(
        (await (phoneDb.select(phoneDb.syncOutbox)..where((o) => o.saleId.equals(saleId)))
                .getSingle())
            .state,
        'pending');
    // ... while the computer already has it.
    expect(await one(hubDb, "SELECT count(*) AS n FROM sales WHERE id = '$saleId'"), 1);
    final savedMoves = await (hubDb.select(hubDb.stockMovements)
          ..where((m) => m.refId.equals(saleId)))
        .get();
    expect(savedMoves.fold<int>(0, (a, m) => a + m.qty), -2);

    // ---- Automatic resend (the phone's timer, no button pressed).
    final resent = (await phone.sync.pendingSalePayloads()).single;
    expect(resent['sale']['id'], saleId, reason: 'same id as the first send');
    await client.start();
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (!client.status.value.allSynced && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    client.dispose();
    expect(client.status.value.allSynced, isTrue, reason: 'confirmed on the resend');
    final entry = await (phoneDb.select(phoneDb.syncOutbox)
          ..where((o) => o.saleId.equals(saleId)))
        .getSingle();
    expect(entry.state, 'synced');
    expect(entry.syncedAt, isNotNull);

    // ---- Computer: one invoice with this id, its movements unchanged.
    Future<void> checkComputer(AppDatabase db) async {
      expect(await one(db, 'SELECT count(*) AS n FROM sales'), 1);
      expect(await one(db, "SELECT count(*) AS n FROM sales WHERE id = '$saleId'"), 1);
      expect(await one(db, "SELECT count(*) AS n FROM sale_lines WHERE sale_id = '$saleId'"), 1);
      final moves = await (db.select(db.stockMovements)..where((m) => m.refId.equals(saleId))).get();
      expect(moves.map((m) => m.id).toSet(), savedMoves.map((m) => m.id).toSet());
      expect(moves.fold<int>(0, (a, m) => a + m.qty), -2);
      expect(await CatalogService(db).stockOf(oil), 8);
      final inv = (await InvoiceService(db).recent()).single;
      expect(inv.deviceName, 'Samsung M36');
    }

    // ---- Phone: out of the queue, still in the invoices list.
    Future<void> checkPhone(AppDatabase db) async {
      expect(await one(db, "SELECT count(*) AS n FROM sync_outbox WHERE state = 'pending'"), 0);
      final h = (await InvoiceService(db).recent()).single;
      expect(h.id, saleId);
      expect(h.syncState, 'synced');
      expect(await one(db, "SELECT count(*) AS n FROM stock_movements WHERE kind = 'sale'"), 1);
      expect(await CatalogService(db).stockOf(oil), 8);
    }

    await checkComputer(hubDb);
    await checkPhone(phoneDb);

    // ---- Both apps closed and opened again, then sync again.
    await cable.unplug();
    await hub.stop();
    await hubDb.close();
    await phoneDb.close();

    hubDb = AppDatabase(NativeDatabase(hubFile));
    hub = SyncServer(hubDb, port: hubPort, discovery: false); // identity from its database
    await hub.start();
    expect(hub.fingerprint, qr.fingerprint, reason: 'same certificate after restart');
    await cable.plug();
    phoneDb = AppDatabase(NativeDatabase(phoneFile));
    client = newClient(phoneDb);
    for (var i = 0; i < 2; i++) {
      s = await client.syncNow();
      expect(s.state, LinkState.connected);
      expect(s.allSynced, isTrue);
    }
    await checkComputer(hubDb);
    await checkPhone(phoneDb);

    await cable.unplug();
    await hub.stop();
    await hubDb.close();
    await phoneDb.close();
    await dir.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 2)));
}

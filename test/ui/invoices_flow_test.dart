// Full sale cycle seen on the «الفواتير» screens of both devices, with the
// real HTTPS link between them on this machine.
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';
import 'package:mlk_sync_store/sync/hub_identity.dart';
import 'package:mlk_sync_store/sync/sync_client.dart';
import 'package:mlk_sync_store/sync/sync_server.dart';
import 'package:mlk_sync_store/ui/sales/invoices_page.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';

import 'helpers.dart';

Future<int> one(AppDatabase db, String sql) async =>
    (await db.customSelect(sql).getSingle()).read<int>('n');

void main() {
  testWidgets('offline sale on a linked phone → «بانتظار المزامنة» → back online → '
      '«تمت المزامنة», one invoice named after the phone on the computer, stock −2 only',
      timeout: const Timeout(Duration(seconds: 120)), (tester) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    // The test binding replaces HttpClient with a fake; this test needs the
    // real network stack (local machine only).
    final fakeHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = fakeHttp);

    final hubDb = AppDatabase(NativeDatabase.memory());
    final phoneDb = AppDatabase(NativeDatabase.memory());
    final hubServices = Services(hubDb);
    final client = SyncClient(phoneDb, useDiscovery: false, deviceName: 'Samsung M36');
    final phone = Services(phoneDb, client: client);
    late String charger;
    late SyncServer hub;
    late int port;

    await tester.runAsync(() async {
      charger = await hubServices.catalog.saveProduct(const ProductInput(
          nameAr: 'شاحن تجريبي', tierPrices: {PriceTier.retail: 150000}));
      final sup = await hubServices.catalog.addSupplier(name: 'مورد');
      await PurchaseService(hubDb)
          .recordPurchase(supplierId: sup, lines: [PurchaseLineInput(charger, 10, 100000)]);
      final identity = await HubIdentity.create();
      hub = SyncServer(hubDb, port: 0, identity: identity, discovery: false);
      await hub.start();
      port = hub.boundPort;
      final s = await client.pair(await hub.pairingInfo(hosts: ['127.0.0.1']));
      expect(s.state, LinkState.connected);
      expect(await phone.catalog.stockOf(charger), 10);

      // Network gone: sell 2 on the phone.
      await hub.stop();
      await phone.sales.recordSale(
          lines: [SaleLineInput(charger, 2, 150000)],
          payment: Payment.cash(300000),
          allowBelowCost: false);
      expect((await client.syncNow()).pending, 1);
    });

    await pumpPage(tester, phone, const InvoicesPage(), size: const Size(412, 900));
    expect(find.text('بانتظار المزامنة'), findsOneWidget);
    expect(find.text('تمت المزامنة'), findsNothing);

    // Network back; the first confirmation is lost, then two more rounds.
    await tester.runAsync(() async {
      hub = SyncServer(hubDb, port: port, identity: hub.identity, discovery: false);
      await hub.start();
      hub.dropAcksAfterSave = 1;
      expect((await client.syncNow()).pending, 1);
      expect((await client.syncNow()).allSynced, isTrue);
      expect((await client.syncNow()).allSynced, isTrue);
    });
    await settle(tester);
    expect(find.text('تمت المزامنة'), findsOneWidget);
    expect(find.text('بانتظار المزامنة'), findsNothing);

    // Computer: one invoice, named after the phone.
    await pumpPage(tester, hubServices, const InvoicesPage(), size: const Size(1280, 800));
    expect(find.byType(ListTile), findsOneWidget);
    expect(find.textContaining('Samsung M36'), findsOneWidget);
    expect(find.byIcon(Icons.smartphone), findsOneWidget);

    await tester.runAsync(() async {
      for (final db in [hubDb, phoneDb]) {
        expect(await one(db, 'SELECT count(*) AS n FROM sales'), 1);
        expect(
            await one(db,
                "SELECT count(*) AS n FROM stock_movements WHERE kind = 'sale' AND product_id = '$charger'"),
            1);
        expect(await CatalogService(db).stockOf(charger), 8, reason: 'only 2 pieces out');
      }
      expect(
          await one(hubDb,
              "SELECT -sum(qty) AS n FROM stock_movements WHERE kind = 'sale' AND product_id = '$charger'"),
          2);
      await hub.stop();
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}

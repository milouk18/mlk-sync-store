// What the «الفواتير» screens show at each step of a phone sale. The network
// part of the same cycle (offline, lost confirmation, resend over HTTPS) is
// tested end to end in test/sync/sync_flow_test.dart; here the computer's
// side is driven directly through the same store code the server runs.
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
import 'package:mlk_sync_store/sync/sync_client.dart';
import 'package:mlk_sync_store/sync/sync_store.dart';
import 'package:mlk_sync_store/ui/sales/invoices_page.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';

import 'helpers.dart';

Future<int> one(AppDatabase db, String sql) async =>
    (await db.customSelect(sql).getSingle()).read<int>('n');

void main() {
  testWidgets(
      'phone invoice: «بانتظار المزامنة» → sent twice → «تمت المزامنة»; '
      'computer: one invoice named after the phone, stock −2 only',
      timeout: const Timeout(Duration(seconds: 90)), (tester) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final hubDb = AppDatabase(NativeDatabase.memory());
    final phoneDb = AppDatabase(NativeDatabase.memory());
    final hub = Services(hubDb);
    final phone = Services(phoneDb, client: SyncClient(phoneDb, useDiscovery: false));
    late String charger, phoneId;

    await tester.runAsync(() async {
      charger = await hub.catalog.saveProduct(const ProductInput(
          nameAr: 'شاحن تجريبي', tierPrices: {PriceTier.retail: 150000}));
      final sup = await hub.catalog.addSupplier(name: 'مورد');
      await PurchaseService(hubDb)
          .recordPurchase(supplierId: sup, lines: [PurchaseLineInput(charger, 10, 100000)]);
      // Phone linked to this computer, with its catalog and stock.
      phoneId = await phone.sync.deviceId();
      await hubDb.into(hubDb.pairedDevices).insert(PairedDevicesCompanion.insert(
          id: phoneId, name: 'Samsung M36', tokenHash: 'x'));
      await const LinkSettings(
              hosts: ['127.0.0.1'], port: 1, fingerprint: '00', token: 't', hubId: 'h')
          .save(phoneDb);
      await phone.sync.applySnapshot(await hub.sync.buildSnapshot());
      // Network gone: sell 2.
      await phone.sales.recordSale(
          lines: [SaleLineInput(charger, 2, 150000)],
          payment: Payment.cash(300000),
          allowBelowCost: false);
      await phone.client!.refresh();
    });

    await pumpPage(tester, phone, const InvoicesPage(), size: const Size(412, 900));
    expect(find.text('بانتظار المزامنة'), findsOneWidget);
    expect(find.text('تمت المزامنة'), findsNothing);

    // Close the screen while the database is written from the real zone
    // (a live query of the fake test zone would hold the database lock).
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));

    // Back online: the computer saves it, the answer is lost, the phone
    // sends it again and the computer recognises it.
    await tester.runAsync(() async {
      final payload = (await phone.sync.pendingSalePayloads()).single;
      expect(await hub.sync.applySale(payload, phoneId), 'saved');
      expect(await phone.sync.pendingCount(), 1, reason: 'no confirmation yet');
      expect(await hub.sync.applySale(payload, phoneId), 'duplicate');
      await phone.sync.markSynced([payload['sale']['id'] as String]);
      await phone.sync.applySnapshot(await hub.sync.buildSnapshot());
    });
    await pumpPage(tester, phone, const InvoicesPage(), size: const Size(412, 900));
    expect(find.text('تمت المزامنة'), findsOneWidget);
    expect(find.text('بانتظار المزامنة'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));

    await pumpPage(tester, hub, const InvoicesPage(), size: const Size(1280, 800));
    expect(find.byType(ListTile), findsOneWidget);
    expect(find.textContaining('Samsung M36'), findsOneWidget);
    expect(find.byIcon(Icons.smartphone), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));

    await tester.runAsync(() async {
      for (final db in [hubDb, phoneDb]) {
        expect(await one(db, 'SELECT count(*) AS n FROM sales'), 1);
        expect(
            await one(db,
                "SELECT count(*) AS n FROM stock_movements WHERE kind = 'sale' AND product_id = '$charger'"),
            1);
        expect(await CatalogService(db).stockOf(charger), 8, reason: 'only 2 pieces out');
      }
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}

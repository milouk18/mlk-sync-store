// Copied into a checkout of an OLDER release by tool/make_old_data.sh and
// run there: it makes real shop data with that release's own code — a
// computer and a linked phone with one invoice already sent and one still
// waiting on the phone (computer off). Uses only APIs every release has.
import 'dart:convert';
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

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  test('make shop data with this release', () async {
    final out = Directory(Platform.environment['MLK_OLD_DATA_OUT']!)
      ..createSync(recursive: true);
    final hubDb = AppDatabase(NativeDatabase(File('${out.path}/computer.sqlite')));
    final cat = CatalogService(hubDb);
    final oil = await cat.saveProduct(const ProductInput(
        nameAr: 'زيت', barcodes: ['6130000000011'], tierPrices: {PriceTier.retail: 18000}));
    final sup = await cat.addSupplier(name: 'مورد الزيت');
    await PurchaseService(hubDb)
        .recordPurchase(supplierId: sup, lines: [PurchaseLineInput(oil, 10, 12000)]);
    final hub = SyncServer(hubDb, port: 0, identity: await HubIdentity.create(), discovery: false);
    await hub.start();

    final phoneDb = AppDatabase(NativeDatabase(File('${out.path}/phone.sqlite')));
    final client = SyncClient(phoneDb, useDiscovery: false, deviceName: 'Samsung M36');
    final qr = await hub.pairingInfo(hosts: ['127.0.0.1']);
    final linked = await client.pair(PairingInfo(
        hosts: qr.hosts, port: hub.boundPort, code: qr.code, fingerprint: qr.fingerprint));
    expect(linked.state, LinkState.connected);
    final phone = Services(phoneDb);
    Future<String> sell(int n) async => (await phone.sales.recordSale(
            lines: [SaleLineInput(oil, n, 18000)],
            payment: Payment.cash(n * 18000),
            allowBelowCost: true))
        .saleId;

    final sent = await sell(1);
    expect((await client.syncNow()).pending, 0);
    final port = hub.boundPort;
    await hub.stop(); // computer off
    final waiting = await sell(2);
    expect((await client.syncNow()).pending, 1);

    File('${out.path}/meta.json').writeAsStringSync(jsonEncode({
      'commit': Platform.environment['MLK_OLD_COMMIT'] ?? '?',
      'protocol': syncProtocol,
      'schema': hubDb.schemaVersion,
      'oil': oil,
      'sentSale': sent,
      'waitingSale': waiting,
      'hubPort': port,
    }));
    client.dispose();
    await phoneDb.close();
    await hubDb.close();
  });
}

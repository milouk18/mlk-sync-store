import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';
import 'package:mlk_sync_store/sync/sync_client.dart';
import 'package:mlk_sync_store/sync/sync_store.dart';
import 'package:mlk_sync_store/ui/products/product_list_page.dart';
import 'package:mlk_sync_store/ui/sales/invoices_page.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';

import 'helpers.dart';

Future<Services> phone(WidgetTester tester, {required bool linked}) async {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final db = AppDatabase(NativeDatabase.memory());
  final client = SyncClient(db, useDiscovery: false);
  final s = Services(db, client: client);
  await tester.runAsync(() async {
    final p = await s.catalog.saveProduct(
        const ProductInput(nameAr: 'زيت', tierPrices: {PriceTier.retail: 18000}));
    if (linked) {
      await const LinkSettings(
              hosts: ['127.0.0.1'], port: 1, fingerprint: '00', token: 't', hubId: 'h')
          .save(db);
    }
    await s.sales.recordSale(
        lines: [SaleLineInput(p, 1, 18000)],
        payment: Payment.cash(18000),
        allowBelowCost: true);
    await client.refresh();
  });
  return s;
}

void main() {
  testWidgets('linked phone: products can be added (sent to the computer), invoice waits',
      timeout: const Timeout(Duration(seconds: 60)), (tester) async {
    final s = await phone(tester, linked: true);
    await pumpPage(tester, s, const ProductListPage(), size: const Size(412, 900));
    expect(find.byType(FloatingActionButton), findsOneWidget);
    expect(find.textContaining('تُرسل تلقائيًا إلى حاسوب المحل'), findsOneWidget);

    await pumpPage(tester, s, const InvoicesPage(), size: const Size(412, 900));
    expect(find.byIcon(Icons.cloud_upload_outlined), findsOneWidget);
    expect(find.textContaining('هذا الجهاز'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('phone not linked: products can be added, invoice has no sync mark',
      timeout: const Timeout(Duration(seconds: 60)), (tester) async {
    final s = await phone(tester, linked: false);
    await pumpPage(tester, s, const ProductListPage(), size: const Size(412, 900));
    expect(find.byType(FloatingActionButton), findsOneWidget);
    expect(find.textContaining('تُرسل تلقائيًا إلى حاسوب المحل'), findsNothing);

    await pumpPage(tester, s, const InvoicesPage(), size: const Size(412, 900));
    expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);
    expect(find.byIcon(Icons.receipt_long_outlined), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}

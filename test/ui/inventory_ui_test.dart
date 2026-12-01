import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/inventory_service.dart';
import 'package:mlk_sync_store/sync/sync_store.dart';
import 'package:mlk_sync_store/ui/inventory/inventory_page.dart';
import 'package:mlk_sync_store/ui/products/product_list_page.dart';
import 'package:mlk_sync_store/ui/sales/sale_page.dart';

import 'helpers.dart';

void main() {
  testWidgets('computer: a product sent by the phone appears in the open list by itself',
      timeout: const Timeout(Duration(seconds: 60)), (tester) async {
    final s = newServices();
    await pumpPage(tester, s, const ProductListPage());
    expect(find.text('زيت'), findsNothing);

    await tester.runAsync(() async {
      // The phone's change, exactly as it travels.
      final phoneDb = AppDatabase(NativeDatabase.memory());
      final sent = <Map<String, dynamic>>[];
      final phone = InventoryService(phoneDb, onOp: (id, kind, p, payload, at) async {
        sent.add({'id': id, 'kind': kind, 'payload': payload});
      });
      final oil = await phone.createProduct(
          const ProductInput(nameAr: 'زيت', tierPrices: {PriceTier.retail: 18000}));
      await phone.moveStock(oil, 10);
      for (final op in sent) {
        expect((await SyncStore(s.db).applyOp(op, 'phone-1'))['status'], 'saved');
      }
      await phoneDb.close();
    });
    await tester.pump(const Duration(milliseconds: 300));
    await settle(tester);
    expect(find.text('زيت'), findsOneWidget, reason: 'no reopening, no «مزامنة الآن»');
    expect(find.text('10'), findsOneWidget, reason: 'its stock');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('sale: unknown code shows the number read (leading zeros) and adds a product with it',
      timeout: const Timeout(Duration(seconds: 60)), (tester) async {
    final s = newServices();
    await pumpPage(tester, s, const SalePage());
    await tester.enterText(find.byKey(const Key('scan')), '0012345678');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);

    expect(tester.widget<SelectableText>(find.byKey(const Key('unknownCodeValue'))).data,
        '0012345678');
    await tester.tap(find.byKey(const Key('addWithCode')));
    await settle(tester);
    expect(find.widgetWithText(TextFormField, '0012345678'), findsOneWidget,
        reason: 'barcode already filled, as text');
    await tester.enterText(find.widgetWithText(TextFormField, 'الاسم بالعربية'), 'حليب');
    await tester.enterText(find.widgetWithText(TextFormField, 'تجزئة'), '120');
    await tester.tap(find.text('حفظ'));
    await settle(tester);

    expect(find.text('حليب'), findsOneWidget, reason: 'added to the sale');
    final found = await tester.runAsync(() => s.catalog.findByBarcode('0012345678'));
    expect(found!.product.nameAr, 'حليب');
    expect(await tester.runAsync(() => s.catalog.findByBarcode('12345678')), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('inventory: count by barcode, difference shown, approved → stock 7',
      timeout: const Timeout(Duration(seconds: 60)), (tester) async {
    final s = newServices();
    late String oil;
    await tester.runAsync(() async {
      oil = await s.inventory.createProduct(const ProductInput(
          nameAr: 'زيت', barcodes: ['0012345'], tierPrices: {PriceTier.retail: 18000}));
      await s.inventory.moveStock(oil, 8);
    });
    await pumpPage(tester, s, const InventoryPage());
    expect(find.byKey(const Key('stockReport')), findsOneWidget);

    await tester.tap(find.byKey(const Key('countTab')));
    await tester.pump(const Duration(milliseconds: 600)); // tab animation
    await settle(tester);
    await tester.tap(find.byKey(const Key('startCount')));
    await settle(tester);

    await tester.enterText(find.byKey(const Key('countSearch')), '0012345');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    await tester.enterText(find.byKey(const Key('countedQty')), '7');
    await tester.tap(find.byKey(const Key('countedOk')));
    await settle(tester);
    expect(tester.widget<Text>(find.byKey(Key('diff_$oil'))).data, '-1');

    await tester.tap(find.byKey(const Key('commitCount')));
    await settle(tester);
    await tester.tap(find.text('اعتماد الجرد').last);
    await settle(tester);
    expect(await tester.runAsync(() => s.inventory.stockOf(oil)), 7);
    final moves = await tester.runAsync(() =>
        (s.db.select(s.db.stockMovements)..where((m) => m.kind.equals('count'))).get());
    expect(moves!.single.qty, -1);
    expect(find.byKey(const Key('startCount')), findsOneWidget, reason: 'count closed');

    await tester.tap(find.byKey(const Key('historyTab')));
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
    expect(find.text('معتمد'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('keys: scanner Enter on the sale field still works', (tester) async {
    // Guard: the USB reader path is unchanged by the camera button.
    final s = newServices();
    await tester.runAsync(() => s.catalog.saveProduct(const ProductInput(
        nameAr: 'قهوة', barcodes: ['0613000000017'], tierPrices: {PriceTier.retail: 23000})));
    await pumpPage(tester, s, const SalePage());
    await tester.enterText(find.byKey(const Key('scan')), '0613000000017');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('قهوة'), findsOneWidget);
    expect(find.byKey(const Key('cameraScan')), findsNothing, reason: 'no camera on the computer');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}

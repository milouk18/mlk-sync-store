import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
import 'package:mlk_sync_store/ui/inventory/inventory_page.dart';
import 'package:mlk_sync_store/ui/sales/sale_page.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';

import 'helpers.dart';

void main() {
  late String oil, coffee;

  Future<Services> seed(WidgetTester tester) async {
    final s = newServices();
    await tester.runAsync(() async {
      oil = await s.catalog.saveProduct(const ProductInput(
        nameAr: 'زيت',
        barcodes: ['6130000000011'],
        tierPrices: {PriceTier.retail: 18000},
      ));
      coffee = await s.catalog.saveProduct(const ProductInput(
        nameAr: 'قهوة',
        barcodes: ['6130000000028'],
        tierPrices: {PriceTier.retail: 23000},
      ));
      final ayoub = await s.catalog.addSupplier(name: 'أيوب');
      await s.purchases.recordPurchase(supplierId: ayoub, lines: [
        PurchaseLineInput(oil, 10, 12000),
        PurchaseLineInput(coffee, 5, 15000),
      ]);
    });
    return s;
  }

  testWidgets('sale: code with Arabic digits, code ended by Tab, archived refused',
      (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage());

    // Arabic keyboard / scanner in Arabic mode
    await tester.enterText(find.byKey(const Key('scan')), '٦١٣٠٠٠٠٠٠٠٠١١');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('زيت'), findsOneWidget);

    // scanner that ends with Tab instead of Enter
    await tester.enterText(find.byKey(const Key('scan')), '6130000000028');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await settle(tester);
    expect(find.text('قهوة'), findsOneWidget);
    final field = tester.widget<TextField>(find.byKey(const Key('scan')));
    expect(field.controller!.text, isEmpty);

    // archived product cannot be sold
    await tester.runAsync(() => s.catalog.setArchived(coffee, true));
    await tester.enterText(find.byKey(const Key('scan')), '6130000000028');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('هذا المنتج مؤرشف، أرجعه من «المنتجات» لبيعه'), findsOneWidget);

    await tester.runAsync(() => s.db.close());
  });

  testWidgets('inventory: monthly closing 10, physical count 7 → 7, weekly/yearly views',
      (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const InventoryPage(), size: const Size(1280, 1400));

    expect(find.text('الجرد حسب الفترة'), findsOneWidget);
    expect(find.byKey(Key('closing-$oil')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(Key('closing-$oil'))).data, '10');

    await tester.tap(find.byKey(Key('count-$oil')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('countQty')), '7');
    await tester.tap(find.byKey(const Key('countSave')));
    await settle(tester);
    expect(tester.widget<Text>(find.byKey(Key('closing-$oil'))).data, '7');
    expect(await tester.runAsync(() => s.inventory.stockOf(oil)), 7);

    await tester.tap(find.text('أسبوعي'));
    await settle(tester);
    expect(tester.widget<Text>(find.byKey(Key('closing-$oil'))).data, '7');
    await tester.tap(find.text('سنوي'));
    await settle(tester);
    expect(tester.widget<Text>(find.byKey(Key('closing-$oil'))).data, '7');

    await tester.runAsync(() => s.db.close());
  });

  testWidgets('sale: edit quantity and price of a line before confirming', (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage());
    await tester.enterText(find.byKey(const Key('scan')), '6130000000011');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    await tester.tap(find.byKey(const Key('editLine-0')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('lineQty')), '3');
    await tester.enterText(find.byKey(const Key('linePrice')), '170');
    await tester.tap(find.byKey(const Key('lineSave')));
    await settle(tester);
    expect(find.text('3 × 170 دج'), findsOneWidget);
    expect(find.text('510 دج'), findsWidgets);
    await tester.runAsync(() => s.db.close());
  });

  testWidgets('sale: unknown scanned code offers to add the product with it', (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage());
    await tester.enterText(find.byKey(const Key('scan')), '0012345678905');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.textContaining('0012345678905'), findsWidgets);
    expect(find.text('هذا الباركود غير مسجّل. هل تريد إضافة منتج جديد به؟'), findsOneWidget);
    await tester.tap(find.text('منتج جديد').last);
    await settle(tester);
    // The new product form opens with the code, leading zeros kept.
    final field = tester.widget<TextFormField>(find.byKey(const Key('barcodeField-0')));
    expect(field.controller!.text, '0012345678905');
    expect(find.text('باركود صحيح'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('nameAr')), 'حليب');
    await tester.tap(find.byKey(const Key('saveProduct')));
    await settle(tester);
    expect(find.text('حليب'), findsOneWidget, reason: 'added to the cart after saving');
    final v = await tester.runAsync(() => s.catalog.findByBarcode('0012345678905'));
    expect(v!.product.nameAr, 'حليب');
    await tester.runAsync(() => s.db.close());
  });
}

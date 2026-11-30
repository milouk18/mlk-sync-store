import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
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
        tierPrices: {PriceTier.retail: 18000, PriceTier.wholesale: 16000},
      ));
      coffee = await s.catalog.saveProduct(const ProductInput(
        nameAr: 'قهوة',
        barcodes: ['6130000000028'],
        tierPrices: {PriceTier.retail: 23000},
      ));
      final ayoub = await s.catalog.addSupplier(name: 'أيوب');
      await s.purchases.recordPurchase(supplierId: ayoub, lines: [
        PurchaseLineInput(oil, 20, 12000),
        PurchaseLineInput(coffee, 10, 24000),
      ]);
    });
    return s;
  }

  Future<void> scanCode(WidgetTester tester, String code) async {
    await tester.enterText(find.byKey(const Key('scan')), code);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
  }

  testWidgets('scanning adds a line at retail price; + adds one', (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage());

    await scanCode(tester, '6130000000011');
    expect(find.text('زيت'), findsOneWidget);
    expect(find.byKey(const Key('total')), findsOneWidget);
    expect(find.text('180 دج'), findsWidgets);

    await tester.sendKeyEvent(LogicalKeyboardKey.numpadAdd);
    await tester.pump();
    expect(find.text('360 دج'), findsWidgets);

    // Scanning the same product again adds one more.
    await scanCode(tester, '6130000000011');
    expect(find.text('540 دج'), findsWidgets);
    await tester.runAsync(() => s.db.close());
  });

  testWidgets('F8 cycles payment; card shows the TPE reference field',
      (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage());
    expect(find.byKey(const Key('cardRef')), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.f8);
    await tester.pump();
    expect(find.byKey(const Key('cardRef')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.f8); // debt
    await tester.pump();
    expect(find.byKey(const Key('cardRef')), findsNothing);
    expect(find.text('الزبون'), findsOneWidget);
    await tester.runAsync(() => s.db.close());
  });

  testWidgets('F9 confirms the sale and focus returns to the barcode field',
      (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage());
    await scanCode(tester, '6130000000011');

    await tester.sendKeyEvent(LogicalKeyboardKey.f9);
    await settle(tester);

    expect(find.text('تم البيع'), findsOneWidget);
    expect(find.text('زيت'), findsNothing);
    final field = tester.widget<TextField>(find.byKey(const Key('scan')));
    expect(field.focusNode!.hasFocus, isTrue);

    late int stock;
    await tester.runAsync(() async => stock = await s.catalog.stockOf(oil));
    expect(stock, 19);
    await tester.runAsync(() => s.db.close());
  });

  testWidgets('below-cost line is flagged and needs confirmation',
      (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage());
    await scanCode(tester, '6130000000028'); // coffee 230 < cost 240

    expect(find.textContaining('سعر البيع أقل من سعر الشراء'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.f9);
    await settle(tester);
    expect(find.text('بيع بخسارة؟'), findsOneWidget);

    await tester.tap(find.text('البيع رغم ذلك'));
    await settle(tester);
    expect(find.text('تم البيع'), findsOneWidget);

    late int stock;
    await tester.runAsync(() async => stock = await s.catalog.stockOf(coffee));
    expect(stock, 9);
    await tester.runAsync(() => s.db.close());
  });
}

// The redesigned cashier: keyboard-only selling, held invoices, several
// open invoices, discount, partial payment on credit, at the screen sizes
// shops use.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
import 'package:mlk_sync_store/ui/pos/pos_model.dart';
import 'package:mlk_sync_store/ui/sales/sale_page.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';
import 'package:mlk_sync_store/ui/shortcuts/shortcuts.dart';

import 'helpers.dart';

void main() {
  late String oil, coffee;

  Future<Services> seed(WidgetTester tester) async {
    final s = newServices();
    await tester.runAsync(() async {
      oil = await s.catalog.saveProduct(const ProductInput(
        nameAr: 'زيت',
        nameFr: 'Oil',
        barcodes: ['6130000000011'],
        tierPrices: {PriceTier.retail: 18000, PriceTier.wholesale: 16000},
      ));
      coffee = await s.catalog.saveProduct(const ProductInput(
        nameAr: 'قهوة',
        nameFr: 'Coffee',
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

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k, {bool ctrl = false}) async {
    if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(k);
    if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
  }

  Future<int> stock(WidgetTester tester, Services s, String id) async =>
      (await tester.runAsync(() => s.catalog.stockOf(id)))!;

  Future<int> salesCount(WidgetTester tester, Services s) async =>
      (await tester.runAsync(() => s.db.select(s.db.sales).get()))!.length;

  String totalText(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('total'))).data!;

  for (final size in const [Size(1024, 768), Size(1366, 768), Size(1920, 1080)]) {
    testWidgets('keyboard only, ${size.width.toInt()}×${size.height.toInt()}: scan, +, F3 qty, F10 pay',
        (tester) async {
      final s = await seed(tester);
      await pumpPage(tester, s, const SalePage(), size: size);
      expect(tester.takeException(), isNull, reason: 'no overflow at this size');

      await scanCode(tester, '6130000000011');
      expect(find.text('زيت'), findsOneWidget);
      expect(totalText(tester), '180 دج');

      await key(tester, LogicalKeyboardKey.numpadAdd); // empty barcode field: + adds one
      expect(totalText(tester), '360 دج');

      await key(tester, LogicalKeyboardKey.f3); // quantity
      await tester.enterText(find.byKey(const Key('lineQty')), '3');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(totalText(tester), '540 دج');

      await key(tester, LogicalKeyboardKey.f10); // pay & confirm
      expect(find.text('تم البيع'), findsOneWidget);
      expect(await stock(tester, s, oil), 17);
      expect(tester.widget<TextField>(find.byKey(const Key('scan'))).focusNode!.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() => s.db.close());
    });
  }

  testWidgets('pressing F10 many times records one invoice', (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage());
    await scanCode(tester, '6130000000011');
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await settle(tester);
    expect(await salesCount(tester, s), 1);
    expect(await stock(tester, s, oil), 19);
    await tester.runAsync(() => s.db.close());
  });

  testWidgets('Delete in the barcode field with text edits the text, not the invoice', (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage());
    await scanCode(tester, '6130000000011');
    await tester.enterText(find.byKey(const Key('scan')), '61');
    await key(tester, LogicalKeyboardKey.delete);
    expect(find.text('زيت'), findsOneWidget, reason: 'line kept while typing');
    await tester.enterText(find.byKey(const Key('scan')), '');
    await key(tester, LogicalKeyboardKey.delete);
    expect(find.text('زيت'), findsNothing, reason: 'empty field: Delete removes the line');
    await tester.runAsync(() => s.db.close());
  });

  testWidgets('cash received shows the change; paid less needs a customer, rest on credit', (tester) async {
    final s = await seed(tester);
    late String karim;
    await tester.runAsync(() async => karim = await s.customers.addCustomer(name: 'كريم'));
    await pumpPage(tester, s, const SalePage());
    await scanCode(tester, '6130000000011');

    await tester.enterText(find.byKey(const Key('paid')), '200');
    await settle(tester);
    expect(tester.widget<Text>(find.byKey(const Key('changeAmount'))).data, '20 دج');

    await tester.enterText(find.byKey(const Key('paid')), '100');
    await settle(tester);
    await key(tester, LogicalKeyboardKey.f10);
    // No customer yet: the picker opens.
    expect(find.byKey(const Key('customerSearch')), findsOneWidget);
    await tester.tap(find.text('كريم'));
    await settle(tester);
    expect(find.text('تم البيع'), findsOneWidget);
    expect(await tester.runAsync(() => s.customers.balanceOf(karim)), 8000);
    await tester.runAsync(() => s.db.close());
  });

  testWidgets('F6 discount lowers the price; F7 holds, F8 brings it back after a restart', (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage());
    await scanCode(tester, '6130000000011');
    await key(tester, LogicalKeyboardKey.f6);
    await tester.enterText(find.byKey(const Key('discountValue')), '30');
    await tester.tap(find.byKey(const Key('discountSave')));
    await settle(tester);
    expect(totalText(tester), '150 دج');

    await key(tester, LogicalKeyboardKey.f7); // hold
    expect(find.text('زيت'), findsNothing);
    final held = await tester.runAsync(() => HeldInvoices(s.db).list());
    expect(held, hasLength(1));

    // A new cashier screen (app closed and opened again).
    await pumpPage(tester, s, const SizedBox());
    await pumpPage(tester, s, const SalePage());
    await key(tester, LogicalKeyboardKey.f8);
    await tester.tap(find.byKey(const Key('held-0')));
    await settle(tester);
    expect(find.text('زيت'), findsOneWidget);
    expect(totalText(tester), '150 دج', reason: 'discount kept');

    await key(tester, LogicalKeyboardKey.f10);
    expect(find.text('تم البيع'), findsOneWidget);
    expect(await tester.runAsync(() => HeldInvoices(s.db).list()), isEmpty, reason: 'sold: no longer held');
    await tester.runAsync(() => s.db.close());
  });

  testWidgets('F2 opens a second invoice; each keeps its own lines', (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage(), size: const Size(1366, 768));
    await scanCode(tester, '6130000000011');
    await key(tester, LogicalKeyboardKey.f2);
    expect(find.byKey(const Key('ticket-1')), findsOneWidget);
    expect(find.text('زيت'), findsNothing);
    await scanCode(tester, '6130000000028');
    expect(find.text('قهوة'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ticket-0')));
    await settle(tester);
    expect(find.text('زيت'), findsOneWidget);
    expect(find.text('قهوة'), findsNothing);
    await tester.runAsync(() => s.db.close());
  });

  testWidgets('Ctrl+Delete cancels the invoice after confirmation', (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage());
    await scanCode(tester, '6130000000011');
    await key(tester, LogicalKeyboardKey.delete, ctrl: true);
    await tester.tap(find.text('إلغاء الفاتورة').last);
    await settle(tester);
    expect(find.text('زيت'), findsNothing);
    expect(await salesCount(tester, s), 0);
    await tester.runAsync(() => s.db.close());
  });

  testWidgets('F1 search by name, Enter picks the product', (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage());
    await key(tester, LogicalKeyboardKey.f1);
    await tester.enterText(find.byKey(const Key('productSearch')), 'قهو');
    await settle(tester);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('قهوة'), findsOneWidget);
    await tester.runAsync(() => s.db.close());
  });

  testWidgets('below-cost line is flagged and needs confirmation', (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage());
    await scanCode(tester, '6130000000028'); // coffee 230 < cost 240
    expect(find.textContaining('سعر البيع أقل من سعر الشراء'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.f10);
    expect(find.text('بيع بخسارة؟'), findsOneWidget);
    await tester.tap(find.text('البيع رغم ذلك'));
    await settle(tester);
    expect(find.text('تم البيع'), findsOneWidget);
    expect(await stock(tester, s, coffee), 9);
    await tester.runAsync(() => s.db.close());
  });

  testWidgets('a changed shortcut works and the old one no longer does', (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage());
    await tester.runAsync(() async {
      await s.ui.ensureLoaded();
      await s.ui.shortcuts.set(PosAction.pay, null);
      await s.ui.shortcuts.set(PosAction.pay, const KeyCombo(LogicalKeyboardKey.keyK, ctrl: true));
    });
    await settle(tester);
    await scanCode(tester, '6130000000011');
    await key(tester, LogicalKeyboardKey.f10);
    expect(await salesCount(tester, s), 0, reason: 'F10 turned off');
    await key(tester, LogicalKeyboardKey.keyK, ctrl: true);
    expect(await salesCount(tester, s), 1);
    await tester.runAsync(() => s.db.close());
  });

  testWidgets('phone size: every button reachable, sale with the big pay button', (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage(), size: const Size(412, 900));
    expect(tester.takeException(), isNull);
    await scanCode(tester, '6130000000011');
    await tester.ensureVisible(find.byKey(const Key('payButton')));
    await tester.tap(find.byKey(const Key('payButton')));
    await settle(tester);
    expect(find.text('تم البيع'), findsOneWidget);
    await tester.runAsync(() => s.db.close());
  });

  testWidgets('English: left to right, English texts', (tester) async {
    final s = await seed(tester);
    await pumpPage(tester, s, const SalePage(), lang: 'en');
    expect(Directionality.of(tester.element(find.byType(SalePage))), TextDirection.ltr);
    await scanCode(tester, '6130000000011');
    expect(find.text('Oil'), findsOneWidget);
    expect(find.text('Pay & confirm'), findsWidgets);
    expect(totalText(tester), '180 DA');
    await tester.runAsync(() => s.db.close());
  });
}

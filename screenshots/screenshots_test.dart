// Real screenshots of the app, rendered by CI with the approved font.
// Run: flutter test --update-goldens screenshots/   (fonts in screenshots/fonts)
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show debugDisableShadows;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/main.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';

const font = 'IBMPlexSansArabic';
const desktop = Size(1280, 800);
const phone = Size(412, 915);

Future<void> loadFonts() async {
  const dir = 'screenshots/fonts';
  ByteData bytes(String f) =>
      ByteData.sublistView(File('$dir/$f').readAsBytesSync());
  final plex = FontLoader(font);
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    plex.addFont(Future.value(bytes('IBMPlexSansArabic-$w.ttf')));
  }
  await plex.load();
  final icons = FontLoader('MaterialIcons')
    ..addFont(Future.value(bytes('MaterialIcons-Regular.otf')));
  await icons.load();
}

Future<Services> seed() async {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final s = Services(AppDatabase(NativeDatabase.memory()));
  final c = s.catalog;
  final ayoub = await c.addSupplier(name: 'أيوب', phone: '0550 12 34 56', whatsapp: '0550123456');
  final hossam = await c.addSupplier(name: 'حسام', phone: '0661 22 33 44', viber: '0661223344');
  final khaled = await c.addSupplier(name: 'خالد', email: 'khaled@example.com');

  Future<String> product(String name, String code, Map<PriceTier, int> prices,
          {bool expiry = false, int minStock = 5}) =>
      c.saveProduct(ProductInput(
          nameAr: name,
          barcodes: [code],
          tierPrices: prices,
          tracksExpiry: expiry,
          minStock: minStock));

  final oil = await product('زيت مائدة 5 لتر', '6130000000011',
      {PriceTier.retail: 18000, PriceTier.semiWholesale: 16500, PriceTier.wholesale: 15500});
  final sugar = await product('سكر 1 كغ', '6130000000028',
      {PriceTier.retail: 11000, PriceTier.wholesale: 9500});
  final milk = await product('حليب 1 لتر', '6130000000035',
      {PriceTier.retail: 12000}, expiry: true);
  final coffee = await product('قهوة 250 غ', '6130000000042', {PriceTier.retail: 23000});
  final rice = await product('أرز 1 كغ', '6130000000059', {PriceTier.retail: 15000}, minStock: 10);

  await c.setSupplierPrice(oil, ayoub, 12000);
  await c.setSupplierPrice(oil, khaled, 15000);
  await c.setSupplierPrice(sugar, ayoub, 8500);
  await c.setSupplierPrice(sugar, hossam, 8000);
  await c.setSupplierPrice(rice, khaled, 11000);

  final p = s.purchases;
  final lastWeek = DateTime.now().subtract(const Duration(days: 2));
  await p.recordPurchase(supplierId: hossam, at: lastWeek, lines: [
    PurchaseLineInput(oil, 20, 12500),
    PurchaseLineInput(sugar, 40, 8000),
    PurchaseLineInput(coffee, 10, 24000),
    PurchaseLineInput(milk, 30, 9000,
        expiresOn: DateTime.now().add(const Duration(days: 10))),
  ]);
  await p.recordPurchase(
      supplierId: khaled, at: lastWeek, lines: [PurchaseLineInput(rice, 8, 11000)]);
  await s.sales.recordSale(
    lines: [SaleLineInput(oil, 1, 18000)],
    payment: Payment.cash(18000),
    allowBelowCost: false,
  );
  return s;
}

Future<void> settle(WidgetTester tester) async {
  // Each database call needs a real async step, and a screen can make
  // dozens of them in a row: give it plenty of rounds.
  for (var i = 0; i < 80; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<Services> openApp(WidgetTester tester, Size size, double ratio) async {
  tester.view.physicalSize = size * ratio;
  tester.view.devicePixelRatio = ratio;
  addTearDown(tester.view.reset);
  late Services s;
  await tester.runAsync(() async => s = await seed());
  await tester.pumpWidget(MlkSyncStoreApp(services: s, fontFamily: font));
  await settle(tester);
  return s;
}

Future<void> scan(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const Key('scan')), text);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await settle(tester);
}

Future<void> shot(WidgetTester tester, String name) async {
  await expectLater(
      find.byType(MlkSyncStoreApp), matchesGoldenFile('shots/$name.png'));
}

void main() {
  setUpAll(loadFonts);
  // Real shadows (tests draw them as black outlines by default).
  setUp(() => debugDisableShadows = false);
  tearDown(() => debugDisableShadows = true);

  testWidgets('sale desktop', (tester) async {
    await openApp(tester, desktop, 1);
    await scan(tester, '6130000000011');
    await scan(tester, '6130000000011');
    await scan(tester, '6130000000028');
    await scan(tester, 'حليب');
    await scan(tester, 'قهوة');
    await tester.sendKeyEvent(LogicalKeyboardKey.f8);
    await settle(tester);
    await shot(tester, '1-sale-desktop');
  });

  testWidgets('product detail desktop', (tester) async {
    await openApp(tester, desktop, 1);
    await tester.tap(find.text('المنتجات').first);
    await settle(tester);
    await shot(tester, '2-products-desktop');
    await tester.tap(find.text('زيت مائدة 5 لتر'));
    await settle(tester);
    await shot(tester, '3-product-detail-desktop');
  });

  testWidgets('phone screens', (tester) async {
    await openApp(tester, phone, 2);
    await scan(tester, 'زيت');
    await scan(tester, 'سكر');
    await shot(tester, '4-sale-phone');

    await tester.tap(find.text('المنتجات').first);
    await settle(tester);
    await shot(tester, '5-products-phone');

    await tester.tap(find.text('الشراء').first);
    await settle(tester);
    await tester.tap(find.text('اختر المورد'));
    await settle(tester);
    await tester.tap(find.text('حسام').last);
    await settle(tester);
    await tester.enterText(find.byType(TextField).first, 'زيت');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    await tester.enterText(find.byType(TextField).first, 'قهوة');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    await shot(tester, '6-purchase-phone');

    await tester.tap(find.text('الموردون').first);
    await settle(tester);
    await shot(tester, '7-suppliers-phone');
  });

  testWidgets('inventory screens', (tester) async {
    final s = await openApp(tester, desktop, 1);
    await tester.tap(find.text('الجرد').first);
    await settle(tester);
    await shot(tester, '8-inventory-report-desktop');

    // A count in progress: oil one missing, coffee one extra.
    await tester.runAsync(() async {
      final inv = s.inventory;
      final all = await s.catalog.searchProducts('');
      String id(String name) => all.firstWhere((v) => v.product.nameAr == name).product.id;
      final c = await inv.startCount();
      await inv.setCounted(c, id('زيت مائدة 5 لتر'), 18);
      await inv.setCounted(c, id('سكر 1 كغ'), 40);
      await inv.setCounted(c, id('قهوة 250 غ'), 11);
    });
    await tester.tap(find.text('جرد فعلي').first);
    await settle(tester);
    await shot(tester, '9-inventory-count-desktop');
  });

  testWidgets('inventory phone screens', (tester) async {
    await openApp(tester, phone, 2);
    await tester.tap(find.text('المنتجات').first);
    await settle(tester);
    await tester.tap(find.text('زيت مائدة 5 لتر'));
    await settle(tester);
    await shot(tester, '10-product-stock-actions-phone');

    await tester.tap(find.byKey(const Key('stockOut')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('moveQty')), '2');
    await settle(tester);
    await shot(tester, '11-stock-out-phone');
    await tester.tap(find.byKey(const Key('moveOk')));
    await settle(tester);
    await tester.pageBack();
    await settle(tester);

    await tester.tap(find.text('الجرد').first);
    await settle(tester);
    await shot(tester, '12-inventory-report-phone');
  });
}

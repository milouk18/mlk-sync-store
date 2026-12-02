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
import 'package:mlk_sync_store/services/cash_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';
import 'package:mlk_sync_store/domain/permissions.dart';
import 'package:mlk_sync_store/ui/appearance.dart';
import 'package:mlk_sync_store/ui/locale_controller.dart';
import 'package:mlk_sync_store/ui/prefs.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';
import 'package:mlk_sync_store/ui/settings/settings_page.dart';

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

/// Customers with debts, payments, a drawer and expenses (Pro v1 phase 1).
Future<void> seedPro(Services s) async {
  final products = await s.db.select(s.db.products).get();
  String id(String name) => products.firstWhere((p) => p.nameAr == name).id;
  final oil = id('زيت مائدة 5 لتر'), sugar = id('سكر 1 كغ'), coffee = id('قهوة 250 غ');
  final now = DateTime.now();
  await s.cash.open(500000, at: now.subtract(const Duration(hours: 3)));
  final karim = await s.customers.addCustomer(name: 'كريم بوزيد', phone: '0555 12 34 56');
  final samir = await s.customers.addCustomer(name: 'سمير حداد', phone: '0661 98 76 54');
  await s.customers.addCustomer(name: 'نادية', phone: '0770 11 22 33');
  await s.sales.recordSale(
      lines: [SaleLineInput(oil, 2, 18000), SaleLineInput(coffee, 1, 23000)],
      payment: Payment.debt(59000, customerId: karim),
      allowBelowCost: true,
      at: now.subtract(const Duration(days: 5)));
  await s.customers.recordPayment(karim, 20000, note: 'نقدًا', at: now.subtract(const Duration(days: 2)));
  await s.sales.recordSale(
      lines: [SaleLineInput(sugar, 5, 11000)],
      payment: Payment.debt(55000, customerId: samir),
      allowBelowCost: true,
      at: now.subtract(const Duration(hours: 2)));
  await s.sales.recordSale(
      lines: [SaleLineInput(sugar, 3, 11000), SaleLineInput(coffee, 2, 23000)],
      payment: Payment.cash(79000),
      allowBelowCost: true,
      at: now.subtract(const Duration(hours: 1)));
  await s.cash.addEntry(kind: CashService.expense, category: 'كهرباء', amountCentimes: 250000);
  await s.cash.addEntry(kind: CashService.expense, category: 'نقل', amountCentimes: 30000);
  await s.cash.addEntry(kind: CashService.income, category: 'شحن رصيد', amountCentimes: 15000);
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

Future<Services> openApp(WidgetTester tester, Size size, double ratio, {bool pro = false}) async {
  tester.view.physicalSize = size * ratio;
  tester.view.devicePixelRatio = ratio;
  addTearDown(tester.view.reset);
  late Services s;
  await tester.runAsync(() async {
    s = await seed();
    if (pro) await seedPro(s);
  });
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
  // Real shadows (tests draw them as black outlines by default), set back
  // before the test ends (newer Flutter checks it).
  debugDisableShadows = false;
  await tester.pump();
  try {
    await expectLater(
        find.byType(MlkSyncStoreApp), matchesGoldenFile('shots/$name.png'));
  } finally {
    debugDisableShadows = true;
    await tester.pump();
  }
}

Future<void> open(WidgetTester tester, String homeKey) async {
  await tester.tap(find.text('الرئيسية').first);
  await settle(tester);
  await tester.tap(find.byKey(Key(homeKey)));
  await settle(tester);
}

void main() {
  setUpAll(loadFonts);

  for (final (size, name) in [
    (const Size(1366, 768), '01-cashier-1366x768'),
    (const Size(1920, 1080), '02-cashier-1920x1080'),
    (const Size(1024, 768), '03-cashier-1024x768'),
  ]) {
    testWidgets('cashier $name', (tester) async {
      await openApp(tester, size, 1, pro: true);
      await scan(tester, '6130000000011');
      await scan(tester, '6130000000011');
      await scan(tester, '6130000000028');
      await scan(tester, '6130000000042');
      await tester.tap(find.byKey(const Key('panel-top')));
      await settle(tester);
      await tester.enterText(find.byKey(const Key('paid')), '1000');
      await settle(tester);
      await shot(tester, name);
    });
  }

  testWidgets('cashier touch mode with number pad', (tester) async {
    final s = await openApp(tester, const Size(1366, 900), 1, pro: true);
    await tester.runAsync(() => s.ui.pos.update(s.ui.pos.value.withMode(PosMode.touch)));
    await settle(tester);
    await scan(tester, '6130000000035');
    await scan(tester, '6130000000059');
    await shot(tester, '04-cashier-touch');
  });

  testWidgets('held invoices and customer picker', (tester) async {
    await openApp(tester, const Size(1366, 768), 1, pro: true);
    await scan(tester, '6130000000011');
    await tester.sendKeyEvent(LogicalKeyboardKey.f7);
    await settle(tester);
    await scan(tester, '6130000000028');
    await tester.sendKeyEvent(LogicalKeyboardKey.f8);
    await settle(tester);
    await shot(tester, '05-held-invoices');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await settle(tester);
    await shot(tester, '06-customer-picker');
  });

  testWidgets('home desktop and settings', (tester) async {
    await openApp(tester, desktop, 1, pro: true);
    await tester.tap(find.text('الرئيسية').first);
    await settle(tester);
    await shot(tester, '07-home-desktop');
    await tester.tap(find.byKey(const Key('home-settings')));
    await settle(tester);
    // The settings list is lazy: scroll to the cashier section.
    await tester.dragUntilVisible(
        find.byKey(const Key('openShortcuts')), find.byType(SettingsPage), const Offset(0, -200));
    await settle(tester);
    await tester.tap(find.byKey(const Key('openShortcuts')));
    await settle(tester);
    await shot(tester, '08-shortcuts-settings');
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await settle(tester);
    await tester.tap(find.byKey(const Key('openPosLayout')));
    await settle(tester);
    await shot(tester, '09-cashier-layout-settings');
  });

  testWidgets('phone', (tester) async {
    await openApp(tester, phone, 2, pro: true);
    await scan(tester, '6130000000011');
    await scan(tester, '6130000000028');
    await shot(tester, '10-cashier-phone');
    await tester.tap(find.text('الرئيسية').first);
    await settle(tester);
    await shot(tester, '11-home-phone');
    await tester.tap(find.byKey(const Key('home-dashboard')));
    await settle(tester);
    await shot(tester, '12-dashboard-phone');
  });

  testWidgets('english and french', (tester) async {
    for (final (lang, name) in [('en', '13-cashier-english'), ('fr', '14-cashier-french')]) {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late Services s;
      await tester.runAsync(() async => s = await seed());
      await tester.pumpWidget(MlkSyncStoreApp(
          services: s, fontFamily: font, locale: LocaleController(initial: Locale(lang))));
      await settle(tester);
      await scan(tester, '6130000000011');
      await scan(tester, '6130000000028');
      await shot(tester, name);
    }
  });

  testWidgets('other screens desktop', (tester) async {
    await openApp(tester, desktop, 1, pro: true);
    await tester.tap(find.text('المنتجات').first);
    await settle(tester);
    await shot(tester, '15-products-desktop');
    await tester.tap(find.text('لوحة القيادة').first);
    await settle(tester);
    await shot(tester, '16-dashboard-desktop');
    await tester.tap(find.text('الزبائن والديون').first);
    await settle(tester);
    await shot(tester, '17-customers-desktop');
  });

  testWidgets('accounts: sign-in and cashier view', (tester) async {
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late Services s;
    await tester.runAsync(() async {
      s = await seed();
      await seedPro(s);
      await s.auth.createUser(name: 'صاحب المحل', role: Role.owner, code: '9999');
      await s.auth.createUser(name: 'كريم', role: Role.cashier, code: '1234');
      await s.auth.createUser(name: 'سمير', role: Role.stock, code: '4321');
      s.auth.signOut();
      await s.auth.load();
    });
    await tester.pumpWidget(MlkSyncStoreApp(services: s, fontFamily: font));
    await settle(tester);
    await tester.tap(find.byKey(const Key('loginUser-كريم')));
    await settle(tester);
    await shot(tester, '18-sign-in');
    await tester.runAsync(() async {
      final u = (await s.auth.users()).firstWhere((x) => x.name == 'كريم');
      await s.auth.signIn(u.id, '1234');
    });
    await settle(tester);
    await scan(tester, '6130000000011');
    await shot(tester, '19-cashier-account');
    await tester.runAsync(() async {
      s.auth.signOut();
      final u = (await s.auth.users()).firstWhere((x) => x.name == 'صاحب المحل');
      await s.auth.signIn(u.id, '9999');
    });
    await settle(tester);
    await tester.tap(find.text('الإعدادات').first);
    await settle(tester);
    await tester.tap(find.byKey(const Key('openUsers')));
    await settle(tester);
    await shot(tester, '20-users');
  });

  testWidgets('invoices, inventory, settings desktop', (tester) async {
    await openApp(tester, const Size(1366, 768), 1, pro: true);
    await scan(tester, '6130000000011');
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await settle(tester);
    await tester.tap(find.text('الفواتير').first);
    await settle(tester);
    await shot(tester, '21-invoices-desktop');
    await tester.tap(find.text('الجرد').first);
    await settle(tester);
    await shot(tester, '22-inventory-desktop');
    await tester.tap(find.text('الإعدادات').first);
    await settle(tester);
    await shot(tester, '23-settings-desktop');
  });

  testWidgets('phone: products, invoices, settings', (tester) async {
    await openApp(tester, phone, 2, pro: true);
    await tester.tap(find.text('المنتجات').first);
    await settle(tester);
    await shot(tester, '24-products-phone');
    await tester.tap(find.text('الفواتير').first);
    await settle(tester);
    await shot(tester, '25-invoices-phone');
    // Let the screens' timers end before the test does.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('dark mode', (tester) async {
    for (final (size, ratio, name) in [
      (const Size(1366, 768), 1.0, '26-cashier-dark'),
      (phone, 2.0, '27-home-phone-dark'),
    ]) {
      tester.view.physicalSize = size * ratio;
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.reset);
      late Services s;
      await tester.runAsync(() async {
        s = await seed();
        await seedPro(s);
      });
      await tester.pumpWidget(MlkSyncStoreApp(
          services: s,
          fontFamily: font,
          appearance: AppearanceController(initial: const Appearance(mode: ThemeMode.dark))));
      await settle(tester);
      if (name.contains('cashier')) {
        await scan(tester, '6130000000011');
        await scan(tester, '6130000000028');
      } else {
        await tester.tap(find.text('الرئيسية').first);
        await settle(tester);
      }
      await shot(tester, name);
    }
  });

  testWidgets('MLK PRO: menus, modules, wizard (three languages, dark)', (tester) async {
    for (final (lang, dark, prefix) in [
      ('ar', false, '28'),
      ('fr', false, '31'),
      ('en', true, '34'),
    ]) {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late Services s;
      await tester.runAsync(() async {
        s = await seed();
        await seedPro(s);
      });
      await tester.pumpWidget(MlkSyncStoreApp(
          key: UniqueKey(),
          services: s,
          fontFamily: font,
          locale: LocaleController(initial: Locale(lang)),
          appearance: AppearanceController(
              initial: Appearance(mode: dark ? ThemeMode.dark : ThemeMode.light))));
      await settle(tester);
      // Products from the side bar (the cashier screen has no menus).
      await tester.tap(find.text(const {'ar': 'المنتجات', 'fr': 'Produits', 'en': 'Products'}[lang]!).first);
      await settle(tester);
      await tester.ensureVisible(find.byKey(const Key('menu-sales')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('menu-sales')));
      await settle(tester);
      await shot(tester, '$prefix-$lang-desktop-menu');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      await tester.ensureVisible(find.byKey(const Key('menu-modules')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('menu-modules')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('mi-modules')));
      await settle(tester);
      await shot(tester, '${int.parse(prefix) + 1}-$lang-modules');
      await tester.tap(find.byKey(const Key('openWizard')));
      await settle(tester);
      await shot(tester, '${int.parse(prefix) + 2}-$lang-activity-wizard');
    }
  });
}

// MLK PRO phase 2: optional modules (screen, saving, enforcement in the
// services), activity wizard, desktop menus / toolbar / tabs / status bar,
// three languages.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/modules.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/l10n/en_strings.dart';
import 'package:mlk_sync_store/l10n/mlkpro_strings.dart';
import 'package:mlk_sync_store/main.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/customer_service.dart';
import 'package:mlk_sync_store/services/modules_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';
import 'package:mlk_sync_store/ui/locale_controller.dart';
import 'package:mlk_sync_store/ui/modules/modules_page.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';

import 'helpers.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('every MLK PRO text exists in Arabic, French and English', () {
    final ar = mlkProStrings['ar']!.keys.toSet();
    expect(mlkProStrings['fr']!.keys.toSet(), ar);
    expect(mlkProStrings['en']!.keys.toSet(), ar);
    for (final lang in ['ar', 'fr', 'en']) {
      for (final e in mlkProStrings[lang]!.entries) {
        expect(e.value.trim(), isNotEmpty, reason: '$lang ${e.key}');
      }
    }
    // Every activity of the wizard has its name.
    for (final a in BusinessActivity.values) {
      expect(ar.contains('act_${a.name}'), isTrue, reason: a.name);
    }
    for (final r in ModuleRefusal.values) {
      expect(ar.contains('mod_off_${r.name}'), isTrue, reason: r.name);
    }
    expect(enStrings['appSlogan'], 'Smart Business Management');
  });

  group('modules service', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    test('never chosen: every built module is on (updates keep their screens)', () async {
      final m = ModulesService(db);
      await m.load();
      expect(m.isActive(MlkModule.creditSales), isTrue);
      expect(m.isActive(MlkModule.mobileSync), isTrue);
      expect(m.isActive(MlkModule.restaurant), isFalse);
    });

    test('a change is saved and read back; data of the module is kept', () async {
      final m = ModulesService(db);
      await m.load();
      final c = await m.setEnabled(MlkModule.customerDisplay, false);
      expect(c.allowed, isTrue);
      final again = ModulesService(db);
      await again.load();
      expect(again.isActive(MlkModule.customerDisplay), isFalse);
      expect(again.isActive(MlkModule.creditSales), isTrue);
      await again.setEnabled(MlkModule.customerDisplay, true);
      expect(again.isActive(MlkModule.customerDisplay), isTrue);
    });

    test('open debts stop turning credit sales off', () async {
      final m = ModulesService(db);
      await m.load();
      final c = await m.setEnabled(MlkModule.creditSales, false, openTransactions: 2);
      expect(c.refusal, ModuleRefusal.activeTransactions);
      expect(m.isActive(MlkModule.creditSales), isTrue);
    });

    test('activity wizard: saved, matching built modules on, nothing turned off', () async {
      final m = ModulesService(db);
      await m.load();
      await m.setEnabled(MlkModule.customerDisplay, false);
      await m.chooseActivity(BusinessActivity.supermarket);
      expect(m.activity.value, BusinessActivity.supermarket);
      expect(m.isActive(MlkModule.customerDisplay), isTrue);
      expect(m.isActive(MlkModule.loyalty), isFalse, reason: 'not built yet');
      final again = ModulesService(db);
      await again.load();
      expect(again.activity.value, BusinessActivity.supermarket);
    });

    test('the sale service refuses a credit sale when the module is off', () async {
      final m = ModulesService(db);
      await m.load();
      final catalog = CatalogService(db);
      final oil = await catalog.saveProduct(
          const ProductInput(nameAr: 'زيت', tierPrices: {PriceTier.retail: 18000}));
      final sup = await catalog.addSupplier(name: 'أيوب');
      await PurchaseService(db).recordPurchase(supplierId: sup, lines: [PurchaseLineInput(oil, 10, 12000)]);
      final c = await CustomerService(db).addCustomer(name: 'محمد');
      final sales = SaleService(db, moduleActive: m.isActive);
      await m.setEnabled(MlkModule.creditSales, false);
      await expectLater(
          sales.recordSale(
              lines: [SaleLineInput(oil, 1, 18000)],
              payment: Payment.debt(18000, customerId: c),
              allowBelowCost: false),
          throwsA(isA<ModuleDisabledException>()));
      // Cash sales still work.
      await sales.recordSale(
          lines: [SaleLineInput(oil, 1, 18000)], payment: Payment.cash(18000), allowBelowCost: false);
      await m.setEnabled(MlkModule.creditSales, true);
      await sales.recordSale(
          lines: [SaleLineInput(oil, 1, 18000)],
          payment: Payment.debt(18000, customerId: c),
          allowBelowCost: false);
    });
  });

  testWidgets('modules screen: 44 cards, planned ones cannot be switched on', (tester) async {
    final s = newServices();
    await pumpPage(tester, s, const ModulesPage(), size: const Size(1366, 900));
    for (final m in MlkModule.values) {
      expect(find.byKey(Key('module-${m.name}')), findsOneWidget, reason: m.name);
    }
    final planned = tester.widget<Switch>(find.byKey(const Key('moduleSwitch-restaurant')));
    expect(planned.onChanged, isNull);
    expect(planned.value, isFalse);

    final display = find.byKey(const Key('moduleSwitch-customerDisplay'));
    expect(tester.widget<Switch>(display).value, isTrue);
    await tester.ensureVisible(display);
    await tester.tap(display);
    await settle(tester);
    expect(s.modules.isActive(MlkModule.customerDisplay), isFalse);
    expect(tester.widget<Switch>(display).value, isFalse);
  });

  testWidgets('modules screen in French and English', (tester) async {
    for (final (lang, title) in [('fr', 'Vente à crédit'), ('en', 'Credit sales')]) {
      await pumpPage(tester, newServices(), const ModulesPage(), lang: lang);
      expect(find.text(title), findsOneWidget);
    }
  });

  testWidgets('wizard: choosing an activity turns its modules on', (tester) async {
    final s = newServices();
    await tester.runAsync(() => s.modules.setEnabled(MlkModule.expiry, false));
    await pumpPage(tester, s, const ActivityWizardPage(), size: const Size(1366, 1200));
    await tester.tap(find.byKey(const Key('activity-grocery')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('wizardApply')));
    await settle(tester);
    expect(s.modules.activity.value, BusinessActivity.grocery);
    expect(s.modules.isActive(MlkModule.expiry), isTrue);
  });

  testWidgets('cashier: customer display button hidden when its module is off', (tester) async {
    final s = newServices();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MlkSyncStoreApp(services: s));
    await settle(tester);
    final before = find.byKey(const Key('action-customerDisplay')).evaluate().length;
    await tester.runAsync(() => s.modules.setEnabled(MlkModule.customerDisplay, false));
    // Any rebuild of the cashier screen reads the new state.
    await tester.pumpWidget(MlkSyncStoreApp(services: s, key: UniqueKey()));
    await settle(tester);
    expect(find.byKey(const Key('action-customerDisplay')), findsNothing,
        reason: 'was shown $before time(s) before');
  });

  for (final (lang, products, file) in [
    ('ar', 'المنتجات', 'ملف'),
    ('fr', 'Produits', 'Fichier'),
    ('en', 'Products', 'File'),
  ]) {
    testWidgets('desktop ($lang): menus, toolbar, tabs and status bar on management pages', (tester) async {
      final s = newServices();
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
          MlkSyncStoreApp(services: s, locale: LocaleController(initial: Locale(lang))));
      await settle(tester);
      // The cashier is its own screen: no management menus over it.
      expect(find.byKey(const Key('menuBar')), findsNothing);
      expect(find.byKey(const Key('statusBar')), findsOneWidget);

      await tester.tap(find.text(products).first);
      await settle(tester);
      expect(find.byKey(const Key('menuBar')), findsOneWidget);
      expect(find.byKey(const Key('toolbar')), findsOneWidget);
      expect(find.byKey(const Key('tab-products')), findsOneWidget);

      // A second page opens a second tab; closing it goes back.
      await tester.tap(find.byKey(const Key('tool-inventory')));
      await settle(tester);
      expect(find.byKey(const Key('tab-inventory')), findsOneWidget);
      await tester.tap(find.byKey(const Key('tabClose-inventory')));
      await settle(tester);
      expect(find.byKey(const Key('tab-inventory')), findsNothing);
      expect(find.byKey(const Key('tab-products')), findsOneWidget);

      // Menus open and reach the modules screen.
      expect(find.text(file), findsOneWidget);
      await tester.tap(find.byKey(const Key('menu-file')));
      await settle(tester);
      expect(find.byKey(const Key('mi-darkMode')), findsOneWidget);
      await tester.tapAt(const Offset(5, 760));
      await settle(tester);
      await tester.ensureVisible(find.byKey(const Key('menu-modules')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('menu-modules')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('mi-modules')));
      await settle(tester);
      expect(find.byType(ModulesPage), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('desktop: dark mode from the File menu', (tester) async {
    final s = newServices();
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MlkSyncStoreApp(services: s));
    await settle(tester);
    await tester.tap(find.text('المنتجات').first);
    await settle(tester);
    await tester.tap(find.byKey(const Key('menu-file')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('mi-darkMode')));
    await settle(tester);
    // The theme change is animated.
    await tester.pump(const Duration(seconds: 1));
    final ctx = tester.element(find.byKey(const Key('toolbar')));
    expect(Theme.of(ctx).brightness, Brightness.dark);
    // ServicesScope still the same services.
    expect(ServicesScope.of(ctx), same(s));
  });
}

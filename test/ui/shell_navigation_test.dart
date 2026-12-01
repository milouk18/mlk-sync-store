import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/main.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/sync/sync_client.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';
import 'package:mlk_sync_store/ui/sync/link_phone_page.dart';

import 'helpers.dart';

void main() {
  testWidgets(
      'phone: link opened in the wide rail, window narrowed → «البيع» shown '
      'and highlighted, open cart kept, link still in the top bar',
      timeout: const Timeout(Duration(seconds: 90)), (tester) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = AppDatabase(NativeDatabase.memory());
    final s = Services(db, client: SyncClient(db, useDiscovery: false));
    await tester.runAsync(() => s.catalog.saveProduct(const ProductInput(
        nameAr: 'زيت', barcodes: ['6130000000011'], tierPrices: {PriceTier.retail: 18000})));

    Future<void> resize(Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await settle(tester);
    }

    addTearDown(tester.view.reset);
    await resize(const Size(1280, 800));
    await tester.pumpWidget(MlkSyncStoreApp(services: s));
    await settle(tester);

    // Put something in the cart.
    await tester.enterText(find.byKey(const Key('scan')), '6130000000011');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(find.text('180 دج'), findsWidgets);

    // Wide: «الربط» in the side rail.
    expect(find.byType(NavigationRail), findsOneWidget);
    await tester.tap(find.text('الربط').last);
    await settle(tester);
    expect(find.byType(LinkPhonePage), findsOneWidget);

    // Narrow: bottom bar with 6 tabs (الجرد included), no link tab.
    await resize(const Size(412, 900));
    expect(find.byType(NavigationRail), findsNothing);
    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bar.destinations, hasLength(6));
    expect(bar.selectedIndex, 0, reason: '«البيع» highlighted');
    expect(find.byType(LinkPhonePage), findsNothing, reason: 'link page not left on screen');
    expect(find.byKey(const Key('scan')), findsOneWidget);
    expect(find.text('زيت'), findsOneWidget, reason: 'cart kept after the resize');
    expect(find.text('180 دج'), findsWidgets);

    // Moving around keeps the cart too.
    await tester.tap(find.text('الفواتير').last);
    await settle(tester);
    expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 5);
    await tester.tap(find.text('البيع').last);
    await settle(tester);
    expect(find.text('زيت'), findsOneWidget);

    // Widening again does not jump back to the link page.
    await resize(const Size(1280, 800));
    expect(tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex, 0);
    expect(find.byType(LinkPhonePage), findsNothing);
    expect(find.text('زيت'), findsOneWidget);

    // Narrow again: the link is reachable from the top bar.
    await resize(const Size(412, 900));
    await tester.tap(find.byIcon(Icons.phonelink));
    await settle(tester);
    expect(find.byType(LinkPhonePage), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}

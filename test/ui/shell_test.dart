import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/main.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';

import 'helpers.dart';

void main() {
  for (final size in [const Size(412, 900), const Size(1280, 800)]) {
    testWidgets('every tab shows its content, not a blank page ($size)',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = newServices();
      await tester.runAsync(() async {
        await s.catalog.saveProduct(const ProductInput(nameAr: 'زيت'));
        await s.catalog.addSupplier(name: 'أيوب');
      });
      await tester.pumpWidget(MlkSyncStoreApp(services: s));
      await settle(tester);

      await tester.tap(find.text('المنتجات').first);
      await settle(tester);
      expect(tester.getSize(find.text('زيت')).width, greaterThan(0));
      await tester.tap(find.text('زيت')); // must be hittable
      await settle(tester);
      expect(find.text('أسعار الموردين'), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await settle(tester);

      await tester.tap(find.text('الشراء').first);
      await settle(tester);
      expect(find.text('اختر المورد'), findsOneWidget);

      // Suppliers: from the home screen's big squares (phone: not in the
      // bottom bar any more).
      await tester.tap(find.text('الرئيسية').first);
      await settle(tester);
      await tester.tap(find.byKey(const Key('home-suppliers')));
      await settle(tester);
      expect(find.text('أيوب'), findsOneWidget);
      await tester.runAsync(() => s.db.close());
    });
  }
}

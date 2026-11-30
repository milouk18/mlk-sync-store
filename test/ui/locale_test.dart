import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/main.dart';
import 'package:mlk_sync_store/ui/locale_controller.dart';
import 'package:mlk_sync_store/ui/shell.dart';

void main() {
  for (final size in [const Size(400, 800), const Size(1280, 800)]) {
    testWidgets('Arabic RTL by default, French LTR after switching ($size)',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final locale = LocaleController();
      await tester.pumpWidget(MlkSyncStoreApp(locale: locale));
      await tester.pumpAndSettle();

      final ctx = tester.element(find.byType(AppShell));
      expect(Directionality.of(ctx), TextDirection.rtl);
      expect(find.text('البيع'), findsWidgets);

      locale.value = const Locale('fr');
      await tester.pumpAndSettle();

      expect(Directionality.of(tester.element(find.byType(AppShell))),
          TextDirection.ltr);
      expect(find.text('Vente'), findsWidgets);
      expect(find.text('البيع'), findsNothing);
    });
  }

  testWidgets('language button switches between Arabic and French',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final locale = LocaleController();
    await tester.pumpWidget(MlkSyncStoreApp(locale: locale));
    await tester.tap(find.text('Français'));
    await tester.pumpAndSettle();
    expect(locale.value.languageCode, 'fr');
    expect(find.text('Achats'), findsOneWidget);
  });
}

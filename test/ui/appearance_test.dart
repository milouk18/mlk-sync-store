import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/main.dart';
import 'package:mlk_sync_store/ui/appearance.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';
import 'package:mlk_sync_store/ui/settings/settings_page.dart';
import 'package:mlk_sync_store/ui/shell.dart';
import 'package:mlk_sync_store/ui/theme.dart';

import 'helpers.dart';

void main() {
  tearDown(() => Brand.configure(AccentPalette.green, Brightness.light));

  testWidgets('phone: settings from the «more» menu — dark mode, color, background, '
      'saved and loaded again', (tester) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = AppDatabase(NativeDatabase.memory());
    final services = Services(db);
    final look = await tester.runAsync(() => AppearanceController.load(db));
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MlkSyncStoreApp(services: services, appearance: look));
    await settle(tester);
    expect(Theme.of(tester.element(find.byType(AppShell))).brightness, Brightness.light);

    await tester.tap(find.byKey(const Key('moreMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menuSettings')));
    await settle(tester);
    expect(find.byType(SettingsPage), findsOneWidget);

    await tester.tap(find.text('ليلي'));
    await settle(tester);
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(find.byType(SettingsPage))).brightness, Brightness.dark);
    expect(Brand.surface, isNot(Colors.white));

    await tester.tap(find.byKey(const Key('palette-blue')));
    await settle(tester);
    await tester.pumpAndSettle();
    final blue = AccentPalette.byId('blue');
    expect(Brand.primary, blue.primaryOnDark);
    expect(Theme.of(tester.element(find.byType(SettingsPage))).colorScheme.primary,
        blue.primaryOnDark);

    await tester.ensureVisible(find.byKey(const Key('bg-sand')));
    await tester.tap(find.byKey(const Key('bg-sand')));
    await settle(tester);
    expect(look!.value.background, BackgroundKind.sand);

    // Saved: a new start finds the same look.
    final again = (await tester.runAsync(() => AppearanceController.load(db)))!;
    expect(again.value.mode, ThemeMode.dark);
    expect(again.value.paletteId, 'blue');
    expect(again.value.background, BackgroundKind.sand);

    // Back to the shop: the background is behind the screens.
    Navigator.of(tester.element(find.byType(SettingsPage))).pop();
    await settle(tester);
    expect(
        tester.widgetList<AppBackground>(find.byType(AppBackground))
            .any((b) => b.appearance.background == BackgroundKind.sand),
        isTrue);
  });

  testWidgets('larger text applies to the whole app', (tester) async {
    final look = AppearanceController();
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MlkSyncStoreApp(appearance: look));
    await settle(tester);
    double scale() =>
        MediaQuery.textScalerOf(tester.element(find.byType(AppShell))).scale(10) / 10;
    expect(scale(), closeTo(1.0, 0.001));
    look.update((a) => a.copyWith(textScale: 1.3));
    await settle(tester);
    expect(scale(), closeTo(1.3, 0.001));
  });
}

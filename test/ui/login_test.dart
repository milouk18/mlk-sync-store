// Sign-in screen and a cashier's own menus (only what he may open).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/domain/permissions.dart';
import 'package:mlk_sync_store/main.dart';

import 'helpers.dart';

void main() {
  Future<void> waitWork(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pump();
    }
  }

  testWidgets('accounts exist: sign-in first, then only the cashier\'s places', (tester) async {
    final s = newServices();
    await tester.runAsync(() async {
      await s.auth.createUser(name: 'صاحب', role: Role.owner, code: '9999');
      await s.auth.createUser(name: 'كريم', role: Role.cashier, code: '1234');
      s.auth.signOut();
      await s.auth.load();
    });
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MlkSyncStoreApp(services: s));
    await settle(tester);

    expect(find.byKey(const Key('loginCode')), findsNothing);
    await tester.tap(find.byKey(const Key('loginUser-كريم')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('loginCode')), '0000');
    await tester.tap(find.byKey(const Key('loginGo')));
    await waitWork(tester);
    expect(find.text('رمز خاطئ'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('loginCode')), '1234');
    await tester.tap(find.byKey(const Key('loginGo')));
    await waitWork(tester);
    expect(find.byKey(const Key('scan')), findsOneWidget, reason: 'cashier lands on the cashier screen');
    // No admin places in his menu.
    expect(find.text('المنتجات'), findsNothing);
    expect(find.text('لوحة القيادة'), findsNothing);
    expect(find.text('الشراء'), findsNothing);
    // Back to the sign-in screen.
    await tester.tap(find.byKey(const Key('signOut')).first);
    await settle(tester);
    expect(find.byKey(const Key('loginUser-صاحب')), findsOneWidget);
    await tester.runAsync(() => s.db.close());
  });
}

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/l10n/app_localizations.dart';
import 'package:mlk_sync_store/ui/services_scope.dart';
import 'package:mlk_sync_store/ui/theme.dart';

Services newServices() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  return Services(AppDatabase(NativeDatabase.memory()));
}

/// Pumps [child] inside the app's localizations, theme and services.
Future<void> pumpPage(WidgetTester tester, Services services, Widget child,
    {Size size = const Size(1280, 800), String lang = 'ar'}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ServicesScope(
    services: services,
    child: MaterialApp(
      locale: Locale(lang),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: buildTheme(Brightness.light),
      home: Scaffold(body: child),
    ),
  ));
  await settle(tester);
}

/// Lets database futures finish, then rebuilds.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
}

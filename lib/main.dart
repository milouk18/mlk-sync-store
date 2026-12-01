import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'data/database.dart';
import 'l10n/app_localizations.dart';
import 'sync/sync_client.dart';
import 'sync/sync_server.dart';
import 'ui/locale_controller.dart';
import 'ui/services_scope.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = AppDatabase.open();
  final locale = await LocaleController.load(db);
  SyncServer? hub;
  SyncClient? client;
  if (Platform.isWindows) {
    // The shop computer waits for phones on the local Wi-Fi network
    // (started in the background: the first start creates its certificate).
    hub = SyncServer(db);
    unawaited(hub.startSafely());
  } else if (Platform.isAndroid) {
    client = SyncClient(db);
    await client.start();
  }
  runApp(MlkSyncStoreApp(
      locale: locale,
      services: Services(db, hub: hub, client: client)));
}

class MlkSyncStoreApp extends StatefulWidget {
  const MlkSyncStoreApp({super.key, this.locale, this.services, this.fontFamily});

  /// Null in tests: Arabic, not saved.
  final LocaleController? locale;

  /// Null in tests: an empty in-memory database.
  final Services? services;

  /// Font family for the whole app (null: the system font).
  final String? fontFamily;

  @override
  State<MlkSyncStoreApp> createState() => _MlkSyncStoreAppState();
}

class _MlkSyncStoreAppState extends State<MlkSyncStoreApp> {
  late final LocaleController locale = widget.locale ?? LocaleController();
  late final Services services =
      widget.services ?? Services(AppDatabase(NativeDatabase.memory()));

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Locale>(
      valueListenable: locale,
      builder: (context, current, _) => ServicesScope(
        services: services,
        child: MaterialApp(
        title: 'MLK Sync Store',
        debugShowCheckedModeBanner: false,
        locale: current,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: buildTheme(Brightness.light, fontFamily: widget.fontFamily),
        darkTheme: buildTheme(Brightness.dark, fontFamily: widget.fontFamily),
        themeMode: ThemeMode.light,
        home: AppShell(locale: locale),
        ),
      ),
    );
  }
}

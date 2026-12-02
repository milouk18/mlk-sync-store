import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'data/database.dart';
import 'l10n/app_localizations.dart';
import 'sync/sync_client.dart';
import 'sync/sync_server.dart';
import 'services/backup_service.dart';
import 'ui/appearance.dart';
import 'ui/customer_display.dart';
import 'ui/locale_controller.dart';
import 'ui/login/login_page.dart';
import 'ui/services_scope.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Second window for the customer: never opens the shop's database.
  if (args.contains('--customer-display')) {
    runApp(const CustomerDisplayApp());
    return;
  }
  // A copy of the shop's data before the database is upgraded, and a
  // restore chosen in the settings is put in place before opening it.
  await BackupService.beforeOpen();
  final db = AppDatabase.open();
  final locale = await LocaleController.load(db);
  final appearance = await AppearanceController.load(db);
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
  final services = Services(db, hub: hub, client: client);
  // Shortcuts, cashier layout, home tiles, receipt paper of this device.
  await services.ui.ensureLoaded();
  // Optional modules chosen by the owner (all built ones when never chosen).
  await services.modules.load();
  // Accounts: when the owner created some, the app asks who is working.
  await services.auth.load();
  // One automatic backup a day (the last ones are kept), a minute after
  // start so it never slows the opening.
  Timer(const Duration(minutes: 1), () => services.backup.autoBackupIfDue());
  runApp(MlkSyncStoreApp(locale: locale, appearance: appearance, services: services));
}

class MlkSyncStoreApp extends StatefulWidget {
  const MlkSyncStoreApp(
      {super.key, this.locale, this.appearance, this.services, this.fontFamily});

  /// Null in tests: Arabic, not saved.
  final LocaleController? locale;

  /// Null in tests: the default look, not saved.
  final AppearanceController? appearance;

  /// Null in tests: an empty in-memory database.
  final Services? services;

  /// Font family for the whole app (null: the system font).
  final String? fontFamily;

  @override
  State<MlkSyncStoreApp> createState() => _MlkSyncStoreAppState();
}

class _MlkSyncStoreAppState extends State<MlkSyncStoreApp> {
  late final LocaleController locale = widget.locale ?? LocaleController();
  late final AppearanceController appearance =
      widget.appearance ?? AppearanceController();
  late final Services services =
      widget.services ?? Services(AppDatabase(NativeDatabase.memory()));

  /// Colors read from [Brand] changed: rebuild every screen, keeping its
  /// state (an open sale stays open).
  void _rebuildAll() {
    if (!mounted) return;
    void rebuild(Element e) {
      e.markNeedsBuild();
      e.visitChildren(rebuild);
    }

    (context as Element).visitChildren(rebuild);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([locale, appearance]),
      builder: (context, _) {
        final current = locale.value;
        final look = appearance.value;
        return ServicesScope(
        services: services,
        child: MaterialApp(
        title: 'MLK PRO',
        debugShowCheckedModeBanner: false,
        locale: current,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: buildTheme(Brightness.light,
            fontFamily: widget.fontFamily, palette: look.palette),
        darkTheme: buildTheme(Brightness.dark,
            fontFamily: widget.fontFamily, palette: look.palette),
        themeMode: look.mode,
        builder: (context, child) {
          if (Brand.configure(look.palette, Theme.of(context).brightness)) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _rebuildAll());
          }
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: mq.copyWith(
                textScaler: TextScaler.linear(mq.textScaler.scale(1) * look.textScale)),
            child: child ?? const SizedBox.shrink(),
          );
        },
        home: AuthGate(child: (_) => AppShell(locale: locale, appearance: appearance)),
        ),
      );
      },
    );
  }
}

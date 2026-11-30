import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'data/database.dart';
import 'l10n/app_localizations.dart';
import 'ui/locale_controller.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = AppDatabase.open();
  final locale = await LocaleController.load(db);
  runApp(MlkSyncStoreApp(locale: locale));
}

class MlkSyncStoreApp extends StatefulWidget {
  const MlkSyncStoreApp({super.key, this.locale});

  /// Null in tests: Arabic, not saved.
  final LocaleController? locale;

  @override
  State<MlkSyncStoreApp> createState() => _MlkSyncStoreAppState();
}

class _MlkSyncStoreAppState extends State<MlkSyncStoreApp> {
  late final LocaleController locale = widget.locale ?? LocaleController();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Locale>(
      valueListenable: locale,
      builder: (context, current, _) => MaterialApp(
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
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: ThemeMode.light,
        home: AppShell(locale: locale),
      ),
    );
  }
}

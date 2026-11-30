import 'package:flutter/widgets.dart';

import '../data/database.dart';

/// The user's language, Arabic by default, saved in the `settings` table.
class LocaleController extends ValueNotifier<Locale> {
  LocaleController({AppDatabase? db, Locale initial = const Locale('ar')})
      : _db = db,
        super(initial);

  final AppDatabase? _db;
  static const _key = 'locale';

  static Future<LocaleController> load(AppDatabase db) async {
    final code = await db.readSetting(_key);
    return LocaleController(
      db: db,
      initial: Locale(code == 'fr' ? 'fr' : 'ar'),
    );
  }

  @override
  set value(Locale locale) {
    super.value = locale;
    _db?.writeSetting(_key, locale.languageCode);
  }

  void toggle() =>
      value = Locale(value.languageCode == 'ar' ? 'fr' : 'ar');
}

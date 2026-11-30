import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Arabic (default, RTL) and French (LTR) texts of the app.
class AppLocalizations {
  AppLocalizations(this.locale);
  final Locale locale;

  static const supportedLocales = [Locale('ar'), Locale('fr')];
  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  static AppLocalizations of(BuildContext context) =>
      Localizations.of<AppLocalizations>(context, AppLocalizations)!;

  static const _strings = <String, Map<String, String>>{
    'ar': {
      'appTitle': 'MLK Sync Store',
      'navSale': 'البيع',
      'navProducts': 'المنتجات',
      'navPurchases': 'الشراء',
      'navSuppliers': 'الموردون',
      'language': 'اللغة',
      'switchLanguage': 'Français',
      'comingSoon': 'هذه الشاشة قيد البناء',
      'synced': 'يعمل بدون إنترنت',
    },
    'fr': {
      'appTitle': 'MLK Sync Store',
      'navSale': 'Vente',
      'navProducts': 'Produits',
      'navPurchases': 'Achats',
      'navSuppliers': 'Fournisseurs',
      'language': 'Langue',
      'switchLanguage': 'العربية',
      'comingSoon': 'Écran en construction',
      'synced': 'Fonctionne hors ligne',
    },
  };

  String _t(String key) =>
      _strings[locale.languageCode]?[key] ?? _strings['ar']![key] ?? key;

  String get appTitle => _t('appTitle');
  String get navSale => _t('navSale');
  String get navProducts => _t('navProducts');
  String get navPurchases => _t('navPurchases');
  String get navSuppliers => _t('navSuppliers');
  String get language => _t('language');

  /// Label of the button that switches to the other language.
  String get switchLanguage => _t('switchLanguage');
  String get comingSoon => _t('comingSoon');
  String get synced => _t('synced');
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      const ['ar', 'fr'].contains(locale.languageCode);

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture(AppLocalizations(locale));

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

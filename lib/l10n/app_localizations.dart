import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'auth_strings.dart';
import 'en_strings.dart';
import 'inventory_strings.dart';
import 'mlkpro_strings.dart';
import 'pro_strings.dart';
import 'settings_strings.dart';
import 'smart_strings.dart';
import 'sync_strings.dart';
import 'ui_strings.dart';

/// Arabic (default, RTL), French and English (LTR) texts of the app.
class AppLocalizations {
  AppLocalizations(this.locale);
  final Locale locale;

  static const supportedLocales = [Locale('ar'), Locale('fr'), Locale('en')];
  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  static AppLocalizations of(BuildContext context) =>
      Localizations.of<AppLocalizations>(context, AppLocalizations)!;

  static const _strings = <String, Map<String, String>>{
    'ar': {
      'appTitle': 'MLK PRO',
      'appSlogan': 'التسيير التجاري الذكي',
      'navSale': 'البيع',
      'navProducts': 'المنتجات',
      'navPurchases': 'الشراء',
      'navSuppliers': 'الموردون',
      'language': 'اللغة',
      'switchLanguage': 'Français',
      'comingSoon': 'هذه الشاشة قيد البناء',
      'synced': 'يعمل بدون إنترنت',
      'search': 'ابحث بالاسم أو الباركود…',
      'addProduct': 'منتج جديد',
      'edit': 'تعديل',
      'save': 'حفظ',
      'cancel': 'إلغاء',
      'stock': 'المخزون',
      'retail': 'تجزئة',
      'semiWholesale': 'نصف جملة',
      'wholesale': 'جملة',
      'bestPrice': 'أفضل سعر',
      'highestCost': 'الأغلى — أساس سعر البيع',
      'supplierPrices': 'أسعار الموردين',
      'suggestedPrice': 'سعر البيع المقترح',
      'suggestedHint': 'أغلى سعر شراء + هامش',
      'applyToRetail': 'تطبيق على سعر التجزئة',
      'lastPurchase': 'آخر شراء',
      'lastSale': 'آخر بيع',
      'profit': 'ربح',
      'name': 'الاسم بالعربية',
      'nameFr': 'الاسم بالفرنسية',
      'barcode': 'الباركود',
      'generateBarcode': 'توليد باركود',
      'unit': 'الوحدة',
      'minStock': 'حد التنبيه',
      'margin': 'هامش الربح %',
      'tracksExpiry': 'له تاريخ صلاحية',
      'duplicateBarcode': 'هذا الباركود مستعمل لمنتج آخر',
      'required': 'مطلوب',
      'noProducts': 'لا توجد منتجات بعد',
      'setPrice': 'سعر المورد',
      'cost': 'سعر الشراء',
      'addSupplier': 'مورد جديد',
      'phone': 'الهاتف',
      'whatsapp': 'واتساب',
      'viber': 'فايبر',
      'email': 'البريد الإلكتروني',
      'noSuppliers': 'لا يوجد موردون بعد',
      'supplier': 'المورد',
      'chooseSupplier': 'اختر المورد',
      'qty': 'الكمية',
      'expiresOn': 'تاريخ الانتهاء',
      'needExpiry': 'حدد تاريخ الانتهاء',
      'total': 'المجموع',
      'expectedProfit': 'الربح المتوقع لو بيع كل شيء',
      'belowCostWarn': 'سعر البيع أقل من سعر الشراء',
      'savePurchase': 'حفظ الفاتورة وتحديث المخزون',
      'purchaseSaved': 'تم حفظ الفاتورة',
      'scanHint': 'امسح الباركود أو اكتب اسم المنتج…',
      'notFound': 'منتج غير موجود',
      'cash': 'نقداً',
      'card': 'بطاقة CIB / الذهبية',
      'debt': 'دين',
      'mixed': 'مختلط',
      'cardRef': 'رقم عملية جهاز الدفع (اختياري)',
      'customer': 'الزبون',
      'newCustomer': 'زبون جديد',
      'cashPart': 'المبلغ نقداً',
      'cardRest': 'الباقي بالبطاقة',
      'confirmSale': 'تأكيد البيع',
      'saleSaved': 'تم البيع',
      'emptyCart': 'لا توجد منتجات في البيع',
      'belowCostTitle': 'بيع بخسارة؟',
      'belowCostBody': 'بعض المنتجات تحت سعر الشراء. هل تريد البيع رغم ذلك؟',
      'sellAnyway': 'البيع رغم ذلك',
      'expiredTitle': 'سلعة منتهية الصلاحية',
      'expiredBody': 'لم يبق من أحد المنتجات إلا سلعة منتهية الصلاحية.',
      'negativeStock': 'تم البيع، والمخزون صار بالسالب لبعض المنتجات',
      'paymentMismatch': 'مبالغ الدفع لا تساوي المجموع',
      'needCustomer': 'اختر الزبون للدَّين',
      'price': 'السعر',
      'paymentMethod': 'طريقة الدفع',
      'saved': 'تم الحفظ',
      'shortcuts': 'F2 الباركود • +/− الكمية • Del حذف • F8 الدفع • F9 تأكيد • Esc إلغاء',
      'pieces': 'قطع',
      'newPurchase': 'فاتورة شراء جديدة',
      'addLine': 'أضف منتجاً للفاتورة',
      'addPrice': '+ سعر مورد',
    },
    'fr': {
      'appTitle': 'MLK PRO',
      'appSlogan': 'Gestion commerciale intelligente',
      'navSale': 'Vente',
      'navProducts': 'Produits',
      'navPurchases': 'Achats',
      'navSuppliers': 'Fournisseurs',
      'language': 'Langue',
      'switchLanguage': 'العربية',
      'comingSoon': 'Écran en construction',
      'synced': 'Fonctionne hors ligne',
      'search': 'Rechercher par nom ou code-barres…',
      'addProduct': 'Nouveau produit',
      'edit': 'Modifier',
      'save': 'Enregistrer',
      'cancel': 'Annuler',
      'stock': 'Stock',
      'retail': 'Détail',
      'semiWholesale': 'Demi-gros',
      'wholesale': 'Gros',
      'bestPrice': 'Meilleur prix',
      'highestCost': 'Le plus cher — base du prix de vente',
      'supplierPrices': 'Prix fournisseurs',
      'suggestedPrice': 'Prix de vente suggéré',
      'suggestedHint': 'Prix d\'achat max + marge',
      'applyToRetail': 'Appliquer au prix détail',
      'lastPurchase': 'Dernier achat',
      'lastSale': 'Dernière vente',
      'profit': 'Marge',
      'name': 'Nom (arabe)',
      'nameFr': 'Nom (français)',
      'barcode': 'Code-barres',
      'generateBarcode': 'Générer un code-barres',
      'unit': 'Unité',
      'minStock': 'Seuil d\'alerte',
      'margin': 'Marge %',
      'tracksExpiry': 'Avec date d\'expiration',
      'duplicateBarcode': 'Code-barres déjà utilisé par un autre produit',
      'required': 'Obligatoire',
      'noProducts': 'Aucun produit pour l\'instant',
      'setPrice': 'Prix fournisseur',
      'cost': 'Prix d\'achat',
      'addSupplier': 'Nouveau fournisseur',
      'phone': 'Téléphone',
      'whatsapp': 'WhatsApp',
      'viber': 'Viber',
      'email': 'E-mail',
      'noSuppliers': 'Aucun fournisseur pour l\'instant',
      'supplier': 'Fournisseur',
      'chooseSupplier': 'Choisir le fournisseur',
      'qty': 'Quantité',
      'expiresOn': 'Date d\'expiration',
      'needExpiry': 'Indiquez la date d\'expiration',
      'total': 'Total',
      'expectedProfit': 'Bénéfice attendu si tout est vendu',
      'belowCostWarn': 'Prix de vente inférieur au prix d\'achat',
      'savePurchase': 'Enregistrer et mettre à jour le stock',
      'purchaseSaved': 'Facture enregistrée',
      'scanHint': 'Scannez le code-barres ou tapez le nom…',
      'notFound': 'Produit introuvable',
      'cash': 'Espèces',
      'card': 'Carte CIB / Edahabia',
      'debt': 'Crédit',
      'mixed': 'Mixte',
      'cardRef': 'N° de transaction TPE (facultatif)',
      'customer': 'Client',
      'newCustomer': 'Nouveau client',
      'cashPart': 'Montant en espèces',
      'cardRest': 'Reste par carte',
      'confirmSale': 'Valider la vente',
      'saleSaved': 'Vente enregistrée',
      'emptyCart': 'Aucun article dans la vente',
      'belowCostTitle': 'Vente à perte ?',
      'belowCostBody': 'Certains articles sont sous le prix d\'achat. Vendre quand même ?',
      'sellAnyway': 'Vendre quand même',
      'expiredTitle': 'Stock expiré',
      'expiredBody': 'Il ne reste que du stock expiré pour un article.',
      'negativeStock': 'Vente enregistrée ; stock négatif pour certains articles',
      'paymentMismatch': 'Le paiement ne correspond pas au total',
      'needCustomer': 'Choisissez le client pour le crédit',
      'price': 'Prix',
      'paymentMethod': 'Mode de paiement',
      'saved': 'Enregistré',
      'shortcuts': 'F2 code-barres • +/− quantité • Suppr retirer • F8 paiement • F9 valider • Échap annuler',
      'pieces': 'pièces',
      'newPurchase': 'Nouvelle facture d\'achat',
      'addLine': 'Ajouter un produit à la facture',
      'addPrice': '+ Prix fournisseur',
    },
  };

  static String? _in(String lang, String key) =>
      authStrings[lang]?[key] ??
      uiStrings[lang]?[key] ??
      _strings[lang]?[key] ??
      syncStrings[lang]?[key] ??
      inventoryStrings[lang]?[key] ??
      smartStrings[lang]?[key] ??
      proStrings[lang]?[key] ??
      settingsStrings[lang]?[key] ??
      mlkProStrings[lang]?[key];

  /// The text in this language; English falls back to French (never to
  /// Arabic in a left-to-right screen), the others to Arabic.
  String _t(String key) {
    final lang = locale.languageCode;
    if (lang == 'en') {
      return authStrings['en']![key] ??
          uiStrings['en']![key] ??
          enStrings[key] ??
          mlkProStrings['en']![key] ??
          _in('fr', key) ??
          key;
    }
    return _in(lang, key) ?? _in('ar', key) ?? key;
  }

  /// Any text by key: `t['bestPrice']`.
  String operator [](String key) => _t(key);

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
      const ['ar', 'fr', 'en'].contains(locale.languageCode);

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture(AppLocalizations(locale));

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

/// Optional modules of MLK PRO (« الوحدات الإضافية » / « Modules
/// complémentaires » / « Additional modules »).
///
/// Pure Dart, no Flutter: the same rules run on Windows, Android and, later,
/// iOS, and are checked by the services (not only by hiding buttons).
///
/// Rules (REQUIREMENTS.md §25):
/// - a module is usable only when it is licensed, enabled and built
///   ([ModuleStatus.planned] modules are never offered as ready);
/// - disabling never deletes data: enabling again shows it back;
/// - dependencies are checked both ways (enable needs them, disable refuses
///   while an enabled module needs it);
/// - a module with open transactions (debts, instalments, reservations…)
///   cannot be disabled, so they can always be settled;
/// - data protection, basic backup and basic permissions are NOT modules:
///   they are always on.
library;

import 'dart:convert';

/// How far a module is built in this version.
enum ModuleStatus {
  /// Works and is tested.
  ready,

  /// Part of it works; the screen says which part.
  partial,

  /// Not built yet: shown greyed, cannot be enabled.
  planned,
}

/// The 44 optional modules, in the order of the requirements.
enum MlkModule {
  customerDisplay,
  displayAds,
  multiShop,
  multiWarehouse,
  multiPos,
  mobileSync,
  remoteShopSync,
  loyalty,
  giftCards,
  creditSales,
  installments,
  cheques,
  bankAccounts,
  serialNumbers,
  imei,
  lots,
  expiry,
  phoneRepair,
  warranty,
  afterSales,
  usedProducts,
  digitalProducts,
  restaurant,
  kitchenDisplay,
  apparel,
  production,
  imports,
  calendar,
  delivery,
  promotions,
  scale,
  advancedLabels,
  assets,
  priceChecker,
  salesContracts,
  staffShifts,
  advancedReports,
  cloudBackup,
  ecommerce,
  multiCurrency,
  autoParts,
  partsCompatibility,
  bundles,
  reservations,
}

/// What the module screen shows for one module.
class ModuleSpec {
  const ModuleSpec({
    required this.status,
    required this.ar,
    required this.fr,
    required this.en,
    this.requires = const {},
  });

  final ModuleStatus status;

  /// Names in the three languages.
  final String ar, fr, en;

  /// Modules that must be enabled first.
  final Set<MlkModule> requires;

  String name(String lang) => switch (lang) {
        'fr' => fr,
        'en' => en,
        _ => ar,
      };

  /// Can be enabled in this version (licence and dependencies apart).
  bool get available => status != ModuleStatus.planned;
}

const _p = ModuleStatus.planned;
const _r = ModuleStatus.ready;
const _h = ModuleStatus.partial;

/// Every module with its status in this version and its dependencies.
/// Status is honest: « ready » only for what exists and has tests.
const Map<MlkModule, ModuleSpec> moduleSpecs = {
  MlkModule.customerDisplay: ModuleSpec(status: _h, ar: 'شاشة الزبون MLK Display', fr: 'Afficheur client MLK Display', en: 'Customer display MLK Display'),
  MlkModule.displayAds: ModuleSpec(status: _p, ar: 'الإعلانات على شاشة الزبون', fr: 'Publicités sur l\'afficheur client', en: 'Ads on the customer display', requires: {MlkModule.customerDisplay}),
  MlkModule.multiShop: ModuleSpec(status: _p, ar: 'تعدد المحلات', fr: 'Multi-magasins', en: 'Multiple shops'),
  MlkModule.multiWarehouse: ModuleSpec(status: _p, ar: 'تعدد المستودعات', fr: 'Multi-dépôts', en: 'Multiple warehouses'),
  MlkModule.multiPos: ModuleSpec(status: _h, ar: 'تعدد نقاط البيع', fr: 'Multi-points de vente', en: 'Multiple points of sale'),
  MlkModule.mobileSync: ModuleSpec(status: _r, ar: 'المزامنة مع الهواتف', fr: 'Synchronisation avec les téléphones', en: 'Phone synchronisation'),
  MlkModule.remoteShopSync: ModuleSpec(status: _p, ar: 'المزامنة بين المحلات عبر الإنترنت', fr: 'Synchronisation entre magasins par Internet', en: 'Shop-to-shop sync over the Internet', requires: {MlkModule.multiShop}),
  MlkModule.loyalty: ModuleSpec(status: _p, ar: 'بطاقات الولاء والنقاط', fr: 'Cartes de fidélité et points', en: 'Loyalty cards and points'),
  MlkModule.giftCards: ModuleSpec(status: _p, ar: 'بطاقات الهدايا', fr: 'Cartes cadeaux', en: 'Gift cards'),
  MlkModule.creditSales: ModuleSpec(status: _r, ar: 'البيع بالدين', fr: 'Vente à crédit', en: 'Credit sales'),
  MlkModule.installments: ModuleSpec(status: _p, ar: 'البيع بالتقسيط', fr: 'Vente par tranches', en: 'Instalment sales', requires: {MlkModule.creditSales}),
  MlkModule.cheques: ModuleSpec(status: _p, ar: 'إدارة الشيكات', fr: 'Gestion des chèques', en: 'Cheques'),
  MlkModule.bankAccounts: ModuleSpec(status: _p, ar: 'الحسابات البنكية والبريدية', fr: 'Comptes bancaires et postaux', en: 'Bank and postal accounts'),
  MlkModule.serialNumbers: ModuleSpec(status: _p, ar: 'الأرقام التسلسلية', fr: 'Numéros de série', en: 'Serial numbers'),
  MlkModule.imei: ModuleSpec(status: _p, ar: 'IMEI', fr: 'IMEI', en: 'IMEI'),
  MlkModule.lots: ModuleSpec(status: _p, ar: 'أرقام الدفعات LOT', fr: 'Numéros de lot', en: 'Lot numbers'),
  MlkModule.expiry: ModuleSpec(status: _r, ar: 'تاريخ انتهاء الصلاحية', fr: 'Dates de péremption', en: 'Expiry dates'),
  MlkModule.phoneRepair: ModuleSpec(status: _p, ar: 'صيانة وإصلاح الهواتف', fr: 'Réparation de téléphones', en: 'Phone repair'),
  MlkModule.warranty: ModuleSpec(status: _p, ar: 'إدارة الضمان', fr: 'Gestion des garanties', en: 'Warranty'),
  MlkModule.afterSales: ModuleSpec(status: _p, ar: 'خدمة ما بعد البيع', fr: 'Service après-vente', en: 'After-sales service', requires: {MlkModule.warranty}),
  MlkModule.usedProducts: ModuleSpec(status: _p, ar: 'المنتجات المستعملة', fr: 'Produits d\'occasion', en: 'Used products'),
  MlkModule.digitalProducts: ModuleSpec(status: _p, ar: 'المنتجات الرقمية والاشتراكات', fr: 'Produits numériques et abonnements', en: 'Digital products and subscriptions'),
  MlkModule.restaurant: ModuleSpec(status: _p, ar: 'المطاعم والطاولات', fr: 'Restaurants et tables', en: 'Restaurants and tables'),
  MlkModule.kitchenDisplay: ModuleSpec(status: _p, ar: 'شاشة طلبات المطبخ', fr: 'Écran cuisine', en: 'Kitchen display', requires: {MlkModule.restaurant}),
  MlkModule.apparel: ModuleSpec(status: _p, ar: 'الملابس والألوان والمقاسات', fr: 'Vêtements, couleurs et tailles', en: 'Apparel, colours and sizes'),
  MlkModule.production: ModuleSpec(status: _p, ar: 'الإنتاج والمواد الأولية', fr: 'Production et matières premières', en: 'Production and raw materials'),
  MlkModule.imports: ModuleSpec(status: _p, ar: 'استيراد البضائع', fr: 'Importation de marchandises', en: 'Goods import', requires: {MlkModule.multiCurrency}),
  MlkModule.calendar: ModuleSpec(status: _p, ar: 'المواعيد والتقويم', fr: 'Rendez-vous et calendrier', en: 'Appointments and calendar'),
  MlkModule.delivery: ModuleSpec(status: _p, ar: 'التوصيل والطلبيات', fr: 'Livraison et commandes', en: 'Delivery and orders'),
  MlkModule.promotions: ModuleSpec(status: _p, ar: 'العروض والتخفيضات', fr: 'Promotions et remises', en: 'Promotions and discounts'),
  MlkModule.scale: ModuleSpec(status: _p, ar: 'الميزان الإلكتروني', fr: 'Balance électronique', en: 'Electronic scale'),
  MlkModule.advancedLabels: ModuleSpec(status: _h, ar: 'الباركود وطباعة الملصقات المتقدمة', fr: 'Codes-barres et étiquettes avancées', en: 'Advanced barcodes and labels'),
  MlkModule.assets: ModuleSpec(status: _p, ar: 'الأصول والاستثمارات والإهلاك', fr: 'Immobilisations et amortissements', en: 'Assets and depreciation'),
  MlkModule.priceChecker: ModuleSpec(status: _h, ar: 'معرفة الأسعار Price Checker', fr: 'Vérificateur de prix', en: 'Price checker'),
  MlkModule.salesContracts: ModuleSpec(status: _p, ar: 'عقود البيع', fr: 'Contrats de vente', en: 'Sales contracts'),
  MlkModule.staffShifts: ModuleSpec(status: _p, ar: 'الموظفون والورديات المتقدمة', fr: 'Personnel et équipes avancées', en: 'Staff and advanced shifts'),
  MlkModule.advancedReports: ModuleSpec(status: _p, ar: 'التقارير والإحصائيات المتقدمة', fr: 'Rapports et statistiques avancés', en: 'Advanced reports and statistics'),
  MlkModule.cloudBackup: ModuleSpec(status: _p, ar: 'النسخ الاحتياطي الخارجي والسحابي', fr: 'Sauvegarde externe et cloud', en: 'External and cloud backup'),
  MlkModule.ecommerce: ModuleSpec(status: _p, ar: 'التجارة الإلكترونية والتكاملات', fr: 'E-commerce et intégrations', en: 'E-commerce and integrations'),
  MlkModule.multiCurrency: ModuleSpec(status: _p, ar: 'إدارة عدة عملات', fr: 'Multi-devises', en: 'Multiple currencies'),
  MlkModule.autoParts: ModuleSpec(status: _p, ar: 'قطع غيار السيارات', fr: 'Pièces auto', en: 'Car parts'),
  MlkModule.partsCompatibility: ModuleSpec(status: _p, ar: 'توافق قطع غيار الهواتف والأجهزة', fr: 'Compatibilité des pièces (téléphones, appareils)', en: 'Phone and device parts compatibility'),
  MlkModule.bundles: ModuleSpec(status: _p, ar: 'المنتجات المركبة والحزم', fr: 'Produits composés et packs', en: 'Bundles and kits'),
  MlkModule.reservations: ModuleSpec(status: _p, ar: 'الحجوزات والعربون', fr: 'Réservations et acomptes', en: 'Reservations and deposits'),
};

/// Why a module cannot be enabled or disabled now.
enum ModuleRefusal {
  /// Not in this shop's licence.
  notLicensed,

  /// Not built in this version.
  notAvailable,

  /// A module it needs is off ([ModuleCheck.others] lists them).
  missingDependency,

  /// Another enabled module needs it ([ModuleCheck.others]).
  neededByOthers,

  /// Open debts, instalments, reservations… must be settled first.
  activeTransactions,
}

/// Answer of [ModuleState.canEnable] / [ModuleState.canDisable].
class ModuleCheck {
  const ModuleCheck.ok()
      : refusal = null,
        others = const [];
  const ModuleCheck.refused(ModuleRefusal this.refusal, [this.others = const []]);

  final ModuleRefusal? refusal;
  final List<MlkModule> others;
  bool get allowed => refusal == null;
}

/// The modules of one company: what its licence allows and what the owner
/// turned on. Immutable: every change returns a new state.
class ModuleState {
  const ModuleState({required this.licensed, required this.enabled});

  final Set<MlkModule> licensed;
  final Set<MlkModule> enabled;

  /// Usable now: licensed, enabled and built. Services call this before
  /// doing anything that belongs to a module.
  bool isActive(MlkModule m) =>
      licensed.contains(m) && enabled.contains(m) && moduleSpecs[m]!.available;

  ModuleCheck canEnable(MlkModule m) {
    if (!licensed.contains(m)) {
      return const ModuleCheck.refused(ModuleRefusal.notLicensed);
    }
    if (!moduleSpecs[m]!.available) {
      return const ModuleCheck.refused(ModuleRefusal.notAvailable);
    }
    final missing = [
      for (final d in moduleSpecs[m]!.requires)
        if (!isActive(d)) d
    ];
    if (missing.isNotEmpty) {
      return ModuleCheck.refused(ModuleRefusal.missingDependency, missing);
    }
    return const ModuleCheck.ok();
  }

  /// [openTransactions]: unsettled items that belong to [m] (debts for
  /// credit sales, instalments…), counted by the caller.
  ModuleCheck canDisable(MlkModule m, {int openTransactions = 0}) {
    final needing = [
      for (final e in enabled)
        if (e != m && moduleSpecs[e]!.requires.contains(m)) e
    ]..sort((a, b) => a.index.compareTo(b.index));
    if (needing.isNotEmpty) {
      return ModuleCheck.refused(ModuleRefusal.neededByOthers, needing);
    }
    if (openTransactions > 0) {
      return const ModuleCheck.refused(ModuleRefusal.activeTransactions);
    }
    return const ModuleCheck.ok();
  }

  /// Turns [m] on; throws [StateError] when [canEnable] refuses.
  ModuleState enable(MlkModule m) {
    final c = canEnable(m);
    if (!c.allowed) throw StateError('module ${m.name}: ${c.refusal!.name}');
    return ModuleState(licensed: licensed, enabled: {...enabled, m});
  }

  /// Turns [m] off; its data stays in the database.
  ModuleState disable(MlkModule m, {int openTransactions = 0}) {
    final c = canDisable(m, openTransactions: openTransactions);
    if (!c.allowed) throw StateError('module ${m.name}: ${c.refusal!.name}');
    return ModuleState(licensed: licensed, enabled: {...enabled}..remove(m));
  }

  /// Enables the modules suggested for [activity] that the licence allows,
  /// dependencies first; modules already on stay on (no data is hidden).
  ModuleState applyActivity(BusinessActivity activity) {
    var s = this;
    // Dependencies come before the modules needing them in [MlkModule]
    // order only by chance: loop until nothing more can be added.
    var changed = true;
    while (changed) {
      changed = false;
      for (final m in activityPresets[activity]!) {
        if (!s.enabled.contains(m) && s.canEnable(m).allowed) {
          s = s.enable(m);
          changed = true;
        }
      }
    }
    return s;
  }

  /// Saved in the company settings (`modules.enabled`).
  String encodeEnabled() =>
      jsonEncode([for (final m in MlkModule.values) if (enabled.contains(m)) m.name]);

  /// Reads [encodeEnabled]; unknown names (newer version) are ignored,
  /// damaged text gives no module.
  static Set<MlkModule> decodeEnabled(String? text) {
    if (text == null || text.isEmpty) return {};
    try {
      final j = jsonDecode(text);
      if (j is! List) return {};
      final byName = {for (final m in MlkModule.values) m.name: m};
      return {
        for (final n in j)
          if (n is String && byName.containsKey(n)) byName[n]!
      };
    } on FormatException {
      return {};
    }
  }
}

/// Shop types offered by the first-start wizard.
enum BusinessActivity {
  grocery,
  supermarket,
  phoneShop,
  phonePartsShop,
  repairWorkshop,
  clothing,
  shoes,
  autoParts,
  electricalSupplies,
  electronics,
  restaurant,
  cafe,
  bakery,
  wholesaler,
  digitalProducts,
  usedProducts,
  production,
  general,
  custom,
}

/// Modules suggested for each activity (only those licensed and built are
/// actually enabled). One project, no separate program per activity.
const Map<BusinessActivity, Set<MlkModule>> activityPresets = {
  BusinessActivity.grocery: {MlkModule.creditSales, MlkModule.expiry, MlkModule.scale, MlkModule.promotions},
  BusinessActivity.supermarket: {MlkModule.creditSales, MlkModule.expiry, MlkModule.scale, MlkModule.promotions, MlkModule.multiPos, MlkModule.customerDisplay, MlkModule.priceChecker, MlkModule.loyalty},
  BusinessActivity.phoneShop: {MlkModule.creditSales, MlkModule.serialNumbers, MlkModule.imei, MlkModule.warranty, MlkModule.usedProducts},
  BusinessActivity.phonePartsShop: {MlkModule.creditSales, MlkModule.partsCompatibility, MlkModule.warranty},
  BusinessActivity.repairWorkshop: {MlkModule.creditSales, MlkModule.phoneRepair, MlkModule.imei, MlkModule.warranty, MlkModule.afterSales, MlkModule.partsCompatibility},
  BusinessActivity.clothing: {MlkModule.creditSales, MlkModule.apparel, MlkModule.promotions},
  BusinessActivity.shoes: {MlkModule.creditSales, MlkModule.apparel, MlkModule.promotions},
  BusinessActivity.autoParts: {MlkModule.creditSales, MlkModule.autoParts},
  BusinessActivity.electricalSupplies: {MlkModule.creditSales, MlkModule.warranty},
  BusinessActivity.electronics: {MlkModule.creditSales, MlkModule.serialNumbers, MlkModule.warranty, MlkModule.afterSales, MlkModule.installments},
  BusinessActivity.restaurant: {MlkModule.restaurant, MlkModule.kitchenDisplay, MlkModule.delivery},
  BusinessActivity.cafe: {MlkModule.restaurant},
  BusinessActivity.bakery: {MlkModule.expiry, MlkModule.production, MlkModule.scale},
  BusinessActivity.wholesaler: {MlkModule.creditSales, MlkModule.multiWarehouse, MlkModule.cheques, MlkModule.bankAccounts},
  BusinessActivity.digitalProducts: {MlkModule.digitalProducts},
  BusinessActivity.usedProducts: {MlkModule.usedProducts, MlkModule.serialNumbers, MlkModule.warranty},
  BusinessActivity.production: {MlkModule.production, MlkModule.multiWarehouse},
  BusinessActivity.general: {MlkModule.creditSales},
  BusinessActivity.custom: {},
};

/// Modules on when the owner never chose: everything already built, so a
/// shop updating from an older version keeps every screen it had.
Set<MlkModule> get defaultEnabledModules =>
    {for (final m in MlkModule.values) if (moduleSpecs[m]!.available) m};

/// A service was asked for something that belongs to a module turned off.
class ModuleDisabledException implements Exception {
  const ModuleDisabledException(this.module);
  final MlkModule module;
  @override
  String toString() => 'ModuleDisabledException: ${module.name}';
}

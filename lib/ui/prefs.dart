/// Look and layout choices of this device (cashier buttons, home screen
/// tiles, receipt paper), saved in the settings table.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../data/database.dart';
import 'design/design.dart';
import 'shortcuts/shortcuts.dart';

/// How the cashier screen is laid out.
enum PosMode {
  /// Few big buttons, for a beginner.
  simple,

  /// Every button, smaller, keyboard first.
  pro,

  /// Big buttons and the number pad, for a touch screen.
  touch,
}

/// Receipt / invoice paper.
enum InvoicePaper { roll58, roll80, a5, a4 }

/// Buttons of the cashier, in their default order.
const defaultPosButtons = <PosAction>[
  PosAction.newInvoice,
  PosAction.search,
  PosAction.scanCamera,
  PosAction.addProduct,
  PosAction.editQty,
  PosAction.editPrice,
  PosAction.discount,
  PosAction.chooseCustomer,
  PosAction.holdInvoice,
  PosAction.recallInvoice,
  PosAction.deleteLine,
  PosAction.cancelInvoice,
  PosAction.returnGoods,
  PosAction.priceCheck,
  PosAction.printInvoice,
  PosAction.cashSession,
  PosAction.todaySales,
  PosAction.customerDisplay,
  PosAction.fullScreen,
  PosAction.debtSale,
  PosAction.pay,
];

/// Buttons shown in the simple mode.
const simplePosButtons = <PosAction>{
  PosAction.newInvoice,
  PosAction.search,
  PosAction.scanCamera,
  PosAction.editQty,
  PosAction.deleteLine,
  PosAction.holdInvoice,
  PosAction.recallInvoice,
  PosAction.printInvoice,
  PosAction.debtSale,
  PosAction.pay,
};

@immutable
class PosLayout {
  const PosLayout({
    this.mode = PosMode.pro,
    this.order = defaultPosButtons,
    this.hidden = const {},
    this.tileSize = TileSize.small,
    this.columns = 0,
    this.cartAtStart = true,
    this.showNumpad = false,
    this.showImages = true,
    this.showProductsPanel = true,
  });

  final PosMode mode;

  /// Every button, in the cashier's order.
  final List<PosAction> order;
  final Set<PosAction> hidden;
  final TileSize tileSize;

  /// Buttons per row (0: as many as fit).
  final int columns;

  /// The invoice table on the reading side (right in Arabic), or the other.
  final bool cartAtStart;
  final bool showNumpad;
  final bool showImages;

  /// Categories / favorites / best sellers under the search field.
  final bool showProductsPanel;

  List<PosAction> get visible => [for (final a in order) if (!hidden.contains(a)) a];

  /// The preset of a mode (keeps the button order).
  PosLayout withMode(PosMode m) => switch (m) {
        PosMode.simple => copyWith(
            mode: m,
            hidden: {for (final a in order) if (!simplePosButtons.contains(a)) a},
            tileSize: TileSize.large,
            showNumpad: false),
        PosMode.pro => copyWith(mode: m, hidden: const {}, tileSize: TileSize.small, showNumpad: false),
        PosMode.touch => copyWith(mode: m, hidden: const {}, tileSize: TileSize.large, showNumpad: true),
      };

  PosLayout copyWith({
    PosMode? mode,
    List<PosAction>? order,
    Set<PosAction>? hidden,
    TileSize? tileSize,
    int? columns,
    bool? cartAtStart,
    bool? showNumpad,
    bool? showImages,
    bool? showProductsPanel,
  }) =>
      PosLayout(
        mode: mode ?? this.mode,
        order: order ?? this.order,
        hidden: hidden ?? this.hidden,
        tileSize: tileSize ?? this.tileSize,
        columns: columns ?? this.columns,
        cartAtStart: cartAtStart ?? this.cartAtStart,
        showNumpad: showNumpad ?? this.showNumpad,
        showImages: showImages ?? this.showImages,
        showProductsPanel: showProductsPanel ?? this.showProductsPanel,
      );

  Map<String, Object?> toJson() => {
        'mode': mode.name,
        'order': [for (final a in order) a.name],
        'hidden': [for (final a in hidden) a.name],
        'tile': tileSize.name,
        'columns': columns,
        'cartAtStart': cartAtStart,
        'numpad': showNumpad,
        'images': showImages,
        'products': showProductsPanel,
      };

  static PosLayout fromJson(Map<String, Object?> j) {
    T byName<T extends Enum>(List<T> values, Object? n, T fallback) =>
        values.firstWhere((v) => v.name == n, orElse: () => fallback);
    final order = <PosAction>[
      for (final n in (j['order'] as List? ?? const []))
        if (PosAction.values.any((a) => a.name == n)) PosAction.values.byName('$n'),
    ];
    // Buttons added by a newer release come at the end.
    for (final a in defaultPosButtons) {
      if (!order.contains(a)) order.add(a);
    }
    order.removeWhere((a) => !defaultPosButtons.contains(a));
    return PosLayout(
      mode: byName(PosMode.values, j['mode'], PosMode.pro),
      order: order,
      hidden: {
        for (final n in (j['hidden'] as List? ?? const []))
          if (PosAction.values.any((a) => a.name == n)) PosAction.values.byName('$n'),
      },
      tileSize: byName(TileSize.values, j['tile'], TileSize.small),
      columns: (j['columns'] as num?)?.toInt().clamp(0, 12) ?? 0,
      cartAtStart: j['cartAtStart'] != false,
      showNumpad: j['numpad'] == true,
      showImages: j['images'] != false,
      showProductsPanel: j['products'] != false,
    );
  }
}

/// Places of the app shown as tiles on the home screen.
const homeTileIds = <String>[
  'sale',
  'dashboard',
  'products',
  'inventory',
  'customers',
  'cash',
  'purchases',
  'suppliers',
  'invoices',
  'link',
  'settings',
];

@immutable
class HomeLayout {
  const HomeLayout({this.order = homeTileIds, this.hidden = const {}, this.tileSize = TileSize.large});
  final List<String> order;
  final Set<String> hidden;
  final TileSize tileSize;

  List<String> get visible => [for (final id in order) if (!hidden.contains(id)) id];

  HomeLayout copyWith({List<String>? order, Set<String>? hidden, TileSize? tileSize}) =>
      HomeLayout(order: order ?? this.order, hidden: hidden ?? this.hidden, tileSize: tileSize ?? this.tileSize);

  Map<String, Object?> toJson() => {'order': order, 'hidden': hidden.toList(), 'tile': tileSize.name};

  static HomeLayout fromJson(Map<String, Object?> j) {
    final order = [
      for (final n in (j['order'] as List? ?? const []))
        if (homeTileIds.contains(n)) '$n'
    ];
    for (final id in homeTileIds) {
      if (!order.contains(id)) order.add(id);
    }
    return HomeLayout(
      order: order,
      // «Settings» can never be hidden: it is the way back.
      hidden: {
        for (final n in (j['hidden'] as List? ?? const []))
          if (homeTileIds.contains(n) && n != 'settings') '$n'
      },
      tileSize: TileSize.values.firstWhere((v) => v.name == j['tile'], orElse: () => TileSize.large),
    );
  }
}

/// A preference saved as JSON in the settings table: [value] to read,
/// [update] to change and save.
class SavedPref<T> extends ValueNotifier<T> {
  SavedPref(this._db, this._key, super.value, this._from, this._to);
  final AppDatabase? _db;
  final String _key;
  final T Function(Map<String, Object?>) _from;
  final Map<String, Object?> Function(T) _to;

  Future<void> load() async {
    final raw = await _db?.readSetting(_key);
    if (raw == null) return;
    try {
      super.value = _from((jsonDecode(raw) as Map).cast<String, Object?>());
    } catch (_) {}
  }

  Future<void> update(T v) async {
    value = v;
    await _db?.writeSetting(_key, jsonEncode(_to(v)));
  }
}

/// Every look/layout choice of this device, loaded once.
class UiPrefs {
  UiPrefs([this.db])
      : shortcuts = ShortcutsController(db: db),
        pos = SavedPref(db, 'ui.pos', const PosLayout(), PosLayout.fromJson, (v) => v.toJson()),
        home = SavedPref(db, 'ui.home', const HomeLayout(), HomeLayout.fromJson, (v) => v.toJson()),
        paper = SavedPref(db, 'print.paper', InvoicePaper.roll80,
            (j) => InvoicePaper.values.firstWhere((p) => p.name == j['paper'], orElse: () => InvoicePaper.roll80),
            (v) => {'paper': v.name}),
        beep = SavedPref(db, 'pos.beep', true, (j) => j['on'] != false, (v) => {'on': v}),
        favorites = SavedPref(db, 'pos.favorites', const <String>[],
            (j) => [for (final x in (j['ids'] as List? ?? const [])) '$x'], (v) => {'ids': v});

  final AppDatabase? db;
  final ShortcutsController shortcuts;
  final SavedPref<PosLayout> pos;
  final SavedPref<HomeLayout> home;
  final SavedPref<InvoicePaper> paper;

  /// Sound when a barcode is read (Settings → Cashier screen).
  final SavedPref<bool> beep;

  /// Products pinned on the cashier screen.
  final SavedPref<List<String>> favorites;

  /// The cashier screen hides the app's menus (F11).
  final fullScreen = ValueNotifier<bool>(false);

  Future<void>? _loading;
  Future<void> ensureLoaded() => _loading ??= Future.wait([
        shortcuts.load(),
        pos.load(),
        home.load(),
        paper.load(),
        beep.load(),
        favorites.load(),
      ]);

  Future<void> toggleFavorite(String productId) {
    final list = [...favorites.value];
    list.contains(productId) ? list.remove(productId) : list.add(productId);
    return favorites.update(list);
  }
}

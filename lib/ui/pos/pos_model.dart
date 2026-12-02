/// What the cashier screen holds in memory: open invoices (tickets), their
/// lines, and the invoices put on hold (kept on disk).
library;

import 'dart:convert';

import '../../data/database.dart';
import '../../domain/pricing.dart';
import '../../services/catalog_service.dart';

class PosLine {
  PosLine(this.view, {this.qty = 1, this.price, this.discount = 0});
  ProductView view;
  int qty;

  /// Price typed by the seller (null: the price of the chosen tier).
  int? price;

  /// Discount per unit, in centimes.
  int discount;

  String get productId => view.product.id;
}

/// One open invoice (several can be open at once).
class PosTicket {
  PosTicket(this.number);

  /// 1, 2, 3… shown on its tab.
  final int number;
  final lines = <PosLine>[];
  int selected = -1;
  PriceTier tier = PriceTier.retail;
  String? customerId;

  /// Held invoice this ticket came from (removed from the list once sold).
  String? heldId;

  bool get isEmpty => lines.isEmpty;

  int priceOf(ProductView v) => v.tierPrices[tier] ?? v.tierPrices[PriceTier.retail] ?? 0;
  int basePrice(PosLine l) => l.price ?? priceOf(l.view);

  /// Price actually charged per unit (after the discount).
  int unitPrice(PosLine l) {
    final p = basePrice(l) - l.discount;
    return p < 0 ? 0 : p;
  }

  int lineTotal(PosLine l) => l.qty * unitPrice(l);
  int get total => lines.fold(0, (a, l) => a + lineTotal(l));
  int get pieces => lines.fold(0, (a, l) => a + l.qty);
  int get discountTotal => lines.fold(0, (a, l) => a + l.qty * l.discount);

  PosLine? get current => selected >= 0 && selected < lines.length ? lines[selected] : null;

  /// Adds one of [v] (one more if it is already there).
  void add(ProductView v, {int qty = 1}) {
    final i = lines.indexWhere((l) => l.productId == v.product.id);
    if (i >= 0) {
      lines[i].qty += qty;
      selected = i;
    } else {
      lines.add(PosLine(v, qty: qty));
      selected = lines.length - 1;
    }
  }

  void removeAt(int i) {
    lines.removeAt(i);
    selected = lines.isEmpty ? -1 : (i >= lines.length ? lines.length - 1 : i);
  }

  void clear() {
    lines.clear();
    selected = -1;
    customerId = null;
    tier = PriceTier.retail;
    heldId = null;
  }
}

/// An invoice put on hold, kept on disk (it survives closing the app).
class HeldInvoice {
  const HeldInvoice({
    required this.id,
    required this.at,
    required this.lines,
    required this.totalCentimes,
    this.customerId,
    this.tier = 'retail',
  });

  final String id;
  final DateTime at;
  final List<({String productId, int qty, int? price, int discount})> lines;
  final int totalCentimes;
  final String? customerId;
  final String tier;

  Map<String, Object?> toJson() => {
        'id': id,
        'at': at.toIso8601String(),
        'total': totalCentimes,
        'customer': customerId,
        'tier': tier,
        'lines': [
          for (final l in lines) {'p': l.productId, 'q': l.qty, 'price': l.price, 'd': l.discount}
        ],
      };

  static HeldInvoice? fromJson(Map<String, Object?> j) {
    try {
      return HeldInvoice(
        id: j['id'] as String,
        at: DateTime.parse(j['at'] as String),
        totalCentimes: (j['total'] as num).toInt(),
        customerId: j['customer'] as String?,
        tier: (j['tier'] as String?) ?? 'retail',
        lines: [
          for (final l in (j['lines'] as List).cast<Map>())
            (
              productId: l['p'] as String,
              qty: (l['q'] as num).toInt(),
              price: (l['price'] as num?)?.toInt(),
              discount: (l['d'] as num?)?.toInt() ?? 0,
            ),
        ],
      );
    } catch (_) {
      return null;
    }
  }
}

/// Invoices on hold, saved in the settings table of this device.
class HeldInvoices {
  HeldInvoices(this.db);
  final AppDatabase db;
  static const key = 'pos.held';

  Future<List<HeldInvoice>> list() async {
    final raw = await db.readSetting(key);
    if (raw == null) return const [];
    try {
      return [
        for (final j in (jsonDecode(raw) as List).cast<Map>())
          if (HeldInvoice.fromJson(j.cast<String, Object?>()) case final h?) h
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _write(List<HeldInvoice> l) =>
      db.writeSetting(key, jsonEncode([for (final h in l) h.toJson()]));

  /// Keeps [t] on hold; returns its id.
  Future<String> hold(PosTicket t) async {
    final id = t.heldId ?? newId();
    final h = HeldInvoice(
      id: id,
      at: DateTime.now(),
      totalCentimes: t.total,
      customerId: t.customerId,
      tier: t.tier.name,
      lines: [
        for (final l in t.lines) (productId: l.productId, qty: l.qty, price: l.price, discount: l.discount)
      ],
    );
    final all = [for (final x in await list()) if (x.id != id) x, h];
    await _write(all);
    return id;
  }

  Future<void> remove(String id) async => _write([for (final x in await list()) if (x.id != id) x]);

  /// The held invoice back as a ticket (products read again: prices and
  /// stock as they are now; products deleted since are skipped).
  Future<PosTicket> restore(HeldInvoice h, int number, CatalogService catalog) async {
    final t = PosTicket(number)
      ..heldId = h.id
      ..customerId = h.customerId
      ..tier = PriceTier.values.firstWhere((x) => x.name == h.tier, orElse: () => PriceTier.retail);
    for (final l in h.lines) {
      try {
        final v = await catalog.productView(l.productId);
        t.lines.add(PosLine(v, qty: l.qty, price: l.price, discount: l.discount));
      } on ProductNotFoundException {
        continue;
      }
    }
    t.selected = t.lines.isEmpty ? -1 : 0;
    return t;
  }
}

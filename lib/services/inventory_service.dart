import 'package:drift/drift.dart';

import '../data/database.dart';
import '../domain/period.dart';
import 'catalog_service.dart';

/// One product in the inventory of a period.
class InventoryLine {
  const InventoryLine({
    required this.productId,
    required this.nameAr,
    this.nameFr,
    required this.archived,
    required this.opening,
    required this.purchased,
    required this.sold,
    required this.adjusted,
    required this.counted,
    required this.closing,
    this.lastCountAt,
    this.lastCountQty,
  });

  final String productId;
  final String nameAr;
  final String? nameFr;
  final bool archived;

  /// Stock at the start of the period.
  final int opening;

  /// Units in from purchases (≥ 0).
  final int purchased;

  /// Units out by sales (≥ 0).
  final int sold;

  /// Manual in/out (+ in, − out).
  final int adjusted;

  /// Corrections from physical counts (+ found, − missing).
  final int counted;

  /// Stock at the end of the period.
  final int closing;
  final DateTime? lastCountAt;
  final int? lastCountQty;

  String nameFor(String lang) =>
      lang == 'fr' && (nameFr ?? '').isNotEmpty ? nameFr! : nameAr;

  Map<String, dynamic> toJson() => {
        'productId': productId,
        'nameAr': nameAr,
        'nameFr': nameFr,
        'archived': archived,
        'opening': opening,
        'purchased': purchased,
        'sold': sold,
        'adjusted': adjusted,
        'counted': counted,
        'closing': closing,
        'lastCountAt': lastCountAt?.toIso8601String(),
        'lastCountQty': lastCountQty,
      };

  factory InventoryLine.fromJson(Map<String, dynamic> j) => InventoryLine(
        productId: '${j['productId']}',
        nameAr: '${j['nameAr']}',
        nameFr: j['nameFr'] as String?,
        archived: j['archived'] == true,
        opening: (j['opening'] as num).toInt(),
        purchased: (j['purchased'] as num).toInt(),
        sold: (j['sold'] as num).toInt(),
        adjusted: (j['adjusted'] as num).toInt(),
        counted: (j['counted'] as num).toInt(),
        closing: (j['closing'] as num).toInt(),
        lastCountAt: DateTime.tryParse('${j['lastCountAt'] ?? ''}'),
        lastCountQty: (j['lastCountQty'] as num?)?.toInt(),
      );
}

/// Inventory of a period: for each product, stock at the start, what came
/// in and went out, count corrections, and stock at the end.
class InventoryReport {
  const InventoryReport(this.period, this.lines, {this.countsInPeriod = 0});
  final Period period;
  final List<InventoryLine> lines;

  /// Physical counts approved during the period.
  final int countsInPeriod;

  int get totalClosing => lines.fold(0, (a, l) => a + l.closing);

  InventoryLine? line(String productId) {
    for (final l in lines) {
      if (l.productId == productId) return l;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        ...period.toQuery(),
        'countsInPeriod': countsInPeriod,
        'lines': [for (final l in lines) l.toJson()],
      };

  factory InventoryReport.fromJson(Map<String, dynamic> j) => InventoryReport(
        Period(DateTime.parse('${j['from']}'), DateTime.parse('${j['to']}')),
        [
          for (final l in (j['lines'] as List? ?? const []))
            InventoryLine.fromJson((l as Map).cast<String, dynamic>())
        ],
        countsInPeriod: (j['countsInPeriod'] as num?)?.toInt() ?? 0,
      );
}

/// What a stock change produced (ids to queue for the shop computer).
class StockChange {
  const StockChange(this.opId, this.productId, this.delta);

  /// Id of the count / adjustment (also the movement's refId).
  final String opId;
  final String productId;
  final int delta;
}

/// Manual stock in/out, physical counts, and the inventory report.
class InventoryService {
  InventoryService(this.db, {this.onStockOp, this.onCommitted});
  final AppDatabase db;

  /// Runs inside the change's transaction (a linked phone queues it for
  /// the shop computer here): kind is `stock_adjust` or `stock_count`.
  final Future<void> Function(String kind, String opId, String productId)? onStockOp;

  /// Runs after the change is saved (a linked phone syncs right away).
  final void Function()? onCommitted;

  Future<void> _exists(String productId) async {
    final p = await (db.select(db.products)..where((x) => x.id.equals(productId)))
        .getSingleOrNull();
    if (p == null) throw ProductNotFoundException(productId);
  }

  /// Stock of a product now (sum of all movements).
  Future<int> stockOf(String productId) => stockAt(productId, null);

  /// Stock of a product at time [at] (movements before or at it), or now.
  Future<int> stockAt(String productId, DateTime? at) async {
    final total = db.stockMovements.qty.sum();
    final q = db.selectOnly(db.stockMovements)
      ..addColumns([total])
      ..where(db.stockMovements.productId.equals(productId) &
          (at == null
              ? const Constant(true)
              : db.stockMovements.at.isSmallerOrEqualValue(at)));
    return await q.map((r) => r.read(total)).getSingle() ?? 0;
  }

  /// Puts units in ([delta] > 0) or takes them out ([delta] < 0) by hand
  /// (breakage, gift, return…). Stock is never typed as a number.
  Future<StockChange> adjustStock(String productId, int delta,
      {String? note, DateTime? at}) async {
    if (delta == 0) throw ArgumentError.value(delta, 'delta', 'must not be 0');
    final r = await db.transaction(() async {
      await _exists(productId);
      final opId = newId();
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
            productId: productId,
            qty: delta,
            kind: 'adjust',
            refId: Value(opId),
            at: Value(at ?? DateTime.now()),
          ));
      await _touch(productId);
      await onStockOp?.call('stock_adjust', opId, productId);
      return StockChange(opId, productId, delta);
    });
    onCommitted?.call();
    return r;
  }

  /// Approves a physical count: the shelf has [countedQty]. The difference
  /// with the software's stock is written as one `count` movement, and the
  /// count is kept for the inventory history.
  Future<StockChange> recordCount(String productId, int countedQty,
      {String? note, DateTime? at}) async {
    if (countedQty < 0) {
      throw ArgumentError.value(countedQty, 'countedQty', 'must be ≥ 0');
    }
    final r = await db.transaction(() async {
      await _exists(productId);
      final when = at ?? DateTime.now();
      final expected = await stockAt(productId, at == null ? null : when);
      final c = await applyCount(
          id: newId(), productId: productId, countedQty: countedQty,
          expectedQty: expected, at: when, note: note);
      await onStockOp?.call('stock_count', c.id, productId);
      return StockChange(c.id, productId, c.deltaQty);
    });
    onCommitted?.call();
    return r;
  }

  /// Writes a count whose expected stock is already known (also used by
  /// the computer for counts made on a phone). Call inside a transaction.
  Future<StockCount> applyCount({
    required String id,
    required String productId,
    required int countedQty,
    required int expectedQty,
    required DateTime at,
    String? note,
    String deviceId = 'local',
    String? movementId,
  }) async {
    final delta = countedQty - expectedQty;
    final count = StockCount(
      id: id,
      productId: productId,
      countedQty: countedQty,
      expectedQty: expectedQty,
      deltaQty: delta,
      at: at,
      note: note,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      deviceId: deviceId,
    );
    await db.into(db.stockCounts).insert(count);
    if (delta != 0) {
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
            id: Value(movementId ?? newId()),
            productId: productId,
            qty: delta,
            kind: 'count',
            refId: Value(id),
            at: Value(at),
            deviceId: Value(deviceId),
          ));
    }
    await _touch(productId);
    return count;
  }

  Future<void> _touch(String productId) =>
      (db.update(db.products)..where((p) => p.id.equals(productId)))
          .write(ProductsCompanion(updatedAt: Value(DateTime.now())));

  /// Counts approved for a product, newest first.
  Future<List<StockCount>> countsOf(String productId, {Period? period}) =>
      (db.select(db.stockCounts)
            ..where((c) =>
                c.productId.equals(productId) &
                (period == null
                    ? const Constant(true)
                    : c.at.isBiggerOrEqualValue(period.from) &
                        c.at.isSmallerThanValue(period.to)))
            ..orderBy([(c) => OrderingTerm.desc(c.at)]))
          .get();

  /// Inventory of [period] for every product (archived ones only when they
  /// moved or still have stock, or when [includeArchived]).
  Future<InventoryReport> report(Period period, {bool includeArchived = false}) async {
    final products = await (db.select(db.products)
          ..orderBy([(p) => OrderingTerm.asc(p.nameAr)]))
        .get();

    // One pass over the movements, grouped by product and kind:
    // before the period (opening) and inside it.
    final rows = await db.customSelect(
      'SELECT product_id AS p, kind AS k, '
      'SUM(CASE WHEN "at" < ?1 THEN qty ELSE 0 END) AS before_q, '
      'SUM(CASE WHEN "at" >= ?1 AND "at" < ?2 THEN qty ELSE 0 END) AS in_q, '
      'SUM(CASE WHEN "at" < ?2 THEN qty ELSE 0 END) AS until_q '
      'FROM stock_movements GROUP BY product_id, kind',
      variables: [Variable.withDateTime(period.from), Variable.withDateTime(period.to)],
      readsFrom: {db.stockMovements},
    ).get();
    final opening = <String, int>{}, closing = <String, int>{};
    final byKind = <String, Map<String, int>>{};
    for (final r in rows) {
      final p = r.read<String>('p');
      opening[p] = (opening[p] ?? 0) + (r.read<int>('before_q'));
      closing[p] = (closing[p] ?? 0) + (r.read<int>('until_q'));
      final k = r.read<String>('k');
      (byKind[p] ??= {})[k] = (byKind[p]![k] ?? 0) + (r.read<int>('in_q'));
    }

    final counts = await (db.select(db.stockCounts)
          ..where((c) => c.at.isSmallerThanValue(period.to))
          ..orderBy([(c) => OrderingTerm.asc(c.at)]))
        .get();
    final lastCount = <String, StockCount>{};
    var inPeriod = 0;
    for (final c in counts) {
      lastCount[c.productId] = c;
      if (period.contains(c.at)) inPeriod++;
    }

    final lines = <InventoryLine>[];
    for (final p in products) {
      final k = byKind[p.id] ?? const {};
      final moved = k.values.any((v) => v != 0);
      if (p.archived && !includeArchived && !moved && (closing[p.id] ?? 0) == 0) continue;
      var purchased = 0, sold = 0, adjusted = 0, counted = 0;
      k.forEach((kind, q) {
        switch (kind) {
          case 'purchase':
            purchased += q;
          case 'sale':
            sold += -q;
          case 'count':
            counted += q;
          default: // adjust, hub_base
            adjusted += q;
        }
      });
      final lc = lastCount[p.id];
      lines.add(InventoryLine(
        productId: p.id,
        nameAr: p.nameAr,
        nameFr: p.nameFr,
        archived: p.archived,
        opening: opening[p.id] ?? 0,
        purchased: purchased,
        sold: sold,
        adjusted: adjusted,
        counted: counted,
        closing: closing[p.id] ?? 0,
        lastCountAt: lc?.at,
        lastCountQty: lc?.countedQty,
      ));
    }
    return InventoryReport(period, lines, countsInPeriod: inPeriod);
  }
}

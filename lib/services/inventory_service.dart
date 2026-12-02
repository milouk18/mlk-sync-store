import 'package:drift/drift.dart';

import '../data/database.dart';
import '../domain/permissions.dart';
import 'auth_service.dart';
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
      lang != 'ar' && (nameFr ?? '').isNotEmpty ? nameFr! : nameAr;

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
  const StockChange(this.opId, this.productId, this.delta,
      {this.status = CountStatus.approved, this.waitingFor = const []});

  /// Id of the count / adjustment (also the movement's refId).
  final String opId;
  final String productId;
  final int delta;

  /// Counts only: approved, waiting (draft) or recount.
  final String status;

  /// Draft: names of the phones it waits for.
  final List<String> waitingFor;
}

abstract final class CountStatus {
  static const approved = 'approved';

  /// Draft: a linked phone may still hold sales made before the count.
  static const waiting = 'waiting';

  /// A phone sale is too close to the count time to know whether the
  /// counted quantity included it: the product must be counted again.
  static const recount = 'recount';
  static const superseded = 'superseded';
  static const cancelled = 'cancelled';
  static const open = [waiting, recount];
}

/// A count not approved yet, as shown to the owner.
class CountDraft {
  const CountDraft(this.count, this.productName, this.waitingFor);
  final StockCount count;
  final String productName;

  /// Names of the phones that still have to sync.
  final List<String> waitingFor;
}

/// Settings (seconds) of how counts are matched with phone sales.
abstract final class CountSettings {
  /// A phone sale this long before the count (or less) may or may not have
  /// been on the shelf when it was counted.
  static const windowKey = 'inventory.countWindowSec';
  static const windowDefault = 120;

  /// Error allowed on the phone's clock after correction.
  static const marginKey = 'inventory.clockMarginSec';
  static const marginDefault = 5;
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
    db.access.require(Perm.manageStock);
    final r = await db.transaction(() async {
      await _exists(productId);
      await db.audit('stock.adjust', entity: 'product', entityId: productId, after: {'delta': delta, 'note': note});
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

  /// A physical count: the shelf has [countedQty] at [at] (now). The
  /// difference with the software's stock at that moment becomes one
  /// `count` movement. On the shop computer, while a linked phone may
  /// still hold sales made before the count, the count is kept as a draft
  /// (stock unchanged) and approved by [settleDrafts] once they arrived.
  Future<StockChange> recordCount(String productId, int countedQty,
      {String? note, DateTime? at}) async {
    if (countedQty < 0) {
      throw ArgumentError.value(countedQty, 'countedQty', 'must be ≥ 0');
    }
    db.access.require(Perm.manageStock);
    final r = await db.transaction(() async {
      await _exists(productId);
      await db.audit('stock.count', entity: 'product', entityId: productId,
          before: {'stock': await stockOf(productId)}, after: {'counted': countedQty});
      final c = await submitCount(
          id: newId(), productId: productId, countedQty: countedQty,
          at: at ?? DateTime.now(), note: note);
      await onStockOp?.call('stock_count', c.id, productId);
      return StockChange(c.id, productId, c.deltaQty,
          status: c.status, waitingFor: await _names(_ids(c.waitingFor)));
    });
    onCommitted?.call();
    return r;
  }

  Future<int> _seconds(String key, int def) async =>
      int.tryParse(await db.readSetting(key) ?? '') ?? def;

  static List<String> _ids(String? csv) =>
      (csv ?? '').split(',').where((x) => x.isNotEmpty).toList();

  Future<List<String>> _names(List<String> deviceIds) async {
    if (deviceIds.isEmpty) return const [];
    final rows = await (db.select(db.pairedDevices)..where((d) => d.id.isIn(deviceIds))).get();
    return [for (final r in rows) r.name];
  }

  /// Linked phones (except [except]) that have not yet confirmed sending
  /// everything they recorded up to [at] (+ clock margin).
  Future<List<String>> _phonesBehind(DateTime at, {String? except}) async {
    final margin = Duration(seconds: await _seconds(CountSettings.marginKey, CountSettings.marginDefault));
    final until = at.add(margin);
    final rows = await db.select(db.pairedDevices).get();
    return [
      for (final d in rows)
        if (d.id != except && (d.completeUntil == null || d.completeUntil!.isBefore(until))) d.id
    ];
  }

  /// Saves a count (also used by the computer for counts made on a phone,
  /// with [fromDevice] = that phone). Call inside a transaction.
  Future<StockCount> submitCount({
    required String id,
    required String productId,
    required int countedQty,
    required DateTime at,
    String? note,
    String deviceId = 'local',
    String? fromDevice,
    String? movementId,
  }) async {
    // A new count of the product replaces its drafts.
    await (db.update(db.stockCounts)
          ..where((c) => c.productId.equals(productId) & c.status.isIn(CountStatus.open)))
        .write(const StockCountsCompanion(status: Value(CountStatus.superseded)));
    final behind = await _phonesBehind(at, except: fromDevice);
    final count = StockCount(
      id: id,
      productId: productId,
      countedQty: countedQty,
      expectedQty: await stockAt(productId, at),
      deltaQty: 0,
      at: at,
      note: note,
      status: CountStatus.waiting,
      waitingFor: behind.join(','),
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      deviceId: deviceId,
    );
    await db.into(db.stockCounts).insert(count);
    if (behind.isNotEmpty) return count;
    return _finalize(count, movementId: movementId);
  }

  /// Approves the count, or asks for a recount when a phone sale or out
  /// is so close to the count time that nobody can tell if it was counted.
  Future<StockCount> _finalize(StockCount c, {String? movementId}) async {
    final window = Duration(seconds: await _seconds(CountSettings.windowKey, CountSettings.windowDefault));
    final margin = Duration(seconds: await _seconds(CountSettings.marginKey, CountSettings.marginDefault));
    final m = db.stockMovements;
    final close = await (db.select(m)
          ..where((x) =>
              x.productId.equals(c.productId) &
              x.kind.isIn(const ['sale', 'adjust', 'return']) &
              x.deviceId.isNotIn(['local', c.deviceId]) &
              x.at.isBiggerOrEqualValue(c.at.subtract(window + margin)) &
              x.at.isSmallerOrEqualValue(c.at.add(margin)))
          ..limit(1))
        .get();
    // Phone movements whose time is only known as a range (clock changed
    // while cut off) that may fall on either side of the count.
    final r = db.movementTimeRanges;
    final unsure = await (db.select(r)
          ..where((x) =>
              x.productId.equals(c.productId) &
              x.deviceId.isNotIn(['local', c.deviceId]) &
              x.earliest.isSmallerOrEqualValue(c.at.add(margin)) &
              x.latest.isBiggerOrEqualValue(c.at.subtract(window + margin)))
          ..limit(1))
        .get();
    if (close.isNotEmpty || unsure.isNotEmpty) {
      await (db.update(db.stockCounts)..where((x) => x.id.equals(c.id))).write(
          StockCountsCompanion(
              status: const Value(CountStatus.recount),
              waitingFor: const Value(null),
              updatedAt: Value(DateTime.now())));
      return c.copyWith(status: CountStatus.recount, waitingFor: const Value(null));
    }
    final expected = await stockAt(c.productId, c.at);
    final delta = c.countedQty - expected;
    if (delta != 0) {
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
            id: Value(movementId ?? newId()),
            productId: c.productId,
            qty: delta,
            kind: 'count',
            refId: Value(c.id),
            at: Value(c.at),
            deviceId: Value(c.deviceId),
          ));
    }
    await (db.update(db.stockCounts)..where((x) => x.id.equals(c.id))).write(StockCountsCompanion(
        expectedQty: Value(expected),
        deltaQty: Value(delta),
        status: const Value(CountStatus.approved),
        waitingFor: const Value(null),
        updatedAt: Value(DateTime.now())));
    await _touch(c.productId);
    return c.copyWith(
        expectedQty: expected,
        deltaQty: delta,
        status: CountStatus.approved,
        waitingFor: const Value(null));
  }

  /// Approves the drafts whose phones have now sent everything (called
  /// when a phone says so, when a phone is unlinked, and at start).
  /// Returns how many drafts changed.
  Future<int> settleDrafts() => db.transaction(() async {
        final drafts = await (db.select(db.stockCounts)
              ..where((c) => c.status.equals(CountStatus.waiting))
              ..orderBy([(c) => OrderingTerm.asc(c.at)]))
            .get();
        var changed = 0;
        for (final c in drafts) {
          final behind = await _phonesBehind(c.at, except: c.deviceId);
          if (behind.isEmpty) {
            await _finalize(c);
            changed++;
          } else if (behind.join(',') != c.waitingFor) {
            await (db.update(db.stockCounts)..where((x) => x.id.equals(c.id)))
                .write(StockCountsCompanion(waitingFor: Value(behind.join(','))));
            changed++;
          }
        }
        return changed;
      });

  /// Drafts and recount requests, oldest first, with the phones awaited.
  Future<List<CountDraft>> drafts() async {
    final rows = await (db.select(db.stockCounts).join([
      innerJoin(db.products, db.products.id.equalsExp(db.stockCounts.productId)),
    ])
          ..where(db.stockCounts.status.isIn(CountStatus.open))
          ..orderBy([OrderingTerm.asc(db.stockCounts.at)]))
        .get();
    return [
      for (final r in rows)
        CountDraft(r.readTable(db.stockCounts), r.readTable(db.products).nameAr,
            await _names(_ids(r.readTable(db.stockCounts).waitingFor))),
    ];
  }

  /// The owner drops a draft (the stock stays as it is).
  Future<void> cancelDraft(String countId) =>
      (db.update(db.stockCounts)
            ..where((c) => c.id.equals(countId) & c.status.isIn(CountStatus.open)))
          .write(const StockCountsCompanion(status: Value(CountStatus.cancelled)));

  Future<void> _touch(String productId) =>
      (db.update(db.products)..where((p) => p.id.equals(productId)))
          .write(ProductsCompanion(updatedAt: Value(DateTime.now())));

  /// Latest stock movements of a product (purchase, sale, return, in/out,
  /// count), newest first; the computer's base copy on a phone is left out.
  Future<List<StockMovement>> movementsOf(String productId, {int limit = 30}) =>
      (db.select(db.stockMovements)
            ..where((m) => m.productId.equals(productId) & m.kind.equals('hub_base').not())
            ..orderBy([(m) => OrderingTerm.desc(m.at), (m) => OrderingTerm.desc(m.createdAt)])
            ..limit(limit))
          .get();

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
          ..where((c) =>
              c.at.isSmallerThanValue(period.to) & c.status.equals(CountStatus.approved))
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
          case 'return':
            sold -= q; // brought back: sold net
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

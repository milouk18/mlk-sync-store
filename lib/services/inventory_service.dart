import 'package:drift/drift.dart';

import '../data/database.dart';
import '../domain/periods.dart';
import 'catalog_service.dart';

/// Receives each change made on this device, inside its transaction (the
/// phone queues it for the shop computer there, so a saved change is never
/// missing from the queue). [id] is fixed for ever.
typedef OpSink = Future<void> Function(String id, String kind, String? productId,
    Map<String, dynamic> payload, DateTime at);

/// Kinds of phone changes sent to the computer.
abstract final class OpKind {
  static const productCreate = 'product_create';
  static const productUpdate = 'product_update';
  static const productArchive = 'product_archive';
  static const stockMove = 'stock_move';
  static const countCommit = 'count_commit';
}

class CountAlreadyClosedException implements Exception {
  CountAlreadyClosedException(this.countId);
  final String countId;
  @override
  String toString() => 'CountAlreadyClosedException: $countId';
}

/// One product's line in the period stock report.
class StockReportRow {
  const StockReportRow({
    required this.productId,
    required this.nameAr,
    this.nameFr,
    required this.archived,
    required this.opening,
    required this.inQty,
    required this.outQty,
  });

  final String productId;
  final String nameAr;
  final String? nameFr;
  final bool archived;

  /// Stock at the start of the period.
  final int opening;

  /// Units that came in / went out during the period (adjustments included).
  final int inQty, outQty;

  /// Stock at the end of the period.
  int get closing => opening + inQty - outQty;

  String nameFor(String lang) =>
      lang == 'fr' && (nameFr ?? '').isNotEmpty ? nameFr! : nameAr;

  Map<String, dynamic> toJson() => {
        'productId': productId,
        'nameAr': nameAr,
        'nameFr': nameFr,
        'archived': archived,
        'opening': opening,
        'in': inQty,
        'out': outQty,
      };

  factory StockReportRow.fromJson(Map<String, dynamic> j) => StockReportRow(
        productId: '${j['productId']}',
        nameAr: '${j['nameAr']}',
        nameFr: j['nameFr'] as String?,
        archived: j['archived'] == true,
        opening: (j['opening'] as num).toInt(),
        inQty: (j['in'] as num).toInt(),
        outQty: (j['out'] as num).toInt(),
      );
}

/// One counted product, with what the system expected at counting time.
class CountLineView {
  const CountLineView(this.line, this.nameAr, this.nameFr);
  final InventoryCountLine line;
  final String nameAr;
  final String? nameFr;

  /// Counted − theoretical (negative: units missing).
  int get difference => line.countedQty - line.theoreticalQty;

  String nameFor(String lang) =>
      lang == 'fr' && (nameFr ?? '').isNotEmpty ? nameFr! : nameAr;
}

/// Stock changes by hand, archiving, product changes that a linked phone
/// sends to the computer, physical counts and the period stock report.
class InventoryService {
  InventoryService(this.db, {this.onOp}) : catalog = CatalogService(db);

  final AppDatabase db;
  final CatalogService catalog;
  final OpSink? onOp;

  // ------------------------------------------------------------ products

  /// New product; on a linked phone the computer gets it too.
  Future<String> createProduct(ProductInput input) => db.transaction(() async {
        final id = await catalog.saveProduct(input);
        final product =
            await (db.select(db.products)..where((p) => p.id.equals(id))).getSingle();
        final prices =
            await (db.select(db.productPrices)..where((p) => p.productId.equals(id))).get();
        await onOp?.call(newId(), OpKind.productCreate, id, {
          'product': product.toJson(),
          'barcodes': await catalog.barcodesOf(id),
          'prices': [for (final p in prices) p.toJson()],
        }, DateTime.now());
        return id;
      });

  /// Saves an existing product. The computer gets the new name / barcodes
  /// with the values they replace, so it can tell when the same field was
  /// changed on both devices.
  Future<void> updateProduct(ProductInput input) {
    final id = input.id;
    if (id == null) throw ArgumentError.value(input, 'input', 'needs an id');
    return db.transaction(() async {
      final before =
          await (db.select(db.products)..where((p) => p.id.equals(id))).getSingleOrNull();
      if (before == null) throw ProductNotFoundException(id);
      final codesBefore = await catalog.barcodesOf(id);
      await catalog.saveProduct(input);
      final after = await (db.select(db.products)..where((p) => p.id.equals(id))).getSingle();
      final codesAfter = await catalog.barcodesOf(id);
      final fields = <String, Map<String, dynamic>>{
        if (before.nameAr != after.nameAr)
          'nameAr': {'base': before.nameAr, 'value': after.nameAr},
        if (before.nameFr != after.nameFr)
          'nameFr': {'base': before.nameFr, 'value': after.nameFr},
        if (codesBefore.join('\n') != codesAfter.join('\n'))
          'barcodes': {'base': codesBefore, 'value': codesAfter},
      };
      if (fields.isNotEmpty) {
        await onOp?.call(newId(), OpKind.productUpdate, id,
            {'productId': id, 'fields': fields}, DateTime.now());
      }
    });
  }

  /// Archive: the product leaves the sale lists; its invoices and moves
  /// stay. Its stock is not touched.
  Future<void> setArchived(String productId, bool archived) => db.transaction(() async {
        await catalog.setArchived(productId, archived);
        await onOp?.call(newId(), OpKind.productArchive, productId,
            {'productId': productId, 'archived': archived}, DateTime.now());
      });

  // --------------------------------------------------------------- stock

  /// Units in (positive [qty]) or out (negative) by hand. The product stays
  /// listed whatever its stock. Returns the movement id.
  Future<String> moveStock(String productId, int qty, {String? note, DateTime? at}) {
    if (qty == 0) throw ArgumentError.value(qty, 'qty', 'must not be 0');
    return db.transaction(() async {
      final exists = await (db.select(db.products)..where((p) => p.id.equals(productId)))
          .getSingleOrNull();
      if (exists == null) throw ProductNotFoundException(productId);
      final opId = newId();
      final when = at ?? DateTime.now();
      final move = StockMovement(
        id: newId(),
        productId: productId,
        qty: qty,
        kind: qty > 0 ? 'manual_in' : 'manual_out',
        refId: opId,
        at: when,
        createdAt: when,
        updatedAt: when,
        deviceId: 'local',
      );
      await db.into(db.stockMovements).insert(move);
      await onOp?.call(opId, OpKind.stockMove, productId,
          {'movement': move.toJson(), if (note != null && note.isNotEmpty) 'note': note}, when);
      return move.id;
    });
  }

  Future<int> stockOf(String productId) => catalog.stockOf(productId);

  /// Opening stock, units in, units out and closing stock of every product
  /// for [period] (the last day included completely).
  Future<List<StockReportRow>> periodReport(Period period,
      {bool includeArchived = true}) async {
    final s = Variable.withDateTime(period.start);
    final e = Variable.withDateTime(period.end);
    final rows = await db.customSelect(
      'SELECT p.id AS id, p.name_ar AS name_ar, p.name_fr AS name_fr, p.archived AS archived, '
      'COALESCE(SUM(CASE WHEN m.at < ? THEN m.qty ELSE 0 END), 0) AS opening, '
      'COALESCE(SUM(CASE WHEN m.at >= ? AND m.at < ? AND m.qty > 0 THEN m.qty ELSE 0 END), 0) AS qin, '
      'COALESCE(SUM(CASE WHEN m.at >= ? AND m.at < ? AND m.qty < 0 THEN -m.qty ELSE 0 END), 0) AS qout '
      'FROM products p LEFT JOIN stock_movements m ON m.product_id = p.id '
      '${includeArchived ? '' : 'WHERE p.archived = 0 '}'
      'GROUP BY p.id ORDER BY p.name_ar',
      variables: [s, s, e, s, e],
      readsFrom: {db.products, db.stockMovements},
    ).get();
    return [
      for (final r in rows)
        StockReportRow(
          productId: r.read<String>('id'),
          nameAr: r.read<String>('name_ar'),
          nameFr: r.readNullable<String>('name_fr'),
          archived: r.read<bool>('archived'),
          opening: r.read<int>('opening'),
          inQty: r.read<int>('qin'),
          outQty: r.read<int>('qout'),
        ),
    ];
  }

  // ------------------------------------------------------ physical count

  /// Starts a physical count (or returns the one still open).
  Future<String> startCount({String? note}) => db.transaction(() async {
        final open = await openCount();
        if (open != null) return open.id;
        final id = newId();
        await db.into(db.inventoryCounts).insert(InventoryCountsCompanion.insert(
            id: Value(id), startedAt: DateTime.now(), note: Value(note)));
        return id;
      });

  Future<InventoryCount?> openCount() => (db.select(db.inventoryCounts)
        ..where((c) => c.status.equals('open'))
        ..orderBy([(c) => OrderingTerm.desc(c.startedAt)])
        ..limit(1))
      .getSingleOrNull();

  Future<InventoryCount> _openOrThrow(String countId) async {
    final c = await (db.select(db.inventoryCounts)..where((c) => c.id.equals(countId)))
        .getSingle();
    if (c.status != 'open') throw CountAlreadyClosedException(countId);
    return c;
  }

  /// Writes the counted quantity of a product. The stock the system shows
  /// right now is kept as the theoretical quantity: sales made after this
  /// moment stay counted when the count is approved.
  Future<void> setCounted(String countId, String productId, int counted,
          {DateTime? at}) =>
      db.transaction(() async {
        if (counted < 0) throw ArgumentError.value(counted, 'counted', 'must be ≥ 0');
        await _openOrThrow(countId);
        final when = at ?? DateTime.now();
        await db.into(db.inventoryCountLines).insertOnConflictUpdate(
            InventoryCountLinesCompanion.insert(
                countId: countId,
                productId: productId,
                theoreticalQty: await catalog.stockOf(productId),
                countedQty: counted,
                countedAt: when,
                updatedAt: Value(when)));
      });

  /// One more unit of a product found (one barcode reading). Returns the
  /// new counted quantity.
  Future<int> countOne(String countId, String productId) => db.transaction(() async {
        await _openOrThrow(countId);
        final line = await (db.select(db.inventoryCountLines)
              ..where((l) => l.countId.equals(countId) & l.productId.equals(productId)))
            .getSingleOrNull();
        if (line == null) {
          await setCounted(countId, productId, 1);
          return 1;
        }
        await (db.update(db.inventoryCountLines)
              ..where((l) => l.countId.equals(countId) & l.productId.equals(productId)))
            .write(InventoryCountLinesCompanion(
                countedQty: Value(line.countedQty + 1), updatedAt: Value(DateTime.now())));
        return line.countedQty + 1;
      });

  Future<void> removeLine(String countId, String productId) async {
    await _openOrThrow(countId);
    await (db.delete(db.inventoryCountLines)
          ..where((l) => l.countId.equals(countId) & l.productId.equals(productId)))
        .go();
  }

  Future<List<CountLineView>> countLines(String countId) async {
    final q = db.select(db.inventoryCountLines).join([
      innerJoin(db.products, db.products.id.equalsExp(db.inventoryCountLines.productId)),
    ])
      ..where(db.inventoryCountLines.countId.equals(countId))
      ..orderBy([OrderingTerm.asc(db.products.nameAr)]);
    return [
      for (final r in await q.get())
        CountLineView(r.readTable(db.inventoryCountLines), r.readTable(db.products).nameAr,
            r.readTable(db.products).nameFr),
    ];
  }

  /// Approves the count: one adjustment movement per product whose count
  /// differs (counted − theoretical at counting time), all linked to the
  /// count. Approving twice changes nothing the second time.
  Future<void> commitCount(String countId) => db.transaction(() async {
        final count = await _openOrThrow(countId);
        final now = DateTime.now();
        final lines = await (db.select(db.inventoryCountLines)
              ..where((l) => l.countId.equals(countId)))
            .get();
        final moves = <StockMovement>[];
        final done = <InventoryCountLine>[];
        for (final l in lines) {
          final diff = l.countedQty - l.theoreticalQty;
          final line = l.copyWith(adjustmentQty: Value(diff), updatedAt: now);
          await db.into(db.inventoryCountLines).insertOnConflictUpdate(line);
          done.add(line);
          if (diff == 0) continue;
          final m = StockMovement(
            id: newId(),
            productId: l.productId,
            qty: diff,
            kind: 'count',
            refId: countId,
            at: now,
            createdAt: now,
            updatedAt: now,
            deviceId: 'local',
          );
          await db.into(db.stockMovements).insert(m);
          moves.add(m);
        }
        final closed = count.copyWith(
            status: 'committed', committedAt: Value(now), updatedAt: now);
        await db.into(db.inventoryCounts).insertOnConflictUpdate(closed);
        // The count's id is the change's id: sent twice, applied once.
        await onOp?.call(countId, OpKind.countCommit, null, {
          'count': closed.toJson(),
          'lines': [for (final l in done) l.toJson()],
          'movements': [for (final m in moves) m.toJson()],
        }, now);
      });

  Future<void> cancelCount(String countId) async {
    await _openOrThrow(countId);
    await (db.update(db.inventoryCounts)..where((c) => c.id.equals(countId))).write(
        InventoryCountsCompanion(
            status: const Value('cancelled'), updatedAt: Value(DateTime.now())));
  }

  /// Counts started in [period] (all when null), newest first.
  Future<List<InventoryCount>> counts({Period? period}) {
    final q = db.select(db.inventoryCounts)
      ..orderBy([(c) => OrderingTerm.desc(c.startedAt)]);
    if (period != null) {
      q.where((c) =>
          c.startedAt.isBiggerOrEqualValue(period.start) &
          c.startedAt.isSmallerThanValue(period.end));
    }
    return q.get();
  }
}

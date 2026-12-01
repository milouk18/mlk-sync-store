import 'package:drift/drift.dart';

import '../data/database.dart';
import '../domain/payment.dart';
import '../domain/pricing.dart';
import 'catalog_service.dart';

class BelowCostException implements Exception {
  BelowCostException(this.productId, {required this.priceCentimes, required this.costCentimes});
  final String productId;
  final int priceCentimes;
  final int costCentimes;
  @override
  String toString() =>
      'BelowCostException: $productId sold at $priceCentimes, cost $costCentimes';
}

/// Only expired stock is left for this product.
class ExpiredBatchException implements Exception {
  ExpiredBatchException(this.productId);
  final String productId;
  @override
  String toString() => 'ExpiredBatchException: $productId';
}

class SaleLineInput {
  const SaleLineInput(this.productId, this.qty, this.unitPriceCentimes);
  final String productId;
  final int qty;
  final int unitPriceCentimes;

  int get totalCentimes => qty * unitPriceCentimes;
}

class SaleResult {
  const SaleResult(this.saleId, this.negativeStockProductIds);
  final String saleId;

  /// Products whose stock went below zero with this sale (sold before the
  /// purchase was entered). The sale is kept; the UI flags them.
  final List<String> negativeStockProductIds;
}

class BatchView {
  const BatchView({
    required this.batchId,
    required this.productId,
    required this.productName,
    required this.expiresOn,
    required this.remainingQty,
  });

  final String batchId;
  final String productId;
  final String productName;
  final DateTime? expiresOn;
  final int remainingQty;
}

class CashSummary {
  const CashSummary({
    required this.salesCount,
    required this.totalCentimes,
    required this.cashCentimes,
    required this.cardCentimes,
    required this.debtCentimes,
    required this.profitCentimes,
  });

  final int salesCount;
  final int totalCentimes;

  /// Cash expected in the drawer (card amounts are kept apart).
  final int cashCentimes;
  final int cardCentimes;
  final int debtCentimes;

  /// Real profit, computed with the actual purchase cost.
  final int profitCentimes;
}

DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

class SaleService {
  SaleService(this.db, {this.onSaleInTransaction}) : catalog = CatalogService(db);
  final AppDatabase db;
  final CatalogService catalog;

  /// Runs inside the sale's transaction (the phone queues the sale for the
  /// shop computer here, so a saved sale is never missing from the queue).
  final Future<void> Function(String saleId)? onSaleInTransaction;

  Future<String> addCustomer({required String name, String? phone}) async {
    final id = newId();
    await db.into(db.customers).insert(
        CustomersCompanion.insert(id: Value(id), name: name, phone: Value(phone)));
    return id;
  }

  Future<List<Customer>> customers() =>
      (db.select(db.customers)..orderBy([(c) => OrderingTerm.asc(c.name)])).get();

  /// Actual cost used for loss protection and profit: last purchase cost,
  /// falling back to the highest known supplier cost. Null when unknown.
  Future<int?> _actualCost(Product p) async {
    if (p.lastPurchaseCostCentimes != null) return p.lastPurchaseCostCentimes;
    return highestCost(await catalog.supplierPrices(p.id))?.unitCostCentimes;
  }

  Future<SaleResult> recordSale({
    required List<SaleLineInput> lines,
    required Payment payment,
    required bool allowBelowCost,
    bool allowExpired = false,
    DateTime? at,
  }) {
    if (lines.isEmpty) {
      throw ArgumentError.value(lines, 'lines', 'must not be empty');
    }
    for (final l in lines) {
      if (l.qty <= 0) throw ArgumentError.value(l.qty, 'qty', 'must be > 0');
      if (l.unitPriceCentimes < 0) {
        throw ArgumentError.value(
            l.unitPriceCentimes, 'unitPriceCentimes', 'must be ≥ 0');
      }
    }
    final total = lines.fold<int>(0, (a, l) => a + l.totalCentimes);
    validatePayment(payment, total);
    final when = at ?? DateTime.now();
    final today = _dayOf(when);

    return db.transaction(() async {
      final saleId = newId();
      await db.into(db.sales).insert(SalesCompanion.insert(
            id: Value(saleId),
            at: Value(when),
            totalCentimes: total,
            method: payment.method.name,
            cashCentimes: Value(payment.cashCentimes),
            cardCentimes: Value(payment.cardCentimes),
            debtCentimes: Value(payment.debtCentimes),
            cardReference: Value(payment.cardReference),
            customerId: Value(payment.customerId),
          ));

      final negative = <String>[];
      for (final l in lines) {
        final product = await (db.select(db.products)
              ..where((p) => p.id.equals(l.productId)))
            .getSingleOrNull();
        if (product == null) throw ProductNotFoundException(l.productId);

        final cost = await _actualCost(product);
        if (!allowBelowCost &&
            cost != null &&
            isBelowCost(sellCentimes: l.unitPriceCentimes, costCentimes: cost)) {
          throw BelowCostException(l.productId,
              priceCentimes: l.unitPriceCentimes, costCentimes: cost);
        }

        await db.into(db.saleLines).insert(SaleLinesCompanion.insert(
              saleId: saleId,
              productId: l.productId,
              qty: l.qty,
              unitPriceCentimes: l.unitPriceCentimes,
              unitCostCentimes: Value(cost ?? 0),
            ));

        // FEFO: take from the batch that expires first.
        var left = l.qty;
        final batches = await batchStock(l.productId);
        final usable = batches.where((b) =>
            b.remainingQty > 0 &&
            (allowExpired || b.expiresOn == null || !b.expiresOn!.isBefore(today)));
        final hasExpiredOnly = usable.isEmpty &&
            batches.any((b) => b.remainingQty > 0) &&
            !allowExpired;
        if (hasExpiredOnly) throw ExpiredBatchException(l.productId);

        for (final b in usable) {
          if (left == 0) break;
          final take = left < b.remainingQty ? left : b.remainingQty;
          await _out(l.productId, b.batchId, take, saleId, when);
          left -= take;
        }
        // Not enough stock: sell anyway, stock goes negative.
        if (left > 0) await _out(l.productId, null, left, saleId, when);

        await (db.update(db.products)..where((p) => p.id.equals(l.productId)))
            .write(ProductsCompanion(
          lastSaleAt: Value(when),
          lastSalePriceCentimes: Value(l.unitPriceCentimes),
          updatedAt: Value(DateTime.now()),
        ));
        if (await catalog.stockOf(l.productId) < 0 &&
            !negative.contains(l.productId)) {
          negative.add(l.productId);
        }
      }
      await onSaleInTransaction?.call(saleId);
      return SaleResult(saleId, negative);
    });
  }

  Future<void> _out(
      String productId, String? batchId, int qty, String saleId, DateTime at) {
    return db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
          productId: productId,
          batchId: Value(batchId),
          qty: -qty,
          kind: 'sale',
          refId: Value(saleId),
          at: Value(at),
        ));
  }

  /// Batches of a product with what is left in each, FEFO order
  /// (earliest expiry first, batches without expiry last, then oldest first).
  Future<List<BatchView>> batchStock(String productId) async {
    final product = await (db.select(db.products)
          ..where((p) => p.id.equals(productId)))
        .getSingle();
    final rows = await (db.select(db.batches)
          ..where((b) => b.productId.equals(productId)))
        .get();
    final sum = db.stockMovements.qty.sum();
    final q = db.selectOnly(db.stockMovements)
      ..addColumns([db.stockMovements.batchId, sum])
      ..where(db.stockMovements.productId.equals(productId) &
          db.stockMovements.batchId.isNotNull())
      ..groupBy([db.stockMovements.batchId]);
    final left = {
      for (final r in await q.get())
        r.read(db.stockMovements.batchId)!: r.read(sum) ?? 0,
    };
    rows.sort((a, b) {
      final ea = a.expiresOn, eb = b.expiresOn;
      if (ea != null && eb != null && ea != eb) return ea.compareTo(eb);
      if (ea == null && eb != null) return 1;
      if (ea != null && eb == null) return -1;
      return a.createdAt.compareTo(b.createdAt);
    });
    return [
      for (final b in rows)
        BatchView(
          batchId: b.id,
          productId: productId,
          productName: product.nameAr,
          expiresOn: b.expiresOn,
          remainingQty: left[b.id] ?? 0,
        ),
    ];
  }

  Future<List<BatchView>> _datedBatchesWithStock() async {
    final products = await (db.select(db.batches).join([
      innerJoin(db.products, db.products.id.equalsExp(db.batches.productId)),
    ])
          ..where(db.batches.expiresOn.isNotNull()))
        .map((r) => r.readTable(db.products).id)
        .get();
    final result = <BatchView>[];
    for (final id in products.toSet()) {
      result.addAll((await batchStock(id))
          .where((b) => b.expiresOn != null && b.remainingQty > 0));
    }
    result.sort((a, b) => a.expiresOn!.compareTo(b.expiresOn!));
    return result;
  }

  /// Batches still in stock that expire within each product's alert window
  /// (default 30 days), not yet expired.
  Future<List<BatchView>> expiringSoon({required DateTime today}) async {
    final d = _dayOf(today);
    final alertDays = {
      for (final p in await db.select(db.products).get()) p.id: p.expiryAlertDays,
    };
    return (await _datedBatchesWithStock()).where((b) {
      final limit = d.add(Duration(days: alertDays[b.productId] ?? 30));
      return !b.expiresOn!.isBefore(d) && !b.expiresOn!.isAfter(limit);
    }).toList();
  }

  /// Batches still in stock whose expiry date has passed.
  Future<List<BatchView>> expired({required DateTime today}) async {
    final d = _dayOf(today);
    return (await _datedBatchesWithStock())
        .where((b) => b.expiresOn!.isBefore(d))
        .toList();
  }

  /// Totals of one day: cash in drawer, card, debt and real profit.
  Future<CashSummary> daySummary(DateTime day) async {
    final start = _dayOf(day);
    final end = start.add(const Duration(days: 1));
    final sales = await (db.select(db.sales)
          ..where((s) =>
              s.at.isBiggerOrEqualValue(start) & s.at.isSmallerThanValue(end)))
        .get();
    var profit = 0;
    if (sales.isNotEmpty) {
      final lines = await (db.select(db.saleLines)
            ..where((l) => l.saleId.isIn(sales.map((s) => s.id))))
          .get();
      for (final l in lines) {
        profit += (l.unitPriceCentimes - l.unitCostCentimes) * l.qty;
      }
    }
    int sum(int Function(Sale) f) => sales.fold(0, (a, s) => a + f(s));
    return CashSummary(
      salesCount: sales.length,
      totalCentimes: sum((s) => s.totalCentimes),
      cashCentimes: sum((s) => s.cashCentimes),
      cardCentimes: sum((s) => s.cardCentimes),
      debtCentimes: sum((s) => s.debtCentimes),
      profitCentimes: profit,
    );
  }
}

import 'package:drift/drift.dart';

import '../data/database.dart';
import '../domain/modules.dart';
import '../domain/payment.dart';
import '../domain/permissions.dart';
import '../domain/pricing.dart';
import 'auth_service.dart';
import 'customer_service.dart';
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
/// Selling more than the stock needs the «negative stock» permission.
class NegativeStockException implements Exception {
  const NegativeStockException(this.productId, this.available);
  final String productId;
  final int available;
}

/// The customer's debt would go over his limit.
class DebtLimitException implements Exception {
  const DebtLimitException(this.customerId, {required this.limitCentimes, required this.balanceCentimes});
  final String customerId;
  final int limitCentimes;
  final int balanceCentimes;
}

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

/// More units brought back than are left on the invoice.
class ReturnTooLargeException implements Exception {
  ReturnTooLargeException(this.productId, this.left);
  final String productId;
  final int left;
  @override
  String toString() => 'ReturnTooLargeException: $productId, $left left';
}

class SaleCancelledException implements Exception {
  SaleCancelledException(this.saleId);
  final String saleId;
  @override
  String toString() => 'SaleCancelledException: $saleId';
}

/// What is left on an invoice for one product (sold − already returned).
class ReturnableLine {
  const ReturnableLine(this.productId, this.sold, this.returned, this.unitPriceCentimes);
  final String productId;
  final int sold;
  final int returned;
  final int unitPriceCentimes;
  int get left => sold - returned;
}

class SaleService {
  SaleService(this.db,
      {this.onSaleInTransaction, this.onReturnInTransaction, this.onCommitted, this.moduleActive})
      : catalog = CatalogService(db);
  final AppDatabase db;
  final CatalogService catalog;

  /// Runs inside the sale's transaction (the phone queues the sale for the
  /// shop computer here, so a saved sale is never missing from the queue).
  final Future<void> Function(String saleId)? onSaleInTransaction;

  /// Same for a return / cancellation.
  final Future<void> Function(String returnId)? onReturnInTransaction;

  /// After a return is saved (a linked phone syncs right away).
  final void Function()? onCommitted;

  /// Optional modules: a credit sale needs « البيع بالدين » turned on
  /// (null in tests: every module on).
  final bool Function(MlkModule)? moduleActive;

  /// Next invoice number of this device: `<block>-<sequence>`, the block
  /// being 000 on the computer and the one the computer gave each phone, so
  /// numbers never repeat across the shop's devices.
  ///
  /// The counter never goes back below the highest number already on this
  /// device's invoices (a counter lost or restored from an older backup
  /// would otherwise print the same number twice).
  Future<String> nextInvoiceNumber() async {
    final block = int.tryParse(await db.readSetting(barcodeBlockKey) ?? '') ?? 0;
    final prefix = (block % 1000).toString().padLeft(3, '0');
    final stored = int.tryParse(await db.readSetting('sale.seq') ?? '') ?? 0;
    final used = (await db.customSelect(
      "SELECT coalesce(MAX(CAST(substr(number, 5) AS INTEGER)), 0) AS m FROM sales "
      "WHERE device_id = 'local' AND number LIKE ?1",
      variables: [Variable.withString('$prefix-%')],
      readsFrom: {db.sales},
    ).getSingle())
        .read<int>('m');
    final seq = (stored > used ? stored : used) + 1;
    await db.writeSetting('sale.seq', '$seq');
    return '$prefix-${seq.toString().padLeft(6, '0')}';
  }

  /// Per product of the invoice: sold, already returned, unit price.
  Future<List<ReturnableLine>> returnable(String saleId) async {
    final rows = await db.customSelect(
      'SELECT l.product_id AS p, SUM(l.qty) AS sold, MIN(l.unit_price_centimes) AS price, '
      '(SELECT coalesce(SUM(r.qty), 0) FROM sale_return_lines r '
      ' JOIN sale_returns h ON h.id = r.return_id '
      ' WHERE h.sale_id = ?1 AND r.product_id = l.product_id) AS ret '
      'FROM sale_lines l WHERE l.sale_id = ?1 GROUP BY l.product_id',
      variables: [Variable.withString(saleId)],
      readsFrom: {db.saleLines, db.saleReturnLines, db.saleReturns},
    ).get();
    return [
      for (final r in rows)
        ReturnableLine(r.read<String>('p'), r.read<int>('sold'), r.read<int>('ret'),
            r.read<int>('price')),
    ];
  }

  /// Goods brought back on an invoice: [qtyByProduct] units of each product
  /// come back into stock. [cancelAll] brings back everything left and marks
  /// the invoice cancelled. Never more than what is left on the invoice.
  Future<String> returnItems(String saleId,
      {Map<String, int> qtyByProduct = const {},
      bool cancelAll = false,
      String? note,
      DateTime? at}) async {
    db.access.require(cancelAll ? Perm.cancelInvoices : Perm.returns);
    final id = await db.transaction(() async {
      final returnId = newId();
      await applyReturn(
        returnId: returnId,
        saleId: saleId,
        qtyByProduct: qtyByProduct,
        cancelAll: cancelAll,
        note: note,
        at: at ?? DateTime.now(),
      );
      await onReturnInTransaction?.call(returnId);
      await db.audit(cancelAll ? 'sale.cancel' : 'sale.return',
          entity: 'sale', entityId: saleId, after: {'return': returnId, 'qty': qtyByProduct, 'note': note});
      return returnId;
    });
    onCommitted?.call();
    return id;
  }

  /// Writes a return (also used by the computer for returns made on a
  /// phone, with [deviceId] = that phone and the phone's movement ids).
  /// Call inside a transaction.
  Future<void> applyReturn({
    required String returnId,
    required String saleId,
    required Map<String, int> qtyByProduct,
    required bool cancelAll,
    required DateTime at,
    String? note,
    String deviceId = 'local',
    Map<String, String> movementIds = const {},
  }) async {
    final sale = await (db.select(db.sales)..where((s) => s.id.equals(saleId))).getSingleOrNull();
    if (sale == null) throw ArgumentError.value(saleId, 'saleId', 'unknown invoice');
    if (sale.cancelledAt != null) throw SaleCancelledException(saleId);
    final lines = {for (final l in await returnable(saleId)) l.productId: l};
    final wanted = <String, int>{};
    if (cancelAll) {
      for (final l in lines.values) {
        if (l.left > 0) wanted[l.productId] = l.left;
      }
    } else {
      qtyByProduct.forEach((p, q) {
        if (q > 0) wanted[p] = q;
      });
    }
    if (wanted.isEmpty) throw ArgumentError.value(qtyByProduct, 'qtyByProduct', 'nothing to return');
    var total = 0;
    for (final e in wanted.entries) {
      final l = lines[e.key];
      if (l == null || e.value > l.left) throw ReturnTooLargeException(e.key, l?.left ?? 0);
      total += e.value * l.unitPriceCentimes;
    }
    await db.into(db.saleReturns).insert(SaleReturnsCompanion.insert(
          id: Value(returnId),
          saleId: saleId,
          at: Value(at),
          totalCentimes: total,
          cancelsSale: Value(cancelAll),
          note: Value(note),
          deviceId: Value(deviceId),
        ));
    for (final e in wanted.entries) {
      await db.into(db.saleReturnLines).insert(SaleReturnLinesCompanion.insert(
            returnId: returnId,
            productId: e.key,
            qty: e.value,
            unitPriceCentimes: lines[e.key]!.unitPriceCentimes,
            deviceId: Value(deviceId),
          ));
      await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
            id: Value(movementIds[e.key] ?? newId()),
            productId: e.key,
            qty: e.value,
            kind: 'return',
            refId: Value(returnId),
            at: Value(at),
            deviceId: Value(deviceId),
          ));
      await (db.update(db.products)..where((p) => p.id.equals(e.key)))
          .write(ProductsCompanion(updatedAt: Value(DateTime.now())));
    }
    if (cancelAll) {
      await (db.update(db.sales)..where((s) => s.id.equals(saleId)))
          .write(SalesCompanion(cancelledAt: Value(at)));
    }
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
  }) async {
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
    final access = db.access;
    access.require(Perm.sell);
    if (payment.debtCentimes > 0) {
      access.require(Perm.debtSale);
      if (moduleActive != null && !moduleActive!(MlkModule.creditSales)) {
        throw const ModuleDisabledException(MlkModule.creditSales);
      }
    }
    if (allowBelowCost) access.require(Perm.sellBelowCost);
    final when = at ?? DateTime.now();
    final today = _dayOf(when);

    return db.transaction(() async {
      // Debt limit of the customer (balance after this sale).
      if (payment.debtCentimes > 0 && payment.customerId != null) {
        final c = await (db.select(db.customers)..where((x) => x.id.equals(payment.customerId!)))
            .getSingleOrNull();
        final limit = c?.debtLimitCentimes;
        if (limit != null) {
          final owed = await CustomerService(db).balanceOf(payment.customerId!);
          if (owed + payment.debtCentimes > limit) {
            throw DebtLimitException(payment.customerId!, limitCentimes: limit, balanceCentimes: owed);
          }
        }
      }
      final overrides = <Map<String, Object?>>[];
      final saleId = newId();
      await db.into(db.sales).insert(SalesCompanion.insert(
            id: Value(saleId),
            number: Value(await nextInvoiceNumber()),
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

        // A price other than the product's own prices: discount (lower)
        // or price change (higher / no price), each its own permission.
        final tiers = await (db.select(db.productPrices)..where((p) => p.productId.equals(l.productId))).get();
        final own = {for (final t in tiers) t.priceCentimes};
        if (!own.contains(l.unitPriceCentimes)) {
          final lowest = own.isEmpty ? null : own.reduce((a, b) => a < b ? a : b);
          access.require(lowest != null && l.unitPriceCentimes < lowest ? Perm.discount : Perm.editPrices);
          overrides.add({'product': l.productId, 'price': l.unitPriceCentimes, 'list': own.toList()});
        }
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
        final stockAfter = await catalog.stockOf(l.productId);
        if (stockAfter < 0 && !negative.contains(l.productId)) {
          if (!access.can(Perm.negativeStock)) {
            throw NegativeStockException(l.productId, stockAfter + l.qty);
          }
          negative.add(l.productId);
        }
      }
      if (overrides.isNotEmpty || allowBelowCost || negative.isNotEmpty) {
        await db.audit('sale.override', entity: 'sale', entityId: saleId, after: {
          if (overrides.isNotEmpty) 'prices': overrides,
          if (allowBelowCost) 'belowCost': true,
          if (negative.isNotEmpty) 'negativeStock': negative,
        });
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

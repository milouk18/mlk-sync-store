import 'package:drift/drift.dart';

import '../data/database.dart';
import '../domain/permissions.dart';
import 'auth_service.dart';
import '../domain/pricing.dart';
import 'catalog_service.dart';

/// Thrown when a product that tracks expiry dates is bought without one.
class MissingExpiryException implements Exception {
  MissingExpiryException(this.productId);
  final String productId;
  @override
  String toString() => 'MissingExpiryException: $productId';
}

class PurchaseLineInput {
  const PurchaseLineInput(
    this.productId,
    this.qty,
    this.unitCostCentimes, {
    this.expiresOn,
    this.lotNumber,
  });

  final String productId;
  final int qty;
  final int unitCostCentimes;
  final DateTime? expiresOn;
  final String? lotNumber;
}

/// Expected profit of one purchase line if sold at the chosen tier price.
class PurchaseLinePreview {
  const PurchaseLinePreview({
    required this.productId,
    required this.qty,
    required this.unitCostCentimes,
    required this.tierPriceCentimes,
  });

  final String productId;
  final int qty;
  final int unitCostCentimes;

  /// Null when the product has no price for this tier yet.
  final int? tierPriceCentimes;

  int? get unitProfitCentimes =>
      tierPriceCentimes == null ? null : tierPriceCentimes! - unitCostCentimes;

  int? get lineProfitCentimes =>
      unitProfitCentimes == null ? null : unitProfitCentimes! * qty;

  /// Profit relative to cost, in percent (cost 120, price 180 → 50).
  double? get marginPercent =>
      unitProfitCentimes == null || unitCostCentimes == 0
          ? null
          : unitProfitCentimes! * 100 / unitCostCentimes;

  bool get belowCost =>
      tierPriceCentimes != null &&
      isBelowCost(sellCentimes: tierPriceCentimes!, costCentimes: unitCostCentimes);
}

class PurchaseProfitPreview {
  const PurchaseProfitPreview(this.lines);
  final List<PurchaseLinePreview> lines;

  /// Sum over lines that have a tier price.
  int get expectedProfitCentimes =>
      lines.fold(0, (a, l) => a + (l.lineProfitCentimes ?? 0));

  /// Expected profit relative to the cost of the priced lines, or null.
  double? get expectedMarginPercent {
    final cost = lines
        .where((l) => l.tierPriceCentimes != null)
        .fold<int>(0, (a, l) => a + l.unitCostCentimes * l.qty);
    return cost == 0 ? null : expectedProfitCentimes * 100 / cost;
  }
}

class ProposedOrderLine {
  const ProposedOrderLine({
    required this.productId,
    required this.productName,
    required this.qty,
    this.supplierName,
    this.unitCostCentimes,
  });

  final String productId;
  final String productName;
  final int qty;
  final String? supplierName;

  /// Cheapest known cost, null when the product has no supplier price.
  final int? unitCostCentimes;
}

class PurchaseService {
  PurchaseService(this.db) : catalog = CatalogService(db);
  final AppDatabase db;
  final CatalogService catalog;

  /// Records a purchase invoice in one transaction: a batch per line, the
  /// invoice and its lines, `+qty` stock movements, the supplier's price for
  /// each product, and the product's last-purchase fields.
  Future<String> recordPurchase({
    required String supplierId,
    required List<PurchaseLineInput> lines,
    DateTime? at,
  }) {
    db.access.require(Perm.purchases);
    if (lines.isEmpty) {
      throw ArgumentError.value(lines, 'lines', 'must not be empty');
    }
    for (final l in lines) {
      if (l.qty <= 0) throw ArgumentError.value(l.qty, 'qty', 'must be > 0');
      if (l.unitCostCentimes < 0) {
        throw ArgumentError.value(
            l.unitCostCentimes, 'unitCostCentimes', 'must be ≥ 0');
      }
    }
    final when = at ?? DateTime.now();

    return db.transaction(() async {
      final purchaseId = newId();
      final total =
          lines.fold<int>(0, (a, l) => a + l.qty * l.unitCostCentimes);
      await db.into(db.purchases).insert(PurchasesCompanion.insert(
            id: Value(purchaseId),
            supplierId: supplierId,
            at: Value(when),
            totalCentimes: total,
          ));

      for (final l in lines) {
        final product = await (db.select(db.products)
              ..where((p) => p.id.equals(l.productId)))
            .getSingleOrNull();
        if (product == null) throw ProductNotFoundException(l.productId);
        if (product.tracksExpiry && l.expiresOn == null) {
          throw MissingExpiryException(l.productId);
        }

        final lineId = newId();
        final batchId = newId();
        await db.into(db.batches).insert(BatchesCompanion.insert(
              id: Value(batchId),
              productId: l.productId,
              expiresOn: Value(l.expiresOn),
              lotNumber: Value(l.lotNumber),
              purchaseLineId: Value(lineId),
            ));
        await db.into(db.purchaseLines).insert(PurchaseLinesCompanion.insert(
              id: Value(lineId),
              purchaseId: purchaseId,
              productId: l.productId,
              batchId: Value(batchId),
              qty: l.qty,
              unitCostCentimes: l.unitCostCentimes,
            ));
        await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
              productId: l.productId,
              batchId: Value(batchId),
              qty: l.qty,
              kind: 'purchase',
              refId: Value(purchaseId),
              at: Value(when),
            ));
        await catalog.setSupplierPrice(
            l.productId, supplierId, l.unitCostCentimes);
        await (db.update(db.products)..where((p) => p.id.equals(l.productId)))
            .write(ProductsCompanion(
          lastPurchaseAt: Value(when),
          lastPurchaseSupplierId: Value(supplierId),
          lastPurchaseCostCentimes: Value(l.unitCostCentimes),
          updatedAt: Value(DateTime.now()),
        ));
      }
      return purchaseId;
    });
  }

  /// Expected profit if the purchased goods are sold at [tier] prices.
  Future<PurchaseProfitPreview> previewProfit(
    List<PurchaseLineInput> lines, {
    PriceTier tier = PriceTier.retail,
  }) async {
    final ids = lines.map((l) => l.productId).toSet();
    final rows = await (db.select(db.productPrices)
          ..where((p) => p.productId.isIn(ids) & p.tier.equals(tier.name)))
        .get();
    final price = {for (final r in rows) r.productId: r.priceCentimes};
    return PurchaseProfitPreview([
      for (final l in lines)
        PurchaseLinePreview(
          productId: l.productId,
          qty: l.qty,
          unitCostCentimes: l.unitCostCentimes,
          tierPriceCentimes: price[l.productId],
        ),
    ]);
  }

  /// Splits a shopping list by cheapest supplier. Products with no known
  /// supplier price are grouped under the key `''`.
  Future<Map<String, List<ProposedOrderLine>>> proposeOrder(
    List<({String productId, int qty})> items,
  ) async {
    final result = <String, List<ProposedOrderLine>>{};
    for (final item in items) {
      final product = await (db.select(db.products)
            ..where((p) => p.id.equals(item.productId)))
          .getSingleOrNull();
      if (product == null) throw ProductNotFoundException(item.productId);
      final best = bestPurchaseOffer(await catalog.supplierPrices(item.productId));
      (result[best?.supplierId ?? ''] ??= []).add(ProposedOrderLine(
        productId: item.productId,
        productName: product.nameAr,
        qty: item.qty,
        supplierName: best?.supplierName,
        unitCostCentimes: best?.unitCostCentimes,
      ));
    }
    return result;
  }
}

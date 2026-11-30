/// Pricing rules (spec §7.2): buy from the cheapest supplier, price sales from
/// the most expensive known supplier cost plus the shop's margin.
library;

import 'money.dart';

/// Sell price tiers: تجزئة / Détail, نصف جملة / Demi-gros, جملة / Gros.
enum PriceTier { retail, semiWholesale, wholesale }

class SupplierPrice {
  const SupplierPrice({
    required this.supplierId,
    required this.supplierName,
    required this.unitCostCentimes,
    required this.updatedAt,
  });

  final String supplierId;
  final String supplierName;
  final int unitCostCentimes;
  final DateTime updatedAt;
}

/// Cheapest offer. On equal cost the most recently updated price wins.
/// Returns null when there is no supplier price.
SupplierPrice? bestPurchaseOffer(List<SupplierPrice> prices) {
  SupplierPrice? best;
  for (final p in prices) {
    if (best == null ||
        p.unitCostCentimes < best.unitCostCentimes ||
        (p.unitCostCentimes == best.unitCostCentimes &&
            p.updatedAt.isAfter(best.updatedAt))) {
      best = p;
    }
  }
  return best;
}

/// Most expensive known supplier cost, or null when there is none.
SupplierPrice? highestCost(List<SupplierPrice> prices) {
  SupplierPrice? highest;
  for (final p in prices) {
    if (highest == null || p.unitCostCentimes > highest.unitCostCentimes) {
      highest = p;
    }
  }
  return highest;
}

/// Suggested sell price: highest cost × (1 + margin%), rounded up to the
/// whole dinar. Integer math only, so 150 DA + 20% is exactly 180 DA.
/// Returns null when there is no supplier price.
int? suggestedSellPrice(
  List<SupplierPrice> prices, {
  required double marginPercent,
}) {
  final highest = highestCost(prices);
  if (highest == null) return null;
  // margin in hundredths of a percent: 20% → 2000, 12.5% → 1250
  final marginBp = (marginPercent * 100).round();
  final numerator = highest.unitCostCentimes * (10000 + marginBp);
  final dinars = ceilDiv(numerator, 10000 * 100);
  return dinars < 0 ? 0 : dinars * 100;
}

/// True when selling at [sellCentimes] loses money against [costCentimes].
bool isBelowCost({required int sellCentimes, required int costCentimes}) =>
    sellCentimes < costCentimes;

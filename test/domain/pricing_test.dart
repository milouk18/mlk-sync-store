import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/domain/money.dart';
import 'package:mlk_sync_store/domain/pricing.dart';

SupplierPrice sp(String name, int cost, DateTime at) => SupplierPrice(
      supplierId: 'id-$name',
      supplierName: name,
      unitCostCentimes: cost,
      updatedAt: at,
    );

void main() {
  final d1 = DateTime(2026, 11, 1);
  final d2 = DateTime(2026, 11, 2);
  final d3 = DateTime(2026, 11, 3);

  group('spec example: حسام 130, خالد 150, أيوب 120', () {
    final p = [sp('حسام', 13000, d1), sp('خالد', 15000, d2), sp('أيوب', 12000, d3)];

    test('cheapest supplier is recommended for purchase', () {
      expect(bestPurchaseOffer(p)!.supplierName, 'أيوب');
    });

    test('highest cost is the basis for selling', () {
      expect(highestCost(p)!.unitCostCentimes, 15000);
    });

    test('150 + 20% = 180 DA', () {
      expect(suggestedSellPrice(p, marginPercent: 20), 18000);
    });
  });

  test('no supplier price → null, no crash', () {
    expect(bestPurchaseOffer([]), isNull);
    expect(highestCost([]), isNull);
    expect(suggestedSellPrice([], marginPercent: 20), isNull);
  });

  test('equal lowest cost → most recently updated wins, either order', () {
    final old = DateTime(2026, 1, 1);
    final newer = DateTime(2026, 6, 1);
    expect(
      bestPurchaseOffer([sp('A', 12000, old), sp('B', 12000, newer)])!.supplierName,
      'B',
    );
    expect(
      bestPurchaseOffer([sp('B', 12000, newer), sp('A', 12000, old)])!.supplierName,
      'B',
    );
  });

  test('suggested price rounds up to the whole dinar', () {
    // 123.45 × 1.10 = 135.795 → 136 DA
    expect(suggestedSellPrice([sp('X', 12345, d1)], marginPercent: 10), 13600);
    expect(suggestedSellPrice([sp('X', 10000, d1)], marginPercent: 12.5), 11300);
    expect(suggestedSellPrice([sp('X', 10000, d1)], marginPercent: 0), 10000);
  });

  test('below cost detection', () {
    expect(isBelowCost(sellCentimes: 11900, costCentimes: 12000), isTrue);
    expect(isBelowCost(sellCentimes: 12000, costCentimes: 12000), isFalse);
  });

  group('formatDzd', () {
    test('Arabic and French symbols', () {
      expect(formatDzd(18000, 'ar'), '180 دج');
      expect(formatDzd(18000, 'fr'), '180 DA');
    });

    test('thousands, centimes and negatives', () {
      expect(formatDzd(125000000, 'fr'), '1\u202F250\u202F000 DA');
      expect(formatDzd(120000, 'ar'), '1\u202F200 دج');
      expect(formatDzd(120000, 'ar'), isNot(contains('1 200')));
      expect(formatDzd(12345, 'fr'), '123,45 DA');
      expect(formatDzd(-5000, 'ar'), '\u200E-50 دج');
      expect(formatDzd(0, 'fr'), '0 DA');
    });
  });

  test('ceilDiv handles negatives', () {
    expect(ceilDiv(7, 2), 4);
    expect(ceilDiv(-7, 2), -3);
    expect(ceilDiv(6, 2), 3);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/ui/products/product_detail_page.dart';

import 'helpers.dart';

void main() {
  testWidgets('spec example: best price أيوب 120, suggested 180, — for no price',
      (tester) async {
    final s = newServices();
    late String oil;
    await tester.runAsync(() async {
      oil = await s.catalog.saveProduct(const ProductInput(
        nameAr: 'زيت',
        barcodes: ['6130000000011'],
        tierPrices: {PriceTier.retail: 17000},
      ));
      final hossam = await s.catalog.addSupplier(name: 'حسام');
      final khaled = await s.catalog.addSupplier(name: 'خالد');
      final ayoub = await s.catalog.addSupplier(name: 'أيوب');
      await s.catalog.addSupplier(name: 'رياض'); // no price for this product
      await s.catalog.setSupplierPrice(oil, hossam, 13000);
      await s.catalog.setSupplierPrice(oil, khaled, 15000);
      await s.catalog.setSupplierPrice(oil, ayoub, 12000);
    });

    await pumpPage(tester, s, ProductDetailPage(productId: oil));

    expect(find.text('أفضل سعر: أيوب 120 دج'), findsOneWidget);
    expect(find.text('180 دج'), findsOneWidget); // suggested price
    expect(find.text('رياض'), findsOneWidget);
    expect(find.text('—'), findsWidgets);
    expect(find.text('الأغلى — أساس سعر البيع'), findsOneWidget);

    await tester.runAsync(() => s.db.close());
  });

  testWidgets('French labels', (tester) async {
    final s = newServices();
    late String oil;
    await tester.runAsync(() async {
      oil = await s.catalog.saveProduct(
          const ProductInput(nameAr: 'زيت', nameFr: 'Huile'));
      final ayoub = await s.catalog.addSupplier(name: 'Ayoub');
      await s.catalog.setSupplierPrice(oil, ayoub, 12000);
    });
    await pumpPage(tester, s, ProductDetailPage(productId: oil), lang: 'fr');
    expect(find.text('Huile'), findsOneWidget);
    expect(find.text('Meilleur prix: Ayoub 120 DA'), findsOneWidget);
    await tester.runAsync(() => s.db.close());
  });
}

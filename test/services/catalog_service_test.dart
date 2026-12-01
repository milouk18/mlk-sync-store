import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/barcode.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;
  late CatalogService catalog;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    catalog = CatalogService(db);
  });

  tearDown(() => db.close());

  Future<String> oil() => catalog.saveProduct(const ProductInput(
        nameAr: 'زيت',
        nameFr: 'Huile',
        barcodes: ['6130000000011'],
        tierPrices: {PriceTier.retail: 18000, PriceTier.wholesale: 16000},
      ));

  test('spec example: best supplier أيوب, suggested 180 DA, stock 0', () async {
    final id = await oil();
    final hossam = await catalog.addSupplier(name: 'حسام');
    final khaled = await catalog.addSupplier(name: 'خالد');
    final ayoub = await catalog.addSupplier(name: 'أيوب');
    await catalog.setSupplierPrice(id, hossam, 13000);
    await catalog.setSupplierPrice(id, khaled, 15000);
    await catalog.setSupplierPrice(id, ayoub, 12000);

    final v = await catalog.productView(id);
    expect(v.best!.supplierName, 'أيوب');
    expect(v.highest!.supplierName, 'خالد');
    expect(v.suggestedSellCentimes, 18000);
    expect(v.stock, 0);
    expect(v.tierPrices[PriceTier.retail], 18000);
    expect(v.tierPrices[PriceTier.wholesale], 16000);
    expect(v.product.lastPurchaseAt, isNull);
  });

  test('product without supplier price has no recommendation', () async {
    final v = await catalog.productView(await oil());
    expect(v.best, isNull);
    expect(v.suggestedSellCentimes, isNull);
  });

  test('a barcode cannot belong to two products', () async {
    await oil();
    await expectLater(
      () => catalog.saveProduct(const ProductInput(
        nameAr: 'سكر',
        barcodes: ['6130000000011'],
      )),
      throwsA(isA<DuplicateBarcodeException>()),
    );
  });

  test('editing a product keeps its own barcode', () async {
    final id = await oil();
    await catalog.saveProduct(ProductInput(
      id: id,
      nameAr: 'زيت مائدة',
      barcodes: const ['6130000000011'],
    ));
    final v = await catalog.findByBarcode('6130000000011');
    expect(v!.product.nameAr, 'زيت مائدة');
  });

  test('setting a supplier price twice keeps one row with the new cost', () async {
    final id = await oil();
    final s = await catalog.addSupplier(name: 'حسام');
    await catalog.setSupplierPrice(id, s, 13000);
    await catalog.setSupplierPrice(id, s, 12500);
    final prices = await catalog.supplierPrices(id);
    expect(prices, hasLength(1));
    expect(prices.single.unitCostCentimes, 12500);
  });

  test('generated barcode is an internal Code 128 code and can be found', () async {
    final id = await catalog.saveProduct(const ProductInput(nameAr: 'خبز'));
    final code = await catalog.generateBarcode(id);
    expect(code, 'MLK0000000001');
    expect(isInternalCode(code), isTrue);
    expect((await catalog.findByBarcode(code))!.product.id, id);

    final second = await catalog.generateBarcode(id);
    expect(second, isNot(code));

    // a later edit without listing generated codes keeps them
    await catalog.saveProduct(ProductInput(id: id, nameAr: 'خبز'));
    expect((await catalog.productView(id)).barcodes, containsAll([code, second]));
  });

  test('scanned code is found however the scanner or keyboard typed it', () async {
    final id = await oil();
    for (final typed in [
      '6130000000011\n',
      ' 6130000000011\r\n',
      '6130000000011\t',
      '٦١٣٠٠٠٠٠٠٠٠١١',
      ']E06130000000011',
    ]) {
      expect((await catalog.findByBarcode(typed))?.product.id, id, reason: typed);
    }
    // UPC-A saved, EAN-13 scanned (and the reverse)
    final upc = await catalog.saveProduct(
        const ProductInput(nameAr: 'صابون', barcodes: ['036000291452']));
    expect((await catalog.findByBarcode('0036000291452'))?.product.id, upc);
    // code typed with Arabic digits is saved in 0-9
    final tea = await catalog.saveProduct(
        const ProductInput(nameAr: 'شاي', barcodes: ['٦١٣٠٠٠٠٠٠٠٠٢٨ ']));
    expect((await catalog.productView(tea)).barcodes, ['6130000000028']);
    expect((await catalog.searchProducts('٦١٣٠٠٠٠٠٠٠٠٢')).single.product.id, tea);
  });

  test('archived product: hidden from search, found by barcode, can come back', () async {
    final id = await oil();
    await catalog.setArchived(id, true);
    expect(await catalog.searchProducts(''), isEmpty);
    expect(await catalog.searchProducts('6130'), isEmpty);
    expect((await catalog.searchProducts('', onlyArchived: true)).single.product.id, id);
    final v = await catalog.findByBarcode('6130000000011');
    expect(v!.product.archived, isTrue);
    await catalog.setArchived(id, false);
    expect((await catalog.searchProducts('زيت')).single.product.archived, isFalse);
  });

  test('a linked phone generates codes in its own block', () async {
    final id = await catalog.saveProduct(const ProductInput(nameAr: 'خبز'));
    await db.writeSetting(barcodeBlockKey, '123');
    final code = await catalog.generateBarcode(id);
    expect(code, 'MLK1230000001');
  });

  test('leading zeros of a barcode are kept when saved and found', () async {
    final id = await catalog.saveProduct(
        const ProductInput(nameAr: 'حليب', barcodes: ['0012345678905', '00000000017']));
    expect((await catalog.productView(id)).barcodes.toSet(), {'0012345678905', '00000000017'});
    expect((await catalog.findByBarcode('0012345678905'))!.product.id, id);
    expect((await catalog.findByBarcode('00000000017'))!.product.id, id);
  });

  test('several barcodes for one product, all found', () async {
    final id = await catalog.saveProduct(
        const ProductInput(nameAr: 'ماء', barcodes: ['6130000000046', '96385074', 'ABC-123']));
    for (final c in ['6130000000046', '96385074', 'ABC-123']) {
      expect((await catalog.findByBarcode(c))?.product.id, id, reason: c);
    }
  });

  test('delete: refused with history (archive instead), allowed when never used', () async {
    final used = await oil();
    final sup = await catalog.addSupplier(name: 'م');
    await PurchaseService(db).recordPurchase(supplierId: sup, lines: [PurchaseLineInput(used, 3, 100)]);
    expect(await catalog.hasHistory(used), isTrue);
    await expectLater(catalog.deleteProduct(used), throwsA(isA<ProductHasHistoryException>()));
    expect(await catalog.productView(used), isNotNull);

    final fresh = await catalog.saveProduct(
        const ProductInput(nameAr: 'خطأ', barcodes: ['96385074'], tierPrices: {PriceTier.retail: 100}));
    await catalog.generateBarcode(fresh);
    await catalog.deleteProduct(fresh);
    expect(await catalog.findByBarcode('96385074'), isNull);
    await expectLater(catalog.productView(fresh), throwsA(isA<ProductNotFoundException>()));
  });

  test('same name warned, reference searchable, categories listed, low stock', () async {
    final id = await catalog.saveProduct(const ProductInput(
        nameAr: 'زيت', reference: 'REF-77', category: 'مواد غذائية', minStock: 5));
    expect((await catalog.sameName('  زيت ')).single.id, id);
    expect(await catalog.sameName('زيت', exceptId: id), isEmpty);
    expect((await catalog.searchProducts('REF-77')).single.product.id, id);
    expect(await catalog.categories(), ['مواد غذائية']);
    expect((await catalog.lowStock()).single.product.id, id, reason: 'stock 0 ≤ 5');
    final v = await catalog.productView(id);
    expect(v.product.reference, 'REF-77');
    expect(v.product.category, 'مواد غذائية');
  });

  test('unknown barcode returns null', () async {
    expect(await catalog.findByBarcode('0000000000000'), isNull);
  });

  test('images: first is main, max 6, removing main promotes the next', () async {
    final id = await oil();
    final ids = <String>[];
    for (var i = 0; i < 6; i++) {
      ids.add(await catalog.addImage(id, '/img/$i.jpg'));
    }
    await expectLater(
      () => catalog.addImage(id, '/img/7.jpg'),
      throwsA(isA<TooManyImagesException>()),
    );

    var v = await catalog.productView(id);
    expect(v.mainImage!.id, ids.first);

    await catalog.removeImage(ids.first);
    v = await catalog.productView(id);
    expect(v.images, hasLength(5));
    expect(v.mainImage!.id, ids[1]);

    await catalog.setMainImage(id, ids[3]);
    expect((await catalog.productView(id)).mainImage!.id, ids[3]);

    await catalog.reorderImages(id, ids.sublist(1).reversed.toList());
    expect((await catalog.productView(id)).images.first.id, ids.last);
  });
}

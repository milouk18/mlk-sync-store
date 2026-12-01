import 'package:drift/drift.dart';

import '../data/database.dart';
import '../domain/barcode.dart';
import '../domain/pricing.dart';

const maxImagesPerProduct = 6;

class DuplicateBarcodeException implements Exception {
  DuplicateBarcodeException(this.code);
  final String code;
  @override
  String toString() => 'DuplicateBarcodeException: $code';
}

class TooManyImagesException implements Exception {
  @override
  String toString() =>
      'TooManyImagesException: max $maxImagesPerProduct images per product';
}

class ProductNotFoundException implements Exception {
  ProductNotFoundException(this.productId);
  final String productId;
  @override
  String toString() => 'ProductNotFoundException: $productId';
}

class ProductInput {
  const ProductInput({
    this.id,
    required this.nameAr,
    this.nameFr,
    this.unit = 'piece',
    this.minStock = 0,
    this.marginPercent = 20,
    this.tracksExpiry = false,
    this.barcodes = const [],
    this.tierPrices = const {},
  });

  /// Null to create a new product.
  final String? id;
  final String nameAr;
  final String? nameFr;
  final String unit;
  final int minStock;
  final double marginPercent;
  final bool tracksExpiry;

  /// Barcodes typed or scanned by the user (generated ones are kept).
  final List<String> barcodes;
  final Map<PriceTier, int> tierPrices;
}

/// Everything a product screen needs, computed in one place.
class ProductView {
  const ProductView({
    required this.product,
    required this.barcodes,
    required this.tierPrices,
    required this.supplierPrices,
    required this.images,
    required this.stock,
  });

  final Product product;
  final List<String> barcodes;
  final Map<PriceTier, int> tierPrices;
  final List<SupplierPrice> supplierPrices;
  final List<ProductImage> images;
  final int stock;

  /// Cheapest supplier to buy from, or null when no supplier price exists.
  SupplierPrice? get best => bestPurchaseOffer(supplierPrices);

  /// Most expensive known cost, used as the safe basis for selling.
  SupplierPrice? get highest => highestCost(supplierPrices);

  /// Real cost used for loss checks: last purchase cost, else highest cost.
  int? get actualCostCentimes =>
      product.lastPurchaseCostCentimes ?? highest?.unitCostCentimes;

  /// Display name in the user's language (Arabic when no French name).
  String nameFor(String languageCode) =>
      languageCode == 'fr' && (product.nameFr ?? '').isNotEmpty
          ? product.nameFr!
          : product.nameAr;

  int? get suggestedSellCentimes =>
      suggestedSellPrice(supplierPrices, marginPercent: product.marginPercent);

  ProductImage? get mainImage {
    for (final i in images) {
      if (i.isMain) return i;
    }
    return images.isEmpty ? null : images.first;
  }
}

/// Setting: block of internal barcodes of this device (0 on the computer).
/// A linked phone gets its own block so a code it generates never equals
/// one generated on the computer.
const barcodeBlockKey = 'barcode.block';

class CatalogService {
  CatalogService(this.db, {this.onProductChanged, this.onCommitted});
  final AppDatabase db;

  /// Runs inside the change's transaction (a linked phone queues the
  /// product for the shop computer here).
  final Future<void> Function(String productId)? onProductChanged;

  /// Runs after a change was saved (a linked phone syncs right away).
  final void Function()? onCommitted;

  Future<T> _change<T>(String Function(T) productOf, Future<T> Function() body) async {
    final r = await db.transaction(() async {
      final v = await body();
      await onProductChanged?.call(productOf(v));
      return v;
    });
    onCommitted?.call();
    return r;
  }

  // ---------------------------------------------------------------- products

  Future<String> saveProduct(ProductInput input) {
    return _change<String>((id) => id, () async {
      final id = input.id ?? newId();
      final codes = input.barcodes.map(normalizeBarcode).where((c) => c.isNotEmpty).toSet();

      if (codes.isNotEmpty) {
        final taken = await (db.select(db.productBarcodes)
              ..where((b) => b.code.isIn(codes) & b.productId.equals(id).not()))
            .get();
        if (taken.isNotEmpty) throw DuplicateBarcodeException(taken.first.code);
      }

      final fields = ProductsCompanion(
        nameAr: Value(input.nameAr),
        nameFr: Value(input.nameFr),
        unit: Value(input.unit),
        minStock: Value(input.minStock),
        marginPercent: Value(input.marginPercent),
        tracksExpiry: Value(input.tracksExpiry),
        updatedAt: Value(DateTime.now()),
      );
      if (input.id == null) {
        await db.into(db.products).insert(fields.copyWith(id: Value(id)));
      } else {
        final n = await (db.update(db.products)..where((p) => p.id.equals(id)))
            .write(fields);
        if (n == 0) throw ProductNotFoundException(id);
      }

      // User barcodes: replace; generated ones stay.
      await (db.delete(db.productBarcodes)
            ..where((b) =>
                b.productId.equals(id) &
                b.isGenerated.equals(false) &
                b.code.isIn(codes).not()))
          .go();
      for (final code in codes) {
        await db.into(db.productBarcodes).insert(
              ProductBarcodesCompanion.insert(code: code, productId: id),
              mode: InsertMode.insertOrIgnore,
            );
      }

      await (db.delete(db.productPrices)..where((p) => p.productId.equals(id))).go();
      for (final e in input.tierPrices.entries) {
        await db.into(db.productPrices).insert(ProductPricesCompanion.insert(
              productId: id,
              tier: e.key.name,
              priceCentimes: e.value,
            ));
      }
      return id;
    });
  }

  Future<ProductView> productView(String productId) async {
    final product = await (db.select(db.products)
          ..where((p) => p.id.equals(productId)))
        .getSingleOrNull();
    if (product == null) throw ProductNotFoundException(productId);

    final barcodes = await (db.select(db.productBarcodes)
          ..where((b) => b.productId.equals(productId)))
        .map((b) => b.code)
        .get();

    final prices = await (db.select(db.productPrices)
          ..where((p) => p.productId.equals(productId)))
        .get();
    final tierPrices = <PriceTier, int>{
      for (final p in prices)
        for (final t in PriceTier.values)
          if (t.name == p.tier) t: p.priceCentimes,
    };

    final images = await (db.select(db.productImages)
          ..where((i) => i.productId.equals(productId))
          ..orderBy([(i) => OrderingTerm.asc(i.position)]))
        .get();

    return ProductView(
      product: product,
      barcodes: barcodes,
      tierPrices: tierPrices,
      supplierPrices: await supplierPrices(productId),
      images: images,
      stock: await stockOf(productId),
    );
  }

  /// Products whose name contains [query] or whose barcode starts with it.
  /// Archived products only when [includeArchived] (or [onlyArchived]).
  Future<List<ProductView>> searchProducts(String query,
      {int limit = 100, bool includeArchived = false, bool onlyArchived = false}) async {
    final q = query.trim();
    final ids = <String>{};
    Expression<bool> visible($ProductsTable p) => onlyArchived
        ? p.archived.equals(true)
        : includeArchived
            ? const Constant(true)
            : p.archived.equals(false);
    final byName = db.select(db.products)
      ..where((p) => (p.nameAr.like('%$q%') | p.nameFr.like('%$q%')) & visible(p))
      ..orderBy([(p) => OrderingTerm.asc(p.nameAr)])
      ..limit(limit);
    ids.addAll((await byName.get()).map((p) => p.id));
    final code = normalizeBarcode(q);
    if (code.isNotEmpty) {
      final codes = await (db.select(db.productBarcodes).join([
        innerJoin(db.products, db.products.id.equalsExp(db.productBarcodes.productId)),
      ])
            ..where(db.productBarcodes.code.like('$code%') & visible(db.products))
            ..limit(limit))
          .get();
      ids.addAll(codes.map((r) => r.readTable(db.productBarcodes).productId));
    }
    return [for (final id in ids.take(limit)) await productView(id)];
  }

  /// The product with this barcode, whatever way it was typed or scanned
  /// (Arabic digits, Enter at the end, UPC-A / EAN-13). Archived products
  /// are found too: the caller decides (the sale screen refuses them).
  Future<ProductView?> findByBarcode(String code) async {
    final variants = barcodeVariants(code);
    if (variants.isEmpty) return null;
    final rows = await (db.select(db.productBarcodes)
          ..where((b) => b.code.isIn(variants))
          ..limit(1))
        .get();
    return rows.isEmpty ? null : productView(rows.first.productId);
  }

  /// Hides the product from sale and lists (history is kept), or shows it again.
  Future<void> setArchived(String productId, bool archived) =>
      _change<String>((id) => id, () async {
        final n = await (db.update(db.products)..where((p) => p.id.equals(productId)))
            .write(ProductsCompanion(archived: Value(archived), updatedAt: Value(DateTime.now())));
        if (n == 0) throw ProductNotFoundException(productId);
        return productId;
      });

  /// Stock on hand = sum of all stock movements (can be negative).
  Future<int> stockOf(String productId) async {
    final total = db.stockMovements.qty.sum();
    final q = db.selectOnly(db.stockMovements)
      ..addColumns([total])
      ..where(db.stockMovements.productId.equals(productId));
    return await q.map((r) => r.read(total)).getSingle() ?? 0;
  }

  /// Gives the product an internal EAN-13 (prefix 20) and returns it.
  Future<String> generateBarcode(String productId) {
    return _change<String>((_) => productId, () async {
      var seq = int.tryParse(await db.readSetting('barcodeSeq') ?? '') ?? 0;
      final block = int.tryParse(await db.readSetting(barcodeBlockKey) ?? '') ?? 0;
      while (true) {
        seq++;
        final code = nextInternalEan13(seq: block * 10000000 + seq);
        final exists = await (db.select(db.productBarcodes)
              ..where((b) => b.code.equals(code)))
            .getSingleOrNull();
        if (exists != null) continue;
        await db.into(db.productBarcodes).insert(ProductBarcodesCompanion.insert(
              code: code,
              productId: productId,
              isGenerated: const Value(true),
            ));
        await db.writeSetting('barcodeSeq', '$seq');
        await (db.update(db.products)..where((p) => p.id.equals(productId)))
            .write(ProductsCompanion(updatedAt: Value(DateTime.now())));
        return code;
      }
    });
  }

  // --------------------------------------------------------------- suppliers

  Future<String> addSupplier({
    required String name,
    String? phone,
    String? whatsapp,
    String? viber,
    String? email,
  }) async {
    final id = newId();
    await db.into(db.suppliers).insert(SuppliersCompanion.insert(
          id: Value(id),
          name: name,
          phone: Value(phone),
          whatsapp: Value(whatsapp),
          viber: Value(viber),
          email: Value(email),
        ));
    return id;
  }

  Future<List<Supplier>> suppliers() =>
      (db.select(db.suppliers)..orderBy([(s) => OrderingTerm.asc(s.name)])).get();

  /// Creates or replaces this supplier's price for the product.
  Future<void> setSupplierPrice(
    String productId,
    String supplierId,
    int unitCostCentimes,
  ) async {
    if (unitCostCentimes < 0) {
      throw ArgumentError.value(unitCostCentimes, 'unitCostCentimes', 'must be ≥ 0');
    }
    await db.into(db.supplierPrices).insertOnConflictUpdate(
          SupplierPricesCompanion.insert(
            productId: productId,
            supplierId: supplierId,
            unitCostCentimes: unitCostCentimes,
            updatedAt: Value(DateTime.now()),
          ),
        );
  }

  Future<List<SupplierPrice>> supplierPrices(String productId) async {
    final q = db.select(db.supplierPrices).join([
      innerJoin(db.suppliers, db.suppliers.id.equalsExp(db.supplierPrices.supplierId)),
    ])
      ..where(db.supplierPrices.productId.equals(productId));
    final rows = await q.get();
    return [
      for (final r in rows)
        SupplierPrice(
          supplierId: r.readTable(db.suppliers).id,
          supplierName: r.readTable(db.suppliers).name,
          unitCostCentimes: r.readTable(db.supplierPrices).unitCostCentimes,
          updatedAt: r.readTable(db.supplierPrices).updatedAt,
        ),
    ];
  }

  // ------------------------------------------------------------------ images

  Future<String> addImage(String productId, String localPath) {
    return db.transaction(() async {
      final existing = await _images(productId);
      if (existing.length >= maxImagesPerProduct) throw TooManyImagesException();
      final id = newId();
      await db.into(db.productImages).insert(ProductImagesCompanion.insert(
            id: Value(id),
            productId: productId,
            localPath: localPath,
            position: existing.length,
            isMain: Value(existing.isEmpty),
          ));
      return id;
    });
  }

  Future<void> setMainImage(String productId, String imageId) {
    return db.transaction(() async {
      await (db.update(db.productImages)..where((i) => i.productId.equals(productId)))
          .write(const ProductImagesCompanion(isMain: Value(false)));
      await (db.update(db.productImages)..where((i) => i.id.equals(imageId)))
          .write(const ProductImagesCompanion(isMain: Value(true)));
    });
  }

  Future<void> reorderImages(String productId, List<String> orderedIds) {
    return db.transaction(() async {
      for (var i = 0; i < orderedIds.length; i++) {
        await (db.update(db.productImages)
              ..where((img) =>
                  img.id.equals(orderedIds[i]) & img.productId.equals(productId)))
            .write(ProductImagesCompanion(position: Value(i)));
      }
    });
  }

  Future<void> removeImage(String imageId) {
    return db.transaction(() async {
      final img = await (db.select(db.productImages)..where((i) => i.id.equals(imageId)))
          .getSingleOrNull();
      if (img == null) return;
      await (db.delete(db.productImages)..where((i) => i.id.equals(imageId))).go();
      final rest = await _images(img.productId);
      for (var i = 0; i < rest.length; i++) {
        await (db.update(db.productImages)..where((x) => x.id.equals(rest[i].id)))
            .write(ProductImagesCompanion(
          position: Value(i),
          isMain: img.isMain && i == 0 ? const Value(true) : const Value.absent(),
        ));
      }
    });
  }

  Future<List<ProductImage>> _images(String productId) =>
      (db.select(db.productImages)
            ..where((i) => i.productId.equals(productId))
            ..orderBy([(i) => OrderingTerm.asc(i.position)]))
          .get();
}

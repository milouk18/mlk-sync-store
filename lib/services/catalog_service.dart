import 'package:drift/drift.dart';

import '../data/database.dart';
import '../domain/barcode.dart';
import '../domain/digits.dart';
import '../domain/permissions.dart';
import '../domain/pricing.dart';
import '../domain/text_search.dart';
import 'auth_service.dart';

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

/// The product has history (sales, purchases, stock, counts): deleting it
/// would break invoices and the inventory. Archive it instead.
class ProductHasHistoryException implements Exception {
  ProductHasHistoryException(this.productId);
  final String productId;
  @override
  String toString() => 'ProductHasHistoryException: $productId';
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
    this.reference,
    this.category,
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

  /// Shop's own reference and category (optional).
  final String? reference;
  final String? category;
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
      languageCode != 'ar' && (product.nameFr ?? '').isNotEmpty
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

String? _blankToNull(String? s) => (s == null || s.trim().isEmpty) ? null : s.trim();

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

  Future<String> saveProduct(ProductInput input) async {
    db.access.require(Perm.manageProducts);
    return _change<String>((id) => id, () async {
      final id = input.id ?? newId();
      // Prices before the change (permission and audit log).
      final oldPrices = {
        for (final p in await (db.select(db.productPrices)..where((x) => x.productId.equals(id))).get())
          p.tier: p.priceCentimes
      };
      final newPrices = {for (final e in input.tierPrices.entries) e.key.name: e.value};
      final pricesChanged = oldPrices.length != newPrices.length ||
          newPrices.entries.any((e) => oldPrices[e.key] != e.value);
      if (input.id != null && pricesChanged) db.access.require(Perm.editPrices);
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
        reference: Value(_blankToNull(input.reference)),
        category: Value(_blankToNull(input.category)),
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
      if (input.id == null) {
        await db.audit('product.create', entity: 'product', entityId: id, after: {'name': input.nameAr, 'prices': newPrices});
      } else if (pricesChanged) {
        await db.audit('product.prices', entity: 'product', entityId: id, before: oldPrices, after: newPrices);
      } else {
        await db.audit('product.update', entity: 'product', entityId: id, after: {'name': input.nameAr});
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

  /// Products whose name or reference contains [query] or whose barcode
  /// starts with it. Arabic spellings are matched loosely (أ/ا/إ, ة/ه, ى/ي,
  /// harakat ignored). Archived products only when [includeArchived] (or
  /// [onlyArchived]).
  Future<List<ProductView>> searchProducts(String query,
      {int limit = 100, bool includeArchived = false, bool onlyArchived = false}) async {
    final q = query.trim();
    final ids = <String>{};
    Expression<bool> visible($ProductsTable p) => onlyArchived
        ? p.archived.equals(true)
        : includeArchived
            ? const Constant(true)
            : p.archived.equals(false);
    final visibleSql = onlyArchived
        ? 'archived = 1'
        : includeArchived
            ? '1'
            : 'archived = 0';
    final pattern = likeContains(foldText(q, lowerCase: false));
    final byName = await db.customSelect(
      'SELECT id FROM products WHERE ($visibleSql) AND ('
      "${foldSql('name_ar')} LIKE ?1 ESCAPE '\\' OR "
      "${foldSql('name_fr')} LIKE ?1 ESCAPE '\\' OR "
      "${foldSql('reference')} LIKE ?1 ESCAPE '\\') "
      'ORDER BY name_ar LIMIT ?2',
      variables: [Variable.withString(pattern), Variable.withInt(limit)],
      readsFrom: {db.products},
    ).get();
    ids.addAll(byName.map((r) => r.read<String>('id')));
    final code = normalizeBarcode(q);
    if (code.isNotEmpty) {
      final codes = await (db.select(db.productBarcodes).join([
        innerJoin(db.products, db.products.id.equalsExp(db.productBarcodes.productId)),
      ])
            ..where(db.productBarcodes.code.like(likePrefix(code), escapeChar: '\\') &
                visible(db.products))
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
        db.access.require(Perm.manageProducts);
        await db.audit(archived ? 'product.archive' : 'product.unarchive', entity: 'product', entityId: productId);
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

  /// Gives the product an internal Code 128 code (`MLK` + device block +
  /// sequence, see [internalCode128]) and returns it. The block is this
  /// device's (000 on the computer, given by the computer to each phone),
  /// so two linked devices never make the same code.
  Future<String> generateBarcode(String productId) async {
    db.access.require(Perm.manageProducts);
    return _change<String>((_) => productId, () async {
      var seq = int.tryParse(await db.readSetting('barcode128Seq') ?? '') ?? 0;
      final block = int.tryParse(await db.readSetting(barcodeBlockKey) ?? '') ?? 0;
      while (true) {
        seq++;
        final code = internalCode128(block: block % 1000, seq: seq);
        final exists = await (db.select(db.productBarcodes)
              ..where((b) => b.code.equals(code)))
            .getSingleOrNull();
        if (exists != null) continue;
        await db.into(db.productBarcodes).insert(ProductBarcodesCompanion.insert(
              code: code,
              productId: productId,
              isGenerated: const Value(true),
            ));
        await db.writeSetting('barcode128Seq', '$seq');
        await (db.update(db.products)..where((p) => p.id.equals(productId)))
            .write(ProductsCompanion(updatedAt: Value(DateTime.now())));
        return code;
      }
    });
  }

  /// Products (not archived) with the same Arabic or French name, case and
  /// spaces ignored: shown before saving so a product is not added twice.
  Future<List<Product>> sameName(String name, {String? exceptId}) async {
    final n = foldText(name);
    if (n.isEmpty) return const [];
    final all = await (db.select(db.products)..where((p) => p.archived.equals(false))).get();
    String norm(String? x) => foldText(x ?? '');
    return [
      for (final p in all)
        if (p.id != exceptId && (norm(p.nameAr) == n || norm(p.nameFr) == n)) p
    ];
  }

  /// True when the product appears in any sale, purchase, stock movement,
  /// count or return: it can then only be archived, never deleted.
  Future<bool> hasHistory(String productId) async {
    final r = await db.customSelect(
      'SELECT '
      '(SELECT count(*) FROM sale_lines WHERE product_id = ?1) + '
      '(SELECT count(*) FROM purchase_lines WHERE product_id = ?1) + '
      '(SELECT count(*) FROM stock_movements WHERE product_id = ?1) + '
      '(SELECT count(*) FROM stock_counts WHERE product_id = ?1) + '
      '(SELECT count(*) FROM sale_return_lines WHERE product_id = ?1) AS n',
      variables: [Variable.withString(productId)],
      readsFrom: {
        db.saleLines,
        db.purchaseLines,
        db.stockMovements,
        db.stockCounts,
        db.saleReturnLines
      },
    ).getSingle();
    return r.read<int>('n') > 0;
  }

  /// Deletes a product that was never used. A product with history is
  /// refused ([ProductHasHistoryException]): archive it instead, so invoices
  /// and the inventory stay right.
  Future<void> deleteProduct(String productId) async {
    db.access.require(Perm.manageProducts);
    await db.transaction(() async {
      final p = await (db.select(db.products)..where((x) => x.id.equals(productId)))
          .getSingleOrNull();
      if (p == null) throw ProductNotFoundException(productId);
      await db.audit('product.delete', entity: 'product', entityId: productId, before: {'name': p.nameAr});
      if (await hasHistory(productId)) throw ProductHasHistoryException(productId);
      await (db.delete(db.productBarcodes)..where((x) => x.productId.equals(productId))).go();
      await (db.delete(db.productPrices)..where((x) => x.productId.equals(productId))).go();
      await (db.delete(db.supplierPrices)..where((x) => x.productId.equals(productId))).go();
      await (db.delete(db.productImages)..where((x) => x.productId.equals(productId))).go();
      await (db.delete(db.batches)..where((x) => x.productId.equals(productId))).go();
      await (db.delete(db.syncOps)
            ..where((x) => x.productId.equals(productId) & x.state.equals('pending')))
          .go();
      await (db.delete(db.products)..where((x) => x.id.equals(productId))).go();
    });
    onCommitted?.call();
  }

  /// Products (not archived) of a category, by name; [category] null or
  /// empty: products without a category.
  Future<List<ProductView>> byCategory(String? category, {int limit = 60}) async {
    final q = db.select(db.products)
      ..where((p) =>
          p.archived.equals(false) &
          ((category == null || category.isEmpty)
              ? (p.category.isNull() | p.category.equals(''))
              : p.category.equals(category)))
      ..orderBy([(p) => OrderingTerm.asc(p.nameAr)])
      ..limit(limit);
    return [for (final p in await q.get()) await productView(p.id)];
  }

  /// Products by id, in the same order, skipping unknown or archived ones.
  Future<List<ProductView>> viewsOf(List<String> ids) async {
    final out = <ProductView>[];
    for (final id in ids) {
      try {
        final v = await productView(id);
        if (!v.product.archived) out.add(v);
      } on ProductNotFoundException {
        continue;
      }
    }
    return out;
  }

  /// Categories already used, for the product form.
  Future<List<String>> categories() async {
    final rows = await db
        .customSelect(
            "SELECT DISTINCT category AS c FROM products WHERE category IS NOT NULL AND category <> '' ORDER BY category",
            readsFrom: {db.products})
        .get();
    return [for (final r in rows) r.read<String>('c')];
  }

  /// Products at or under their alert level (not archived), lowest first.
  Future<List<ProductView>> lowStock({int limit = 200}) async {
    final rows = await db.customSelect(
      'SELECT p.id AS id FROM products p '
      'LEFT JOIN (SELECT product_id, SUM(qty) AS q FROM stock_movements GROUP BY product_id) m '
      'ON m.product_id = p.id '
      'WHERE p.archived = 0 AND coalesce(m.q, 0) <= p.min_stock '
      'ORDER BY coalesce(m.q, 0) ASC LIMIT ?',
      variables: [Variable.withInt(limit)],
      readsFrom: {db.products, db.stockMovements},
    ).get();
    return [for (final r in rows) await productView(r.read<String>('id'))];
  }

  // --------------------------------------------------------------- suppliers

  Future<String> addSupplier({
    required String name,
    String? phone,
    String? whatsapp,
    String? viber,
    String? email,
  }) async {
    db.access.require(Perm.manageProducts);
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

  /// An existing supplier with the same name (Arabic spellings and case
  /// ignored) or the same phone / WhatsApp number.
  Future<Supplier?> findDuplicateSupplier(String name, {String? phone}) async {
    String digits(String? s) => normalizeDigits(s ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    final n = foldText(name), p = digits(phone);
    for (final s in await db.select(db.suppliers).get()) {
      if (n.isNotEmpty && foldText(s.name) == n) return s;
      if (p.length >= 6 && (digits(s.phone) == p || digits(s.whatsapp) == p)) return s;
    }
    return null;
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
    db.access.require(Perm.manageProducts);
    final before = await (db.select(db.supplierPrices)
          ..where((x) => x.productId.equals(productId) & x.supplierId.equals(supplierId)))
        .getSingleOrNull();
    await db.audit('supplier.price', entity: 'product', entityId: productId,
        before: before == null ? null : {'supplier': supplierId, 'cost': before.unitCostCentimes},
        after: {'supplier': supplierId, 'cost': unitCostCentimes});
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

  Future<String> addImage(String productId, String localPath) async {
    db.access.require(Perm.manageProducts);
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

  Future<void> setMainImage(String productId, String imageId) async {
    db.access.require(Perm.manageProducts);
    return db.transaction(() async {
      await (db.update(db.productImages)..where((i) => i.productId.equals(productId)))
          .write(const ProductImagesCompanion(isMain: Value(false)));
      await (db.update(db.productImages)..where((i) => i.id.equals(imageId)))
          .write(const ProductImagesCompanion(isMain: Value(true)));
    });
  }

  Future<void> reorderImages(String productId, List<String> orderedIds) async {
    db.access.require(Perm.manageProducts);
    return db.transaction(() async {
      for (var i = 0; i < orderedIds.length; i++) {
        await (db.update(db.productImages)
              ..where((img) =>
                  img.id.equals(orderedIds[i]) & img.productId.equals(productId)))
            .write(ProductImagesCompanion(position: Value(i)));
      }
    });
  }

  Future<void> removeImage(String imageId) async {
    db.access.require(Perm.manageProducts);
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

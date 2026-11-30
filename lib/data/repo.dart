import 'db.dart';

double _d(Object? v) => v == null ? 0 : (v as num).toDouble();

class Product {
  int? id;
  String uuid;
  String barcode;
  String name;
  String category;
  String unit;
  double stock;
  double minStock;
  double priceRetail;
  double priceSemi;
  double priceWholesale;
  String? lastPurchaseAt;
  String? lastSaleAt;
  // حقول محسوبة من أسعار الموردين
  double? minCost;
  double? maxCost;
  String? cheapestSupplier;

  Product({
    this.id,
    String? uuid,
    this.barcode = '',
    this.name = '',
    this.category = '',
    this.unit = '',
    this.stock = 0,
    this.minStock = 0,
    this.priceRetail = 0,
    this.priceSemi = 0,
    this.priceWholesale = 0,
    this.lastPurchaseAt,
    this.lastSaleAt,
    this.minCost,
    this.maxCost,
    this.cheapestSupplier,
  }) : uuid = uuid ?? newUuid();

  bool get isLow => minStock > 0 && stock <= minStock;

  double priceFor(String level) => switch (level) {
        'semi' => priceSemi,
        'wholesale' => priceWholesale,
        _ => priceRetail,
      };

  factory Product.fromMap(Map<String, Object?> m) => Product(
        id: m['id'] as int?,
        uuid: m['uuid'] as String?,
        barcode: (m['barcode'] ?? '') as String,
        name: (m['name'] ?? '') as String,
        category: (m['category'] ?? '') as String,
        unit: (m['unit'] ?? '') as String,
        stock: _d(m['stock']),
        minStock: _d(m['min_stock']),
        priceRetail: _d(m['price_retail']),
        priceSemi: _d(m['price_semi']),
        priceWholesale: _d(m['price_wholesale']),
        lastPurchaseAt: m['last_purchase_at'] as String?,
        lastSaleAt: m['last_sale_at'] as String?,
        minCost: m['min_cost'] == null ? null : _d(m['min_cost']),
        maxCost: m['max_cost'] == null ? null : _d(m['max_cost']),
        cheapestSupplier: m['cheapest_name'] as String?,
      );

  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'barcode': barcode,
        'name': name,
        'category': category,
        'unit': unit,
        'stock': stock,
        'min_stock': minStock,
        'price_retail': priceRetail,
        'price_semi': priceSemi,
        'price_wholesale': priceWholesale,
      };
}

class Supplier {
  int? id;
  String uuid;
  String name;
  String phone;
  String whatsapp;
  String viber;
  String email;
  String address;

  Supplier({
    this.id,
    String? uuid,
    this.name = '',
    this.phone = '',
    this.whatsapp = '',
    this.viber = '',
    this.email = '',
    this.address = '',
  }) : uuid = uuid ?? newUuid();

  factory Supplier.fromMap(Map<String, Object?> m) => Supplier(
        id: m['id'] as int?,
        uuid: m['uuid'] as String?,
        name: (m['name'] ?? '') as String,
        phone: (m['phone'] ?? '') as String,
        whatsapp: (m['whatsapp'] ?? '') as String,
        viber: (m['viber'] ?? '') as String,
        email: (m['email'] ?? '') as String,
        address: (m['address'] ?? '') as String,
      );

  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'name': name,
        'phone': phone,
        'whatsapp': whatsapp,
        'viber': viber,
        'email': email,
        'address': address,
      };
}

class SupplierPrice {
  final int id;
  final int supplierId;
  final String supplierName;
  final double cost;
  SupplierPrice(this.id, this.supplierId, this.supplierName, this.cost);
}

class CartLine {
  final Product product;
  double qty;
  CartLine(this.product, {this.qty = 1});
}

class Stats {
  final double todayTotal;
  final int todayCount;
  final int products;
  final int lowStock;
  final int suppliers;
  Stats(this.todayTotal, this.todayCount, this.products, this.lowStock,
      this.suppliers);
}

class Repo {
  static const _productSelect = '''
    SELECT p.*,
      (SELECT MIN(ps.cost) FROM product_suppliers ps JOIN suppliers s ON s.id = ps.supplier_id
         WHERE ps.product_id = p.id AND s.deleted = 0) AS min_cost,
      (SELECT MAX(ps.cost) FROM product_suppliers ps JOIN suppliers s ON s.id = ps.supplier_id
         WHERE ps.product_id = p.id AND s.deleted = 0) AS max_cost,
      (SELECT s.name FROM product_suppliers ps JOIN suppliers s ON s.id = ps.supplier_id
         WHERE ps.product_id = p.id AND s.deleted = 0 ORDER BY ps.cost ASC LIMIT 1) AS cheapest_name
    FROM products p
  ''';

  // ---------------- المنتجات ----------------
  static Future<List<Product>> products([String q = '']) async {
    final like = '%${q.trim()}%';
    final rows = await AppDb.db.rawQuery(
      '$_productSelect WHERE p.deleted = 0 AND (p.name LIKE ? OR p.barcode LIKE ?) ORDER BY p.name LIMIT 500',
      [like, like],
    );
    return rows.map(Product.fromMap).toList();
  }

  static Future<Product?> productByBarcode(String code) async {
    final rows = await AppDb.db.rawQuery(
      '$_productSelect WHERE p.deleted = 0 AND p.barcode = ? LIMIT 1',
      [code.trim()],
    );
    return rows.isEmpty ? null : Product.fromMap(rows.first);
  }

  static Future<Product?> product(int id) async {
    final rows = await AppDb.db
        .rawQuery('$_productSelect WHERE p.id = ? LIMIT 1', [id]);
    return rows.isEmpty ? null : Product.fromMap(rows.first);
  }

  static Future<int> saveProduct(Product p) async {
    final now = nowIso();
    final data = p.toMap()..['updated_at'] = now;
    if (p.id == null) {
      data['created_at'] = now;
      p.id = await AppDb.db.insert('products', data);
    } else {
      await AppDb.db
          .update('products', data, where: 'id = ?', whereArgs: [p.id]);
    }
    return p.id!;
  }

  static Future<void> deleteProduct(int id) => AppDb.db.update(
      'products', {'deleted': 1, 'updated_at': nowIso()},
      where: 'id = ?', whereArgs: [id]);

  // ---------------- الموردون ----------------
  static Future<List<Supplier>> suppliers() async {
    final rows = await AppDb.db
        .query('suppliers', where: 'deleted = 0', orderBy: 'name');
    return rows.map(Supplier.fromMap).toList();
  }

  static Future<int> saveSupplier(Supplier s) async {
    final now = nowIso();
    final data = s.toMap()..['updated_at'] = now;
    if (s.id == null) {
      data['created_at'] = now;
      s.id = await AppDb.db.insert('suppliers', data);
    } else {
      await AppDb.db
          .update('suppliers', data, where: 'id = ?', whereArgs: [s.id]);
    }
    return s.id!;
  }

  static Future<void> deleteSupplier(int id) => AppDb.db.update(
      'suppliers', {'deleted': 1, 'updated_at': nowIso()},
      where: 'id = ?', whereArgs: [id]);

  // ---------------- أسعار الموردين ----------------
  static Future<List<SupplierPrice>> supplierPrices(int productId) async {
    final rows = await AppDb.db.rawQuery('''
      SELECT ps.id, ps.supplier_id, s.name, ps.cost FROM product_suppliers ps
      JOIN suppliers s ON s.id = ps.supplier_id
      WHERE ps.product_id = ? AND s.deleted = 0 ORDER BY ps.cost ASC''',
        [productId]);
    return rows
        .map((r) => SupplierPrice(r['id'] as int, r['supplier_id'] as int,
            (r['name'] ?? '') as String, _d(r['cost'])))
        .toList();
  }

  static Future<void> setSupplierPrice(
      int productId, int supplierId, double cost) async {
    final now = nowIso();
    final updated = await AppDb.db.update(
      'product_suppliers',
      {'cost': cost, 'updated_at': now},
      where: 'product_id = ? AND supplier_id = ?',
      whereArgs: [productId, supplierId],
    );
    if (updated == 0) {
      await AppDb.db.insert('product_suppliers', {
        'uuid': newUuid(),
        'product_id': productId,
        'supplier_id': supplierId,
        'cost': cost,
        'updated_at': now,
      });
    }
  }

  static Future<void> removeSupplierPrice(int id) =>
      AppDb.db.delete('product_suppliers', where: 'id = ?', whereArgs: [id]);

  // ---------------- الشراء ----------------
  static Future<void> purchase(
      int productId, int? supplierId, double qty, double cost) async {
    final now = nowIso();
    await AppDb.db.transaction((txn) async {
      await txn.insert('purchases', {
        'uuid': newUuid(),
        'product_id': productId,
        'supplier_id': supplierId,
        'qty': qty,
        'cost': cost,
        'created_at': now,
      });
      await txn.rawUpdate(
        'UPDATE products SET stock = stock + ?, last_purchase_at = ?, updated_at = ? WHERE id = ?',
        [qty, now, now, productId],
      );
    });
    if (supplierId != null) {
      await setSupplierPrice(productId, supplierId, cost);
    }
  }

  // ---------------- البيع ----------------
  static Future<int> saveSale({
    required List<CartLine> lines,
    required String method,
    required String level,
    String? cardRef,
  }) async {
    final now = nowIso();
    final total =
        lines.fold<double>(0, (a, l) => a + l.qty * l.product.priceFor(level));
    return AppDb.db.transaction((txn) async {
      final saleId = await txn.insert('sales', {
        'uuid': newUuid(),
        'total': total,
        'payment_method': method,
        'card_ref': cardRef,
        'price_level': level,
        'items_count': lines.length,
        'created_at': now,
      });
      for (final l in lines) {
        await txn.insert('sale_items', {
          'sale_id': saleId,
          'product_id': l.product.id,
          'name': l.product.name,
          'qty': l.qty,
          'price': l.product.priceFor(level),
          'cost': l.product.maxCost ?? 0,
        });
        await txn.rawUpdate(
          'UPDATE products SET stock = stock - ?, last_sale_at = ?, updated_at = ? WHERE id = ?',
          [l.qty, now, now, l.product.id],
        );
      }
      return saleId;
    });
  }

  static Future<List<Map<String, Object?>>> recentSales() =>
      AppDb.db.query('sales', orderBy: 'id DESC', limit: 10);

  static Future<Stats> stats() async {
    final n = DateTime.now();
    final start = DateTime(n.year, n.month, n.day).toIso8601String();
    final s = await AppDb.db.rawQuery(
        'SELECT COALESCE(SUM(total),0) AS t, COUNT(*) AS c FROM sales WHERE created_at >= ?',
        [start]);
    final p = await AppDb.db.rawQuery(
        'SELECT COUNT(*) AS c, COALESCE(SUM(CASE WHEN min_stock > 0 AND stock <= min_stock THEN 1 ELSE 0 END),0) AS low FROM products WHERE deleted = 0');
    final sup = await AppDb.db
        .rawQuery('SELECT COUNT(*) AS c FROM suppliers WHERE deleted = 0');
    return Stats(
      _d(s.first['t']),
      (s.first['c'] as num).toInt(),
      (p.first['c'] as num).toInt(),
      (p.first['low'] as num).toInt(),
      (sup.first['c'] as num).toInt(),
    );
  }
}

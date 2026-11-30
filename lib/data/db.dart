import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show sqfliteFfiInit, databaseFactoryFfi;

/// معرّف فريد لكل سجل (يُستعمل لاحقاً في المزامنة بين الأجهزة)
String newUuid() {
  final r = Random.secure();
  return List<int>.generate(16, (_) => r.nextInt(256))
      .map((e) => e.toRadixString(16).padLeft(2, '0'))
      .join();
}

String nowIso() => DateTime.now().toIso8601String();

class AppDb {
  static late Database db;

  static Future<void> init() async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final path = p.join(dir.path, 'mlk_sync_store.db');
    db = await openDatabase(
      path,
      version: 1,
      onConfigure: (d) async => d.execute('PRAGMA foreign_keys = ON'),
      onCreate: _create,
    );
  }

  static Future<void> _create(Database d, int version) async {
    await d.execute('''
      CREATE TABLE products(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        barcode TEXT,
        name TEXT NOT NULL,
        category TEXT,
        unit TEXT,
        stock REAL NOT NULL DEFAULT 0,
        min_stock REAL NOT NULL DEFAULT 0,
        price_retail REAL NOT NULL DEFAULT 0,
        price_semi REAL NOT NULL DEFAULT 0,
        price_wholesale REAL NOT NULL DEFAULT 0,
        last_purchase_at TEXT,
        last_sale_at TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted INTEGER NOT NULL DEFAULT 0
      )''');
    await d.execute('CREATE INDEX idx_products_barcode ON products(barcode)');
    await d.execute('''
      CREATE TABLE suppliers(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        phone TEXT,
        whatsapp TEXT,
        viber TEXT,
        email TEXT,
        address TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted INTEGER NOT NULL DEFAULT 0
      )''');
    await d.execute('''
      CREATE TABLE product_suppliers(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        product_id INTEGER NOT NULL REFERENCES products(id),
        supplier_id INTEGER NOT NULL REFERENCES suppliers(id),
        cost REAL NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL,
        UNIQUE(product_id, supplier_id)
      )''');
    await d.execute('''
      CREATE TABLE purchases(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        product_id INTEGER NOT NULL REFERENCES products(id),
        supplier_id INTEGER REFERENCES suppliers(id),
        qty REAL NOT NULL,
        cost REAL NOT NULL,
        created_at TEXT NOT NULL
      )''');
    await d.execute('''
      CREATE TABLE sales(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        total REAL NOT NULL,
        payment_method TEXT NOT NULL,
        card_ref TEXT,
        price_level TEXT NOT NULL,
        items_count INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      )''');
    await d.execute('''
      CREATE TABLE sale_items(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        sale_id INTEGER NOT NULL REFERENCES sales(id),
        product_id INTEGER NOT NULL REFERENCES products(id),
        name TEXT NOT NULL,
        qty REAL NOT NULL,
        price REAL NOT NULL,
        cost REAL NOT NULL DEFAULT 0
      )''');
  }
}

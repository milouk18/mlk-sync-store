import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:uuid/uuid.dart';

part 'database.g.dart';

const _uuid = Uuid();

/// New UUID v4 for any row id (safe to merge across devices in phase 2).
String newId() => _uuid.v4();

/// Columns every synced table carries.
mixin SyncColumns on Table {
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get deviceId => text().withDefault(const Constant('local'))();
}

class Products extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  TextColumn get nameAr => text()();
  TextColumn get nameFr => text().nullable()();
  TextColumn get unit => text().withDefault(const Constant('piece'))();
  IntColumn get minStock => integer().withDefault(const Constant(0))();
  RealColumn get marginPercent => real().withDefault(const Constant(20.0))();
  BoolColumn get tracksExpiry => boolean().withDefault(const Constant(false))();
  IntColumn get expiryAlertDays => integer().withDefault(const Constant(30))();
  DateTimeColumn get lastPurchaseAt => dateTime().nullable()();
  TextColumn get lastPurchaseSupplierId => text().nullable()();
  IntColumn get lastPurchaseCostCentimes => integer().nullable()();
  DateTimeColumn get lastSaleAt => dateTime().nullable()();
  IntColumn get lastSalePriceCentimes => integer().nullable()();

  /// Archived: hidden from selling and lists; invoices and stock history
  /// stay. Not the same as taking units out of stock.
  BoolColumn get archived => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class ProductBarcodes extends Table with SyncColumns {
  TextColumn get code => text()();
  TextColumn get productId => text().references(Products, #id)();
  BoolColumn get isGenerated => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {code};
}

class ProductImages extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  TextColumn get productId => text().references(Products, #id)();
  TextColumn get localPath => text()();
  IntColumn get position => integer()();
  BoolColumn get isMain => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class ProductPrices extends Table with SyncColumns {
  TextColumn get productId => text().references(Products, #id)();

  /// `PriceTier.name`: retail, semiWholesale, wholesale.
  TextColumn get tier => text()();
  IntColumn get priceCentimes => integer()();

  @override
  Set<Column> get primaryKey => {productId, tier};
}

class Suppliers extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  TextColumn get name => text()();
  TextColumn get phone => text().nullable()();
  TextColumn get whatsapp => text().nullable()();
  TextColumn get viber => text().nullable()();
  TextColumn get email => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('SupplierPriceRow')
class SupplierPrices extends Table with SyncColumns {
  TextColumn get productId => text().references(Products, #id)();
  TextColumn get supplierId => text().references(Suppliers, #id)();
  IntColumn get unitCostCentimes => integer()();

  @override
  Set<Column> get primaryKey => {productId, supplierId};
}

@DataClassName('Batch')
class Batches extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  TextColumn get productId => text().references(Products, #id)();
  DateTimeColumn get expiresOn => dateTime().nullable()();
  TextColumn get lotNumber => text().nullable()();
  TextColumn get purchaseLineId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Stock is never stored as a number: it is the sum of these rows.
class StockMovements extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  TextColumn get productId => text().references(Products, #id)();
  TextColumn get batchId => text().nullable().references(Batches, #id)();

  /// Positive = in, negative = out.
  IntColumn get qty => integer()();

  /// purchase, sale, adjust, manual_in, manual_out, count (physical
  /// count adjustment, refId = count id) or hub_base (phone copy).
  TextColumn get kind => text()();
  TextColumn get refId => text().nullable()();
  DateTimeColumn get at => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

class Purchases extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  TextColumn get supplierId => text().references(Suppliers, #id)();
  DateTimeColumn get at => dateTime().withDefault(currentDateAndTime)();
  IntColumn get totalCentimes => integer()();
  TextColumn get note => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class PurchaseLines extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  TextColumn get purchaseId => text().references(Purchases, #id)();
  TextColumn get productId => text().references(Products, #id)();
  TextColumn get batchId => text().nullable().references(Batches, #id)();
  IntColumn get qty => integer()();
  IntColumn get unitCostCentimes => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

class Customers extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  TextColumn get name => text()();
  TextColumn get phone => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class Sales extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  DateTimeColumn get at => dateTime().withDefault(currentDateAndTime)();
  IntColumn get totalCentimes => integer()();

  /// `PaymentMethod.name`: cash, card, debt, mixed.
  TextColumn get method => text()();
  IntColumn get cashCentimes => integer().withDefault(const Constant(0))();
  IntColumn get cardCentimes => integer().withDefault(const Constant(0))();
  IntColumn get debtCentimes => integer().withDefault(const Constant(0))();
  TextColumn get cardReference => text().nullable()();
  TextColumn get customerId => text().nullable().references(Customers, #id)();

  @override
  Set<Column> get primaryKey => {id};
}

class SaleLines extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  TextColumn get saleId => text().references(Sales, #id)();
  TextColumn get productId => text().references(Products, #id)();
  IntColumn get qty => integer()();
  IntColumn get unitPriceCentimes => integer()();

  /// Actual cost at sale time (last purchase cost), used for real profit.
  IntColumn get unitCostCentimes => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Phone side: sales waiting to be confirmed by the shop computer.
/// A row stays `pending` until the computer answers that it saved the sale.
@DataClassName('OutboxEntry')
class SyncOutbox extends Table {
  TextColumn get saleId => text().references(Sales, #id)();

  /// pending or synced.
  TextColumn get state => text().withDefault(const Constant('pending'))();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get syncedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {saleId};
}

/// Phone side: every catalog or stock change made on the phone (new
/// product, new name or barcode, archive, units in or out, physical
/// count), kept until the computer confirms it. [id] never changes, so a
/// resend after a lost confirmation is recognised by the computer.
@DataClassName('SyncOp')
class SyncOps extends Table {
  TextColumn get id => text()();

  /// Order of the changes on this phone.
  IntColumn get seq => integer()();

  /// product_create, product_update, product_archive, stock_move,
  /// count_commit.
  TextColumn get kind => text()();
  TextColumn get productId => text().nullable()();

  /// JSON of the change.
  TextColumn get payload => text()();

  /// When the change was made (used by «مزامنة فترة»).
  DateTimeColumn get at => dateTime()();

  /// pending, synced, conflict or dropped.
  TextColumn get state => text().withDefault(const Constant('pending'))();

  /// Send even if the computer changed the same field (owner chose the
  /// phone's version after a conflict).
  BoolColumn get force => boolean().withDefault(const Constant(false))();
  IntColumn get attempts => integer().withDefault(const Constant(0))();

  /// Refusal code, or JSON of the conflict.
  TextColumn get lastError => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get syncedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Computer side: phone changes already applied (by their fixed id), so
/// the same change sent twice changes nothing the second time.
class AppliedOps extends Table {
  TextColumn get opId => text()();
  TextColumn get deviceId => text()();
  TextColumn get kind => text()();
  DateTimeColumn get appliedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {opId};
}

/// A physical stock count (الجرد الفعلي).
class InventoryCounts extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get committedAt => dateTime().nullable()();

  /// open, committed or cancelled.
  TextColumn get status => text().withDefault(const Constant('open'))();
  TextColumn get note => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One product counted in an [InventoryCounts] row.
class InventoryCountLines extends Table with SyncColumns {
  TextColumn get countId => text().references(InventoryCounts, #id)();
  TextColumn get productId => text().references(Products, #id)();

  /// Stock the system showed at the moment the product was counted.
  IntColumn get theoreticalQty => integer()();
  IntColumn get countedQty => integer()();
  DateTimeColumn get countedAt => dateTime()();

  /// Adjustment written when the count was approved (counted − theoretical).
  IntColumn get adjustmentQty => integer().nullable()();

  @override
  Set<Column> get primaryKey => {countId, productId};
}

/// Computer side: phones allowed to exchange the shop's data.
@DataClassName('PairedDevice')
class PairedDevices extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();

  /// SHA-256 of the device's secret token (the token itself is never stored).
  TextColumn get tokenHash => text().unique()();
  DateTimeColumn get pairedAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get lastSeenAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Small key/value store (barcode sequence, language, …).
class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

@DriftDatabase(
  tables: [
    Products,
    ProductBarcodes,
    ProductImages,
    ProductPrices,
    Suppliers,
    SupplierPrices,
    Batches,
    StockMovements,
    Purchases,
    PurchaseLines,
    Customers,
    Sales,
    SaleLines,
    Settings,
    SyncOutbox,
    PairedDevices,
    SyncOps,
    AppliedOps,
    InventoryCounts,
    InventoryCountLines,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// The app's on-device database file.
  factory AppDatabase.open() =>
      AppDatabase(driftDatabase(
          // Own file: this test line installs next to the other build and
          // must never open its database (different tables).
          name: 'mlk_sync_store_inventory'));

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          // v2: local Wi-Fi link (existing shop data is kept as is).
          if (from < 2) {
            await m.createTable(syncOutbox);
            await m.createTable(pairedDevices);
          }
          // v3: archive, phone changes queue, physical counts.
          if (from < 3) {
            final cols = await customSelect("SELECT name FROM pragma_table_info('products')")
                .map((r) => r.read<String>('name'))
                .get();
            if (!cols.contains('archived')) await m.addColumn(products, products.archived);
            await m.createTable(syncOps);
            await m.createTable(appliedOps);
            await m.createTable(inventoryCounts);
            await m.createTable(inventoryCountLines);
          }
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  Future<String?> readSetting(String key) async {
    final row = await (select(settings)..where((s) => s.key.equals(key)))
        .getSingleOrNull();
    return row?.value;
  }

  Future<void> writeSetting(String key, String value) => into(settings)
      .insertOnConflictUpdate(SettingsCompanion.insert(key: key, value: value));
}

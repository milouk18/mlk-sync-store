import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:uuid/uuid.dart';

import '../domain/permissions.dart';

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

  /// Archived products are hidden from sale and lists, but kept (history).
  BoolColumn get archived => boolean().withDefault(const Constant(false))();

  /// Shop's own product reference (searchable), and its category.
  TextColumn get reference => text().nullable()();
  TextColumn get category => text().nullable()();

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

  /// purchase, sale, adjust (manual in/out), count (physical inventory)
  /// or hub_base (phone: the computer's stock).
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

  /// Highest debt allowed (null: no limit). v8.
  IntColumn get debtLimitCentimes => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Money a customer paid back on his debt (part or all).
@DataClassName('CustomerPayment')
class CustomerPayments extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  TextColumn get customerId => text().references(Customers, #id)();
  DateTimeColumn get at => dateTime().withDefault(currentDateAndTime)();
  IntColumn get amountCentimes => integer()();
  TextColumn get note => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Linked phone: each customer's debt as the computer knows it (all
/// devices), copied with the catalog.
@DataClassName('HubCustomerBalance')
class HubCustomerBalances extends Table {
  TextColumn get customerId => text()();
  IntColumn get balanceCentimes => integer()();

  @override
  Set<Column> get primaryKey => {customerId};
}

/// The cash drawer of this device, from opening to closing.
@DataClassName('CashSession')
class CashSessions extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  DateTimeColumn get openedAt => dateTime().withDefault(currentDateAndTime)();
  IntColumn get openingCentimes => integer()();
  DateTimeColumn get closedAt => dateTime().nullable()();
  IntColumn get expectedCentimes => integer().nullable()();
  IntColumn get countedCentimes => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Money out (expense) or in (other income) outside sales.
@DataClassName('CashEntry')
class CashEntries extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  DateTimeColumn get at => dateTime().withDefault(currentDateAndTime)();

  /// expense or income.
  TextColumn get kind => text()();
  TextColumn get category => text()();
  IntColumn get amountCentimes => integer()();
  TextColumn get note => text().nullable()();
  TextColumn get sessionId => text().nullable()();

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

  /// Invoice number shown to people, unique across the shop's devices:
  /// `<device code>-<sequence>` (e.g. `000-000123` on the computer).
  TextColumn get number => text().nullable()();

  /// Set when the whole invoice was cancelled (its stock came back).
  DateTimeColumn get cancelledAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Goods brought back on an invoice (or the whole invoice cancelled). The
/// units come back into stock with `return` movements whose refId is the
/// return's id.
@DataClassName('SaleReturn')
class SaleReturns extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  TextColumn get saleId => text().references(Sales, #id)();
  DateTimeColumn get at => dateTime().withDefault(currentDateAndTime)();
  IntColumn get totalCentimes => integer()();

  /// True when this return cancels the whole invoice.
  BoolColumn get cancelsSale => boolean().withDefault(const Constant(false))();
  TextColumn get note => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('SaleReturnLine')
class SaleReturnLines extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  TextColumn get returnId => text().references(SaleReturns, #id)();
  TextColumn get productId => text().references(Products, #id)();
  IntColumn get qty => integer()();
  IntColumn get unitPriceCentimes => integer()();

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

/// Physical inventory: what was counted on the shelf at [at], what the
/// software expected, and the correction written as a `count` movement.
@DataClassName('StockCount')
class StockCounts extends Table with SyncColumns {
  TextColumn get id => text().clientDefault(newId)();
  TextColumn get productId => text().references(Products, #id)();
  IntColumn get countedQty => integer()();
  IntColumn get expectedQty => integer()();
  IntColumn get deltaQty => integer()();
  DateTimeColumn get at => dateTime().withDefault(currentDateAndTime)();
  TextColumn get note => text().nullable()();

  /// approved (stock corrected), waiting (draft: a linked phone may still
  /// have sales from before the count), recount (a phone sale is too close
  /// to the count to know if it was counted), superseded or cancelled.
  TextColumn get status => text().withDefault(const Constant('approved'))();

  /// Waiting draft: ids of the phones it waits for, comma separated.
  TextColumn get waitingFor => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Computer side: a phone movement whose real time is only known to lie
/// between [earliest] and [latest] (the phone's clock was changed while it
/// was cut off). A count inside this range cannot be approved.
@DataClassName('MovementTimeRange')
class MovementTimeRanges extends Table {
  TextColumn get refId => text()();
  TextColumn get productId => text()();
  TextColumn get deviceId => text()();
  DateTimeColumn get earliest => dateTime()();
  DateTimeColumn get latest => dateTime()();

  @override
  Set<Column> get primaryKey => {refId, productId};
}

/// Phone side: product changes and stock changes waiting to be confirmed by
/// the shop computer (same idea as [SyncOutbox] for sales). The id is also
/// the `refId` of the stock movement it carries, so the computer stores it
/// once even when it is sent again.
@DataClassName('SyncOp')
class SyncOps extends Table {
  TextColumn get id => text()();

  /// product, stock_adjust or stock_count.
  TextColumn get kind => text()();
  TextColumn get productId => text().nullable()();

  /// JSON body sent to the computer.
  TextColumn get payload => text()();

  /// pending or synced.
  TextColumn get state => text().withDefault(const Constant('pending'))();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get syncedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Computer side: operations from phones already applied (never twice).
@DataClassName('AppliedOp')
class AppliedOps extends Table {
  TextColumn get id => text()();
  TextColumn get deviceId => text()();
  TextColumn get kind => text()();
  DateTimeColumn get appliedAt => dateTime().withDefault(currentDateAndTime)();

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

/// Computer side: phones allowed to exchange the shop's data.
@DataClassName('PairedDevice')
class PairedDevices extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();

  /// SHA-256 of the device's secret token (the token itself is never stored).
  TextColumn get tokenHash => text().unique()();
  DateTimeColumn get pairedAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get lastSeenAt => dateTime().nullable()();

  /// Computer clock − phone clock, measured on each request (ms).
  IntColumn get clockOffsetMs => integer().nullable()();

  /// The phone's clock was changed while it was cut off: the offset before
  /// the change, kept until the phone has sent everything recorded before
  /// (those times may be on either clock).
  IntColumn get clockPrevOffsetMs => integer().nullable()();

  /// Computer time up to which this phone has sent everything it recorded
  /// (it said so with nothing left waiting).
  DateTimeColumn get completeUntil => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Accounts of the people working in the shop (v8). The secret code is
/// never stored: only a slow salted hash (PBKDF2-SHA256).
@DataClassName('AppUser')
class AppUsers extends Table {
  TextColumn get id => text().clientDefault(newId)();
  TextColumn get name => text()();

  /// [Role] name.
  TextColumn get role => text()();

  /// `pbkdf2-sha256$iterations$salt$hash` (base64).
  TextColumn get pinHash => text()();

  /// Allowed [Perm] names, comma separated.
  TextColumn get perms => text()();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

/// Who did what, when, on which device, with the values before and after
/// (v8). Rows are only ever added.
@DataClassName('AuditEntry')
class AuditEntries extends Table {
  TextColumn get id => text().clientDefault(newId)();
  DateTimeColumn get at => dateTime().withDefault(currentDateAndTime)();
  TextColumn get userId => text().nullable()();
  TextColumn get userName => text().nullable()();
  TextColumn get device => text().nullable()();
  TextColumn get action => text()();
  TextColumn get entity => text().nullable()();
  TextColumn get entityId => text().nullable()();

  /// JSON of the values before / after the change.
  TextColumn get before => text().nullable()();
  TextColumn get after => text().nullable()();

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
    StockCounts,
    SyncOps,
    AppliedOps,
    MovementTimeRanges,
    SaleReturns,
    SaleReturnLines,
    CustomerPayments,
    HubCustomerBalances,
    CashSessions,
    CashEntries,
    AppUsers,
    AuditEntries,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// The app's on-device database file.
  factory AppDatabase.open() =>
      AppDatabase(driftDatabase(name: 'mlk_sync_store'));

  /// Version of the database layout of this release.
  static const currentSchema = 8;

  /// What the signed-in user may do; every service checks it. Open (all
  /// allowed) until the owner creates accounts.
  Access access = const OpenAccess();

  @override
  int get schemaVersion => currentSchema;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          // v2: local Wi-Fi link (existing shop data is kept as is).
          if (from < 2) {
            await m.createTable(syncOutbox);
            await m.createTable(pairedDevices);
          }
          // v3: archive, physical inventory, product/stock changes from phones.
          // Each step checks first, so a half-upgraded file is fixed too.
          if (from < 3) {
            if (!await _hasColumn('products', 'archived')) {
              await m.addColumn(products, products.archived);
            }
            for (final t in <TableInfo>[stockCounts, syncOps, appliedOps]) {
              if (!await _hasTable(t.actualTableName)) await m.createTable(t);
            }
          }
          // v4: count drafts, phone clock and «sent everything until».
          if (from < 4) {
            if (!await _hasColumn('stock_counts', 'status')) {
              await m.addColumn(stockCounts, stockCounts.status);
            }
            if (!await _hasColumn('stock_counts', 'waiting_for')) {
              await m.addColumn(stockCounts, stockCounts.waitingFor);
            }
            if (!await _hasColumn('paired_devices', 'clock_offset_ms')) {
              await m.addColumn(pairedDevices, pairedDevices.clockOffsetMs);
            }
            if (!await _hasColumn('paired_devices', 'complete_until')) {
              await m.addColumn(pairedDevices, pairedDevices.completeUntil);
            }
          }
          // v5: phone clock changed while cut off.
          if (from < 5) {
            if (!await _hasColumn('paired_devices', 'clock_prev_offset_ms')) {
              await m.addColumn(pairedDevices, pairedDevices.clockPrevOffsetMs);
            }
            if (!await _hasTable('movement_time_ranges')) {
              await m.createTable(movementTimeRanges);
            }
          }
          // v6: product reference/category, invoice numbers, returns.
          if (from < 6) {
            if (!await _hasColumn('products', 'reference')) {
              await m.addColumn(products, products.reference);
            }
            if (!await _hasColumn('products', 'category')) {
              await m.addColumn(products, products.category);
            }
            if (!await _hasColumn('sales', 'number')) {
              await m.addColumn(sales, sales.number);
            }
            if (!await _hasColumn('sales', 'cancelled_at')) {
              await m.addColumn(sales, sales.cancelledAt);
            }
            for (final t in <TableInfo>[saleReturns, saleReturnLines]) {
              if (!await _hasTable(t.actualTableName)) await m.createTable(t);
            }
          }
          // v7: customer payments and debts, cash drawer, expenses.
          if (from < 7) {
            for (final t in <TableInfo>[
              customerPayments,
              hubCustomerBalances,
              cashSessions,
              cashEntries
            ]) {
              if (!await _hasTable(t.actualTableName)) await m.createTable(t);
            }
          }
          // v8: user accounts, audit log, customer debt limit.
          if (from < 8) {
            for (final t in <TableInfo>[appUsers, auditEntries]) {
              if (!await _hasTable(t.actualTableName)) await m.createTable(t);
            }
            if (!await _hasColumn('customers', 'debt_limit_centimes')) {
              await m.addColumn(customers, customers.debtLimitCentimes);
            }
          }
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
          await createIndexes();
        },
      );

  /// Indexes on the columns every screen filters on. Stock is a sum of
  /// movements per product, invoices are read by sale, statements by
  /// customer…: without them each of these reads the whole table, which
  /// gets slow after a few months of sales. «IF NOT EXISTS»: created once,
  /// on new and on upgraded files alike; they change no data, so the
  /// layout version and the backups stay the same.
  static const indexes = {
    'idx_stock_movements_product': 'stock_movements (product_id, batch_id)',
    'idx_stock_movements_ref': 'stock_movements (ref_id)',
    'idx_sale_lines_sale': 'sale_lines (sale_id)',
    'idx_sale_lines_product': 'sale_lines (product_id)',
    'idx_sales_at': 'sales (at)',
    'idx_sales_customer': 'sales (customer_id)',
    'idx_sales_number': 'sales (number)',
    'idx_sale_returns_sale': 'sale_returns (sale_id)',
    'idx_sale_returns_at': 'sale_returns (at)',
    'idx_sale_return_lines_return': 'sale_return_lines (return_id)',
    'idx_purchase_lines_purchase': 'purchase_lines (purchase_id)',
    'idx_purchase_lines_product': 'purchase_lines (product_id)',
    'idx_batches_product': 'batches (product_id)',
    'idx_product_barcodes_product': 'product_barcodes (product_id)',
    'idx_customer_payments_customer': 'customer_payments (customer_id)',
    'idx_cash_entries_at': 'cash_entries (at)',
    'idx_stock_counts_product': 'stock_counts (product_id, at)',
    'idx_sync_outbox_state': 'sync_outbox (state)',
    'idx_sync_ops_state': 'sync_ops (state, kind)',
    'idx_audit_at': 'audit_entries (at)',
  };

  Future<void> createIndexes() async {
    for (final e in indexes.entries) {
      await customStatement('CREATE INDEX IF NOT EXISTS ${e.key} ON ${e.value}');
    }
  }

  Future<bool> _hasTable(String name) async => (await customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
          variables: [Variable.withString(name)])
      .get())
      .isNotEmpty;

  Future<bool> _hasColumn(String table, String column) async =>
      (await customSelect('PRAGMA table_info("$table")').get())
          .any((r) => r.read<String>('name') == column);

  Future<String?> readSetting(String key) async {
    final row = await (select(settings)..where((s) => s.key.equals(key)))
        .getSingleOrNull();
    return row?.value;
  }

  Future<void> writeSetting(String key, String value) => into(settings)
      .insertOnConflictUpdate(SettingsCompanion.insert(key: key, value: value));
}

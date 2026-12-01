import 'package:drift/drift.dart';

import '../data/database.dart';
import '../services/sale_service.dart';

/// Phone settings of the link with the shop computer.
abstract final class LinkKeys {
  static const hosts = 'link.hosts';
  static const port = 'link.port';
  static const fingerprint = 'link.fp';
  static const token = 'link.token';
  static const hubId = 'link.hubId';
  static const shopName = 'link.shop';
  static const rev = 'link.rev';
  static const all = [hosts, port, fingerprint, token, hubId, shopName, rev];
}

class LinkSettings {
  const LinkSettings({
    required this.hosts,
    required this.port,
    required this.fingerprint,
    required this.token,
    required this.hubId,
    this.shopName = '',
  });

  final List<String> hosts;
  final int port;
  final String fingerprint;
  final String token;
  final String hubId;
  final String shopName;

  static Future<LinkSettings?> load(AppDatabase db) async {
    final token = await db.readSetting(LinkKeys.token);
    if (token == null) return null;
    return LinkSettings(
      hosts: (await db.readSetting(LinkKeys.hosts) ?? '')
          .split(',')
          .where((h) => h.isNotEmpty)
          .toList(),
      port: int.parse(await db.readSetting(LinkKeys.port) ?? '0'),
      fingerprint: await db.readSetting(LinkKeys.fingerprint) ?? '',
      token: token,
      hubId: await db.readSetting(LinkKeys.hubId) ?? '',
      shopName: await db.readSetting(LinkKeys.shopName) ?? '',
    );
  }

  Future<void> save(AppDatabase db) => db.transaction(() async {
        await db.writeSetting(LinkKeys.hosts, hosts.join(','));
        await db.writeSetting(LinkKeys.port, '$port');
        await db.writeSetting(LinkKeys.fingerprint, fingerprint);
        await db.writeSetting(LinkKeys.token, token);
        await db.writeSetting(LinkKeys.hubId, hubId);
        await db.writeSetting(LinkKeys.shopName, shopName);
      });

  static Future<void> clear(AppDatabase db) =>
      (db.delete(db.settings)..where((s) => s.key.isIn(LinkKeys.all))).go();
}

/// The computer refused a sale; the phone keeps it and shows why.
class SyncRejected implements Exception {
  SyncRejected(this.code);
  final String code;
  @override
  String toString() => 'SyncRejected($code)';
}

/// Everything the link reads or writes in the local database, on both sides.
class SyncStore {
  SyncStore(this.db);
  final AppDatabase db;

  Future<String> deviceId() async {
    var id = await db.readSetting('device_id');
    if (id == null) {
      id = newId();
      await db.writeSetting('device_id', id);
    }
    return id;
  }

  // ---------------------------------------------------------------- phone

  /// Called inside the sale's transaction: queues the sale when the phone
  /// is linked to a computer.
  Future<void> enqueueIfLinked(String saleId) async {
    if (await db.readSetting(LinkKeys.token) == null) return;
    await db.into(db.syncOutbox).insert(
        SyncOutboxCompanion.insert(saleId: saleId),
        mode: InsertMode.insertOrIgnore);
  }

  Future<int> pendingCount() async {
    final c = db.syncOutbox.saleId.count();
    final q = db.selectOnly(db.syncOutbox)
      ..addColumns([c])
      ..where(db.syncOutbox.state.equals('pending'));
    return (await q.getSingle()).read(c) ?? 0;
  }

  /// Last refusal reason among pending sales, if any.
  Future<String?> pendingError() async {
    final rows = await (db.select(db.syncOutbox)
          ..where((o) => o.state.equals('pending') & o.lastError.isNotNull())
          ..limit(1))
        .get();
    return rows.isEmpty ? null : rows.first.lastError;
  }

  /// Pending sales with all their rows, ids included, oldest first.
  Future<List<Map<String, dynamic>>> pendingSalePayloads({int limit = 20}) async {
    final entries = await (db.select(db.syncOutbox)
          ..where((o) => o.state.equals('pending'))
          ..orderBy([(o) => OrderingTerm.asc(o.createdAt)])
          ..limit(limit))
        .get();
    final out = <Map<String, dynamic>>[];
    for (final e in entries) {
      final sale = await (db.select(db.sales)..where((s) => s.id.equals(e.saleId)))
          .getSingle();
      final lines = await (db.select(db.saleLines)
            ..where((l) => l.saleId.equals(e.saleId)))
          .get();
      final moves = await (db.select(db.stockMovements)
            ..where((m) => m.refId.equals(e.saleId) & m.kind.equals('sale')))
          .get();
      final customer = sale.customerId == null
          ? null
          : await (db.select(db.customers)
                ..where((c) => c.id.equals(sale.customerId!)))
              .getSingleOrNull();
      out.add({
        'sale': sale.toJson(),
        'lines': [for (final l in lines) l.toJson()],
        'movements': [for (final m in moves) m.toJson()],
        if (customer != null) 'customer': customer.toJson(),
      });
    }
    return out;
  }

  /// True once the computer confirmed it saved this sale.
  Future<bool> isSynced(String saleId) async =>
      await (db.select(db.syncOutbox)
            ..where((o) => o.saleId.equals(saleId) & o.state.equals('synced')))
          .getSingleOrNull() !=
      null;

  Future<void> markSynced(Iterable<String> saleIds) async {
    if (saleIds.isEmpty) return;
    await (db.update(db.syncOutbox)..where((o) => o.saleId.isIn(saleIds))).write(
        SyncOutboxCompanion(
            state: const Value('synced'),
            lastError: const Value(null),
            syncedAt: Value(DateTime.now())));
  }

  Future<void> markRejected(String saleId, String error) => db.customUpdate(
        'UPDATE sync_outbox SET attempts = attempts + 1, last_error = ? WHERE sale_id = ?',
        variables: [Variable.withString(error), Variable.withString(saleId)],
        updates: {db.syncOutbox},
      );

  /// Replaces the phone's copy of the catalog and stock with the computer's.
  /// Stock on the phone = computer's stock + this phone's sales not yet
  /// confirmed by the computer.
  Future<void> applySnapshot(Map<String, dynamic> snap) => db.transaction(() async {
        List<Map<String, dynamic>> rows(String k) =>
            [for (final r in (snap[k] as List? ?? const [])) (r as Map).cast<String, dynamic>()];

        final products = rows('products').map(Product.fromJson).toList();
        final ids = [for (final p in products) p.id];
        for (final p in products) {
          await db.into(db.products).insertOnConflictUpdate(p);
        }
        for (final s in rows('suppliers').map(Supplier.fromJson)) {
          await db.into(db.suppliers).insertOnConflictUpdate(s);
        }
        for (final c in rows('customers').map(Customer.fromJson)) {
          await db.into(db.customers).insertOnConflictUpdate(c);
        }
        for (final chunk in _chunks(ids)) {
          await (db.delete(db.productBarcodes)..where((b) => b.productId.isIn(chunk))).go();
          await (db.delete(db.productPrices)..where((b) => b.productId.isIn(chunk))).go();
          await (db.delete(db.supplierPrices)..where((b) => b.productId.isIn(chunk))).go();
        }
        for (final b in rows('barcodes').map(ProductBarcode.fromJson)) {
          await db.into(db.productBarcodes).insertOnConflictUpdate(b);
        }
        for (final p in rows('prices').map(ProductPrice.fromJson)) {
          await db.into(db.productPrices).insertOnConflictUpdate(p);
        }
        for (final p in rows('supplierPrices').map(SupplierPriceRow.fromJson)) {
          await db.into(db.supplierPrices).insertOnConflictUpdate(p);
        }

        // Stock: keep only this phone's own queued sales, then add one base
        // row per product so the total matches the computer.
        final queued = db.selectOnly(db.syncOutbox)..addColumns([db.syncOutbox.saleId]);
        for (final chunk in _chunks(ids)) {
          await (db.delete(db.stockMovements)
                ..where((m) =>
                    m.productId.isIn(chunk) &
                    (m.refId.isNull() | m.refId.isNotInQuery(queued))))
              .go();
        }
        final confirmed = <String, int>{};
        final r = await db.customSelect(
          "SELECT m.product_id AS p, SUM(m.qty) AS q FROM stock_movements m "
          "JOIN sync_outbox o ON o.sale_id = m.ref_id "
          "WHERE m.kind = 'sale' AND o.state = 'synced' GROUP BY m.product_id",
          readsFrom: {db.stockMovements, db.syncOutbox},
        ).get();
        for (final row in r) {
          confirmed[row.read<String>('p')] = row.read<int>('q');
        }
        final stock = (snap['stock'] as Map? ?? const {}).cast<String, dynamic>();
        for (final id in ids) {
          final base = ((stock[id] as num?)?.toInt() ?? 0) - (confirmed[id] ?? 0);
          if (base != 0) {
            await db.into(db.stockMovements).insert(StockMovementsCompanion.insert(
                productId: id, qty: base, kind: 'hub_base'));
          }
        }
      });

  // ------------------------------------------------------------- computer

  /// Saves one sale sent by a phone, all or nothing. Sending the same sale
  /// again returns `duplicate` without writing anything (ids are fixed on
  /// the phone, and are primary keys here).
  Future<String> applySale(Map<String, dynamic> payload, String fromDevice) =>
      db.transaction(() async {
        final sale = Sale.fromJson((payload['sale'] as Map).cast<String, dynamic>());
        final exists = await (db.select(db.sales)..where((s) => s.id.equals(sale.id)))
            .getSingleOrNull();
        if (exists != null) return 'duplicate';

        final lines = [
          for (final l in payload['lines'] as List)
            SaleLine.fromJson((l as Map).cast<String, dynamic>())
        ];
        final moves = [
          for (final m in payload['movements'] as List)
            StockMovement.fromJson((m as Map).cast<String, dynamic>())
        ];
        if (lines.isEmpty || lines.any((l) => l.saleId != sale.id)) {
          throw SyncRejected('bad_sale');
        }
        final productIds = {...lines.map((l) => l.productId), ...moves.map((m) => m.productId)};
        final known = await (db.select(db.products)..where((p) => p.id.isIn(productIds))).get();
        if (known.length != productIds.length) throw SyncRejected('unknown_product');

        final c = payload['customer'];
        if (c != null) {
          await db.into(db.customers).insert(
              Customer.fromJson((c as Map).cast<String, dynamic>()).copyWith(deviceId: fromDevice),
              mode: InsertMode.insertOrIgnore);
        }
        await db.into(db.sales).insert(sale.copyWith(deviceId: fromDevice));
        for (final l in lines) {
          await db.into(db.saleLines).insert(l.copyWith(deviceId: fromDevice));
        }

        // The phone has no batches: give its stock movement the computer's
        // batches in FEFO order (the sale already happened, so expired
        // batches are used last instead of refusing). The first part keeps
        // the phone's id, extra parts get ids derived from it.
        final sales = SaleService(db);
        final today = DateTime.now();
        for (final m in moves) {
          var left = -m.qty;
          if (left <= 0 || m.kind != 'sale' || m.refId != sale.id) {
            throw SyncRejected('bad_movement');
          }
          final batches = (await sales.batchStock(m.productId))
              .where((b) => b.remainingQty > 0)
              .toList()
            ..sort((a, b) {
              bool exp(BatchView v) =>
                  v.expiresOn != null &&
                  v.expiresOn!.isBefore(DateTime(today.year, today.month, today.day));
              return (exp(a) ? 1 : 0) - (exp(b) ? 1 : 0);
            });
          var part = 0;
          Future<void> put(String? batchId, int qty) async {
            await db.into(db.stockMovements).insert(m.copyWith(
                  id: part == 0 ? m.id : '${m.id}~$part',
                  batchId: Value(batchId),
                  qty: -qty,
                  deviceId: fromDevice,
                ));
            part++;
          }

          for (final b in batches) {
            if (left == 0) break;
            final take = left < b.remainingQty ? left : b.remainingQty;
            await put(b.batchId, take);
            left -= take;
          }
          if (left > 0) await put(null, left);
        }

        for (final l in lines) {
          final p = known.firstWhere((p) => p.id == l.productId);
          if (p.lastSaleAt == null || !p.lastSaleAt!.isAfter(sale.at)) {
            await (db.update(db.products)..where((x) => x.id.equals(p.id))).write(
                ProductsCompanion(
                    lastSaleAt: Value(sale.at),
                    lastSalePriceCentimes: Value(l.unitPriceCentimes),
                    updatedAt: Value(DateTime.now())));
          }
        }
        return 'saved';
      });

  /// Changes whenever anything the phone copies changes.
  Future<String> revision() async {
    String part(String t) => "(SELECT count(*) || ':' || coalesce(max(updated_at), 0) FROM $t)";
    final row = await db.customSelect(
      "SELECT ${part('products')} || '|' || ${part('product_barcodes')} || '|' || "
      "${part('product_prices')} || '|' || ${part('suppliers')} || '|' || "
      "${part('supplier_prices')} || '|' || ${part('customers')} || '|' || "
      "(SELECT count(*) || ':' || coalesce(max(rowid), 0) || ':' || coalesce(sum(qty), 0) FROM stock_movements) AS rev",
      readsFrom: {
        db.products,
        db.productBarcodes,
        db.productPrices,
        db.suppliers,
        db.supplierPrices,
        db.customers,
        db.stockMovements
      },
    ).getSingle();
    return row.read<String>('rev');
  }

  Future<Map<String, dynamic>> buildSnapshot() => db.transaction(() async {
        final sum = db.stockMovements.qty.sum();
        final q = db.selectOnly(db.stockMovements)
          ..addColumns([db.stockMovements.productId, sum])
          ..groupBy([db.stockMovements.productId]);
        return {
          'rev': await revision(),
          'products': [for (final r in await db.select(db.products).get()) r.toJson()],
          'barcodes': [for (final r in await db.select(db.productBarcodes).get()) r.toJson()],
          'prices': [for (final r in await db.select(db.productPrices).get()) r.toJson()],
          'suppliers': [for (final r in await db.select(db.suppliers).get()) r.toJson()],
          'supplierPrices': [for (final r in await db.select(db.supplierPrices).get()) r.toJson()],
          'customers': [for (final r in await db.select(db.customers).get()) r.toJson()],
          'stock': {
            for (final r in await q.get())
              r.read(db.stockMovements.productId)!: r.read(sum) ?? 0,
          },
        };
      });

  Iterable<List<String>> _chunks(List<String> ids, [int size = 500]) sync* {
    for (var i = 0; i < ids.length; i += size) {
      yield ids.sublist(i, i + size > ids.length ? ids.length : i + size);
    }
  }
}

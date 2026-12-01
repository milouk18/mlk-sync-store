import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';

import '../data/database.dart';
import '../domain/barcode.dart';
import '../domain/period.dart';
import '../domain/pricing.dart';
import '../services/catalog_service.dart';
import '../services/customer_service.dart';
import '../services/inventory_service.dart';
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

/// Kinds of [SyncOps] rows, in the order the phone sends them: products
/// first (a sale may need a product created on the phone), then sales,
/// then stock changes (a count compares with the stock after those sales).
abstract final class OpKinds {
  static const product = 'product';
  static const stockAdjust = 'stock_adjust';
  static const stockCount = 'stock_count';

  /// Goods brought back / invoice cancelled (after sales: it refers to one).
  static const saleReturn = 'sale_return';

  /// A customer paid back part of his debt (after sales).
  static const customerPayment = 'customer_payment';

  /// An expense or other income (cash drawer).
  static const cashEntry = 'cash_entry';
  static const catalog = [product];
  static const stock = [stockAdjust, stockCount, saleReturn, customerPayment, cashEntry];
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

  /// Sales and product/stock changes not yet confirmed by the computer.
  Future<int> pendingCount() async => await pendingSalesCount() + await pendingOpsCount();

  Future<int> pendingSalesCount() async {
    final c = db.syncOutbox.saleId.count();
    final q = db.selectOnly(db.syncOutbox)
      ..addColumns([c])
      ..where(db.syncOutbox.state.equals('pending'));
    return (await q.getSingle()).read(c) ?? 0;
  }

  Future<int> pendingOpsCount() async {
    final c = db.syncOps.id.count();
    final q = db.selectOnly(db.syncOps)
      ..addColumns([c])
      ..where(db.syncOps.state.equals('pending'));
    return (await q.getSingle()).read(c) ?? 0;
  }

  /// Last refusal reason among pending sales or changes, if any.
  Future<String?> pendingError() async {
    final rows = await (db.select(db.syncOutbox)
          ..where((o) => o.state.equals('pending') & o.lastError.isNotNull())
          ..limit(1))
        .get();
    if (rows.isNotEmpty) return rows.first.lastError;
    final ops = await (db.select(db.syncOps)
          ..where((o) => o.state.equals('pending') & o.lastError.isNotNull())
          ..limit(1))
        .get();
    return ops.isEmpty ? null : ops.first.lastError;
  }

  /// Sales and changes already confirmed by the computer.
  Future<int> syncedCount() async {
    final r = await db.customSelect(
      "SELECT (SELECT count(*) FROM sync_outbox WHERE state = 'synced') + "
      "(SELECT count(*) FROM sync_ops WHERE state = 'synced') AS n",
      readsFrom: {db.syncOutbox, db.syncOps},
    ).getSingle();
    return r.read<int>('n');
  }

  /// Waiting items the computer refused, with its reason.
  Future<List<({String kind, String id, String error, int attempts})>> errors() async {
    final rows = await db.customSelect(
      "SELECT 'sale' AS k, sale_id AS id, last_error AS e, attempts AS a FROM sync_outbox "
      "WHERE state = 'pending' AND last_error IS NOT NULL "
      "UNION ALL SELECT kind, id, last_error, attempts FROM sync_ops "
      "WHERE state = 'pending' AND last_error IS NOT NULL",
      readsFrom: {db.syncOutbox, db.syncOps},
    ).get();
    return [
      for (final r in rows)
        (kind: r.read<String>('k'), id: r.read<String>('id'), error: r.read<String>('e'), attempts: r.read<int>('a'))
    ];
  }

  /// «Retry»: forgets the refusals so everything waiting is sent again
  /// (nothing is applied twice: the computer keeps one copy of each).
  Future<void> clearErrors() => db.transaction(() async {
        await db.customUpdate('UPDATE sync_outbox SET last_error = NULL WHERE state = \'pending\'',
            updates: {db.syncOutbox});
        await db.customUpdate('UPDATE sync_ops SET last_error = NULL WHERE state = \'pending\'',
            updates: {db.syncOps});
      });

  Future<bool> _linked() async => await db.readSetting(LinkKeys.token) != null;

  /// Gives a linked phone its own block of internal barcodes: the one the
  /// computer assigned when pairing ([assigned]), else one derived from
  /// this phone's id (older computers).
  Future<void> ensureBarcodeBlock({int? assigned}) async {
    if (assigned != null && assigned > 0 && assigned < 1000) {
      await db.writeSetting(barcodeBlockKey, '$assigned');
      return;
    }
    if (await db.readSetting(barcodeBlockKey) != null) return;
    final h = sha256.convert(utf8.encode(await deviceId())).toString();
    await db.writeSetting(barcodeBlockKey, '${100 + int.parse(h.substring(0, 6), radix: 16) % 900}');
  }

  /// Everything the computer needs to create or update the product.
  Future<Map<String, dynamic>> productPayload(String productId) async {
    final p = await (db.select(db.products)..where((x) => x.id.equals(productId))).getSingle();
    final codes = await (db.select(db.productBarcodes)
          ..where((b) => b.productId.equals(productId)))
        .get();
    final prices = await (db.select(db.productPrices)
          ..where((x) => x.productId.equals(productId)))
        .get();
    return {
      'product': p.toJson(),
      'barcodes': [
        for (final b in codes) {'code': b.code, 'isGenerated': b.isGenerated}
      ],
      'prices': {for (final x in prices) x.tier: x.priceCentimes},
    };
  }

  /// Called inside the product change's transaction: queues the product's
  /// new state for the computer when the phone is linked. A newer change
  /// of the same product replaces the one still waiting.
  Future<void> enqueueProductIfLinked(String productId) async {
    if (!await _linked()) return;
    final payload = await productPayload(productId);
    await (db.delete(db.syncOps)
          ..where((o) =>
              o.kind.equals(OpKinds.product) &
              o.productId.equals(productId) &
              o.state.equals('pending')))
        .go();
    await db.into(db.syncOps).insert(SyncOpsCompanion.insert(
          id: newId(),
          kind: OpKinds.product,
          productId: Value(productId),
          payload: jsonEncode(payload),
        ));
  }

  /// Called inside a stock change's transaction ([opId] is the count or
  /// adjustment id, also its movement's refId).
  Future<void> enqueueStockOpIfLinked(String kind, String opId, String productId) async {
    if (!await _linked()) return;
    final Map<String, dynamic> payload;
    if (kind == OpKinds.stockCount) {
      final c = await (db.select(db.stockCounts)..where((x) => x.id.equals(opId))).getSingle();
      final m = await (db.select(db.stockMovements)
            ..where((x) => x.refId.equals(opId) & x.kind.equals('count'))
            ..limit(1))
          .getSingleOrNull();
      payload = {'count': c.toJson(), if (m != null) 'movementId': m.id};
    } else if (kind == OpKinds.stockAdjust) {
      final m = await (db.select(db.stockMovements)
            ..where((x) => x.refId.equals(opId) & x.kind.equals('adjust')))
          .getSingle();
      payload = {'movement': m.toJson()};
    } else {
      throw ArgumentError.value(kind, 'kind');
    }
    await db.into(db.syncOps).insert(
        SyncOpsCompanion.insert(
            id: opId, kind: kind, productId: Value(productId), payload: jsonEncode(payload)),
        mode: InsertMode.insertOrIgnore);
  }

  /// Called inside a return's transaction: queues it for the computer.
  Future<void> enqueueReturnIfLinked(String returnId) async {
    if (!await _linked()) return;
    final r = await (db.select(db.saleReturns)..where((x) => x.id.equals(returnId))).getSingle();
    final lines = await (db.select(db.saleReturnLines)..where((x) => x.returnId.equals(returnId))).get();
    final moves = await (db.select(db.stockMovements)
          ..where((x) => x.refId.equals(returnId) & x.kind.equals('return')))
        .get();
    await db.into(db.syncOps).insert(
        SyncOpsCompanion.insert(
            id: returnId,
            kind: OpKinds.saleReturn,
            payload: jsonEncode({
              'return': r.toJson(),
              'lines': [for (final l in lines) l.toJson()],
              'movements': [for (final m in moves) m.toJson()],
            })),
        mode: InsertMode.insertOrIgnore);
  }

  /// Called inside a payment's transaction: queues it with its customer.
  Future<void> enqueuePaymentIfLinked(String paymentId) async {
    if (!await _linked()) return;
    final p = await (db.select(db.customerPayments)..where((x) => x.id.equals(paymentId))).getSingle();
    final c = await (db.select(db.customers)..where((x) => x.id.equals(p.customerId))).getSingle();
    await db.into(db.syncOps).insert(
        SyncOpsCompanion.insert(
            id: paymentId,
            kind: OpKinds.customerPayment,
            payload: jsonEncode({'payment': p.toJson(), 'customer': c.toJson()})),
        mode: InsertMode.insertOrIgnore);
  }

  /// Called inside an expense/income's transaction: queues it.
  Future<void> enqueueCashEntryIfLinked(String entryId) async {
    if (!await _linked()) return;
    final e = await (db.select(db.cashEntries)..where((x) => x.id.equals(entryId))).getSingle();
    await db.into(db.syncOps).insert(
        SyncOpsCompanion.insert(
            id: entryId, kind: OpKinds.cashEntry, payload: jsonEncode({'entry': e.toJson()})),
        mode: InsertMode.insertOrIgnore);
  }

  /// Pending changes of these kinds, oldest first.
  Future<List<Map<String, dynamic>>> pendingOpPayloads(List<String> kinds,
      {int limit = 50}) async {
    final rows = await (db.select(db.syncOps)
          ..where((o) => o.state.equals('pending') & o.kind.isIn(kinds))
          ..orderBy([(o) => OrderingTerm.asc(o.createdAt), (o) => OrderingTerm.asc(o.id)])
          ..limit(limit))
        .get();
    return [
      for (final o in rows) {'id': o.id, 'kind': o.kind, 'payload': jsonDecode(o.payload)}
    ];
  }

  Future<void> markOpsSynced(Iterable<String> ids) async {
    if (ids.isEmpty) return;
    await (db.update(db.syncOps)..where((o) => o.id.isIn(ids))).write(SyncOpsCompanion(
        state: const Value('synced'),
        lastError: const Value(null),
        syncedAt: Value(DateTime.now())));
  }

  Future<void> markOpRejected(String id, String error) => db.customUpdate(
        'UPDATE sync_ops SET attempts = attempts + 1, last_error = ? WHERE id = ?',
        variables: [Variable.withString(error), Variable.withString(id)],
        updates: {db.syncOps},
      );

  /// «Sync a period»: sends again every sale and change of [period] (the
  /// computer keeps one copy of each: ids are fixed) and copies the whole
  /// catalog and stock again. Returns how many were queued again.
  Future<int> requeuePeriod(Period period) => db.transaction(() async {
        final inPeriod = db.selectOnly(db.sales)
          ..addColumns([db.sales.id])
          ..where(db.sales.at.isBiggerOrEqualValue(period.from) &
              db.sales.at.isSmallerThanValue(period.to));
        final a = await (db.update(db.syncOutbox)
              ..where((o) => o.state.equals('synced') & o.saleId.isInQuery(inPeriod)))
            .write(const SyncOutboxCompanion(state: Value('pending'), syncedAt: Value(null)));
        final b = await (db.update(db.syncOps)
              ..where((o) =>
                  o.state.equals('synced') &
                  o.createdAt.isBiggerOrEqualValue(period.from) &
                  o.createdAt.isSmallerThanValue(period.to)))
            .write(const SyncOpsCompanion(state: Value('pending'), syncedAt: Value(null)));
        await db.writeSetting(LinkKeys.rev, '');
        return a + b;
      });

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

        // Products changed on this phone and not yet confirmed keep the
        // phone's version until the computer has it.
        final waiting = (await (db.selectOnly(db.syncOps)
                  ..addColumns([db.syncOps.productId])
                  ..where(db.syncOps.state.equals('pending') &
                      db.syncOps.kind.equals(OpKinds.product)))
                .map((r) => r.read(db.syncOps.productId))
                .get())
            .whereType<String>()
            .toSet();
        final products = rows('products').map(Product.fromJson).toList();
        final ids = [for (final p in products) p.id];
        final copied = [for (final id in ids) if (!waiting.contains(id)) id];
        for (final p in products) {
          if (waiting.contains(p.id)) continue;
          await db.into(db.products).insertOnConflictUpdate(p);
        }
        for (final s in rows('suppliers').map(Supplier.fromJson)) {
          await db.into(db.suppliers).insertOnConflictUpdate(s);
        }
        for (final c in rows('customers').map(Customer.fromJson)) {
          await db.into(db.customers).insertOnConflictUpdate(c);
        }
        final bal = snap['customerBalances'];
        if (bal is Map) {
          await CustomerService(db).applyHubBalances({
            for (final e in bal.entries)
              if (e.value is num) '${e.key}': (e.value as num).toInt(),
          });
        }
        for (final chunk in _chunks(copied)) {
          await (db.delete(db.productBarcodes)..where((b) => b.productId.isIn(chunk))).go();
          await (db.delete(db.productPrices)..where((b) => b.productId.isIn(chunk))).go();
        }
        for (final chunk in _chunks(ids)) {
          await (db.delete(db.supplierPrices)..where((b) => b.productId.isIn(chunk))).go();
        }
        for (final b in rows('barcodes').map(ProductBarcode.fromJson)) {
          if (waiting.contains(b.productId)) continue;
          await db.into(db.productBarcodes).insertOnConflictUpdate(b);
        }
        for (final p in rows('prices').map(ProductPrice.fromJson)) {
          if (waiting.contains(p.productId)) continue;
          await db.into(db.productPrices).insertOnConflictUpdate(p);
        }
        for (final p in rows('supplierPrices').map(SupplierPriceRow.fromJson)) {
          await db.into(db.supplierPrices).insertOnConflictUpdate(p);
        }

        // Stock: keep only this phone's own queued sales and stock changes,
        // then add one base row per product so the total matches the computer.
        final queued = db.selectOnly(db.syncOutbox)..addColumns([db.syncOutbox.saleId]);
        final queuedOps = db.selectOnly(db.syncOps)..addColumns([db.syncOps.id]);
        for (final chunk in _chunks(ids)) {
          await (db.delete(db.stockMovements)
                ..where((m) =>
                    m.productId.isIn(chunk) &
                    (m.refId.isNull() |
                        (m.refId.isNotInQuery(queued) & m.refId.isNotInQuery(queuedOps)))))
              .go();
        }
        // The computer's stock already contains what it confirmed.
        final confirmed = <String, int>{};
        final r = await db.customSelect(
          "SELECT m.product_id AS p, SUM(m.qty) AS q FROM stock_movements m "
          "WHERE (m.kind = 'sale' AND m.ref_id IN "
          "(SELECT sale_id FROM sync_outbox WHERE state = 'synced')) "
          "OR (m.kind IN ('adjust', 'count', 'return') AND m.ref_id IN "
          "(SELECT id FROM sync_ops WHERE state = 'synced')) "
          "GROUP BY m.product_id",
          readsFrom: {db.stockMovements, db.syncOutbox, db.syncOps},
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
  ///
  /// [clockOffset] = computer clock − phone clock: the stock movements get
  /// the computer's time, so they are put in the right order with counts
  /// typed on the computer even when the phone's clock is wrong (the
  /// invoice keeps the time printed on the phone).
  Future<String> applySale(Map<String, dynamic> payload, String fromDevice,
          {Duration clockOffset = Duration.zero}) =>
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

        for (final m in moves) {
          if (m.qty >= 0 || m.kind != 'sale' || m.refId != sale.id) {
            throw SyncRejected('bad_movement');
          }
          await _insertOut(
              m.copyWith(at: await _phoneTime(m, fromDevice, clockOffset)), fromDevice);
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

  /// Stock out sent by a phone (sale, manual out, count): the phone has no
  /// batches, so the movement gets the computer's batches in FEFO order
  /// (it already happened, so expired batches are used last instead of
  /// refusing). The first part keeps the phone's id, extra parts get ids
  /// derived from it.
  Future<void> _insertOut(StockMovement m, String fromDevice) async {
    var left = -m.qty;
    final today = DateTime.now();
    final batches = (await SaleService(db).batchStock(m.productId))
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

  /// Applies one product or stock change sent by a phone, all or nothing.
  /// The same change sent again returns `duplicate` without writing.
  Future<String> applyOp(Map<String, dynamic> op, String fromDevice,
          {Duration clockOffset = Duration.zero}) =>
      db.transaction(() async {
        final id = '${op['id'] ?? ''}';
        final kind = '${op['kind'] ?? ''}';
        final payload = op['payload'];
        if (id.isEmpty || payload is! Map) throw SyncRejected('bad_op');
        final body = payload.cast<String, dynamic>();
        final done = await (db.select(db.appliedOps)..where((o) => o.id.equals(id)))
            .getSingleOrNull();
        if (done != null) return 'duplicate';
        switch (kind) {
          case OpKinds.product:
            await _applyProduct(body, fromDevice);
          case OpKinds.stockAdjust:
            await _applyAdjust(id, body, fromDevice, clockOffset);
          case OpKinds.stockCount:
            await _applyCount(id, body, fromDevice, clockOffset);
          case OpKinds.saleReturn:
            await _applyReturn(id, body, fromDevice, clockOffset);
          case OpKinds.customerPayment:
            final raw = body['payment'], rawC = body['customer'];
            if (raw is! Map || rawC is! Map) throw SyncRejected('bad_payment');
            final p = CustomerPayment.fromJson(raw.cast<String, dynamic>());
            if (p.id != id || p.amountCentimes <= 0) throw SyncRejected('bad_payment');
            await db.into(db.customers).insert(
                Customer.fromJson(rawC.cast<String, dynamic>()).copyWith(deviceId: fromDevice),
                mode: InsertMode.insertOrIgnore);
            await db.into(db.customerPayments)
                .insert(p.copyWith(deviceId: fromDevice, at: p.at.add(clockOffset)));
          case OpKinds.cashEntry:
            final raw = body['entry'];
            if (raw is! Map) throw SyncRejected('bad_entry');
            final e = CashEntry.fromJson(raw.cast<String, dynamic>());
            if (e.id != id || e.amountCentimes <= 0 || !const ['expense', 'income'].contains(e.kind)) {
              throw SyncRejected('bad_entry');
            }
            await db.into(db.cashEntries).insert(e.copyWith(
                deviceId: fromDevice, at: e.at.add(clockOffset), sessionId: const Value(null)));
          default:
            throw SyncRejected('unknown_op');
        }
        await db.into(db.appliedOps)
            .insert(AppliedOpsCompanion.insert(id: id, deviceId: fromDevice, kind: kind));
        return 'saved';
      });

  Future<void> _knownProduct(String productId) async {
    final p = await (db.select(db.products)..where((x) => x.id.equals(productId)))
        .getSingleOrNull();
    if (p == null) throw SyncRejected('unknown_product');
  }

  Future<void> _applyProduct(Map<String, dynamic> body, String fromDevice) async {
    final raw = body['product'];
    if (raw is! Map) throw SyncRejected('bad_product');
    final p = Product.fromJson(raw.cast<String, dynamic>());
    if (p.nameAr.trim().isEmpty) throw SyncRejected('bad_product');
    final codes = <String, bool>{
      for (final b in (body['barcodes'] as List? ?? const []))
        if (normalizeBarcode('${(b as Map)['code']}').isNotEmpty)
          normalizeBarcode('${b['code']}'): b['isGenerated'] == true,
    };
    if (codes.isNotEmpty) {
      final taken = await (db.select(db.productBarcodes)
            ..where((b) => b.code.isIn(codes.keys) & b.productId.equals(p.id).not()))
          .get();
      if (taken.isNotEmpty) throw SyncRejected('duplicate_barcode');
    }
    final fields = ProductsCompanion(
      nameAr: Value(p.nameAr),
      nameFr: Value(p.nameFr),
      unit: Value(p.unit),
      minStock: Value(p.minStock),
      marginPercent: Value(p.marginPercent),
      tracksExpiry: Value(p.tracksExpiry),
      expiryAlertDays: Value(p.expiryAlertDays),
      archived: Value(p.archived),
      reference: Value(p.reference),
      category: Value(p.category),
      updatedAt: Value(DateTime.now()),
    );
    final n = await (db.update(db.products)..where((x) => x.id.equals(p.id))).write(fields);
    if (n == 0) {
      await db.into(db.products).insert(fields.copyWith(
          id: Value(p.id), createdAt: Value(p.createdAt), deviceId: Value(fromDevice)));
    }
    // Barcodes typed on the phone replace the old ones; generated ones stay.
    await (db.delete(db.productBarcodes)
          ..where((b) =>
              b.productId.equals(p.id) &
              b.isGenerated.equals(false) &
              b.code.isIn(codes.keys).not()))
        .go();
    for (final e in codes.entries) {
      await db.into(db.productBarcodes).insert(
          ProductBarcodesCompanion.insert(
              code: e.key, productId: p.id, isGenerated: Value(e.value), deviceId: Value(fromDevice)),
          mode: InsertMode.insertOrIgnore);
    }
    final prices = (body['prices'] as Map? ?? const {}).cast<String, dynamic>();
    await (db.delete(db.productPrices)..where((x) => x.productId.equals(p.id))).go();
    for (final e in prices.entries) {
      if (!PriceTier.values.any((t) => t.name == e.key) || e.value is! num) continue;
      await db.into(db.productPrices).insert(ProductPricesCompanion.insert(
          productId: p.id, tier: e.key, priceCentimes: (e.value as num).toInt()));
    }
  }

  Future<void> _applyAdjust(
      String opId, Map<String, dynamic> body, String fromDevice, Duration clockOffset) async {
    final raw = body['movement'];
    if (raw is! Map) throw SyncRejected('bad_movement');
    final m = StockMovement.fromJson(raw.cast<String, dynamic>());
    if (m.qty == 0 || m.kind != 'adjust' || m.refId != opId) {
      throw SyncRejected('bad_movement');
    }
    await _knownProduct(m.productId);
    final clean = m.copyWith(
        batchId: const Value(null), at: await _phoneTime(m, fromDevice, clockOffset));
    if (m.qty < 0) {
      await _insertOut(clean, fromDevice);
    } else {
      await db.into(db.stockMovements).insert(clean.copyWith(deviceId: fromDevice));
    }
    await (db.update(db.products)..where((x) => x.id.equals(m.productId)))
        .write(ProductsCompanion(updatedAt: Value(DateTime.now())));
  }

  /// A count made on a phone: the shelf had `countedQty` at the count's
  /// time (converted to the computer's clock). The correction is computed
  /// against the computer's stock at that moment: this phone's own sales
  /// were sent before it; other phones are waited for (draft).
  Future<void> _applyCount(String opId, Map<String, dynamic> body, String fromDevice,
      Duration clockOffset) async {
    final raw = body['count'];
    if (raw is! Map) throw SyncRejected('bad_count');
    final c = StockCount.fromJson(raw.cast<String, dynamic>());
    if (c.id != opId || c.countedQty < 0) throw SyncRejected('bad_count');
    await _knownProduct(c.productId);
    await InventoryService(db).submitCount(
      id: c.id,
      productId: c.productId,
      countedQty: c.countedQty,
      at: c.at.add(clockOffset),
      note: c.note,
      deviceId: fromDevice,
      fromDevice: fromDevice,
      movementId: body['movementId'] as String?,
    );
  }

  static DateTime _notAfterNow(DateTime t) {
    final now = DateTime.now();
    return t.isAfter(now) ? now : t;
  }

  /// When a phone movement happened, on the computer's clock. If the
  /// phone's clock was changed while it was cut off, the movement may have
  /// been recorded with the old clock or the new one: both times are kept
  /// as a range (never later than now: it has just arrived), and the
  /// movement gets a time inside it.
  Future<DateTime> _phoneTime(StockMovement m, String deviceId, Duration offset) async {
    final current = m.at.add(offset);
    final d = await (db.select(db.pairedDevices)..where((x) => x.id.equals(deviceId)))
        .getSingleOrNull();
    final prev = d?.clockPrevOffsetMs;
    if (prev == null || m.refId == null) return current;
    final a = _notAfterNow(current), b = _notAfterNow(m.at.add(Duration(milliseconds: prev)));
    final lo = a.isBefore(b) ? a : b, hi = a.isBefore(b) ? b : a;
    await db.into(db.movementTimeRanges).insertOnConflictUpdate(MovementTimeRangesCompanion.insert(
        refId: m.refId!, productId: m.productId, deviceId: deviceId, earliest: lo, latest: hi));
    return a;
  }

  /// Goods brought back on a phone's invoice: the invoice must already be on
  /// the computer (sales are sent before returns); never more than is left.
  Future<void> _applyReturn(String opId, Map<String, dynamic> body, String fromDevice,
      Duration clockOffset) async {
    final raw = body['return'];
    if (raw is! Map) throw SyncRejected('bad_return');
    final r = SaleReturn.fromJson(raw.cast<String, dynamic>());
    if (r.id != opId) throw SyncRejected('bad_return');
    final sale = await (db.select(db.sales)..where((x) => x.id.equals(r.saleId))).getSingleOrNull();
    if (sale == null) throw SyncRejected('unknown_sale');
    final qty = <String, int>{};
    for (final l in (body['lines'] as List? ?? const [])) {
      final line = SaleReturnLine.fromJson((l as Map).cast<String, dynamic>());
      if (line.returnId != r.id || line.qty <= 0) throw SyncRejected('bad_return');
      qty[line.productId] = (qty[line.productId] ?? 0) + line.qty;
    }
    final movementIds = <String, String>{};
    for (final m in (body['movements'] as List? ?? const [])) {
      final mv = StockMovement.fromJson((m as Map).cast<String, dynamic>());
      if (mv.kind != 'return' || mv.refId != r.id) throw SyncRejected('bad_movement');
      movementIds[mv.productId] = mv.id;
    }
    for (final p in qty.keys) {
      await _knownProduct(p);
    }
    try {
      await SaleService(db).applyReturn(
        returnId: r.id,
        saleId: r.saleId,
        qtyByProduct: qty,
        cancelAll: r.cancelsSale,
        at: r.at.add(clockOffset),
        note: r.note,
        deviceId: fromDevice,
        movementIds: movementIds,
      );
    } on ReturnTooLargeException {
      throw SyncRejected('return_too_large');
    } on SaleCancelledException {
      throw SyncRejected('sale_cancelled');
    } on ArgumentError {
      throw SyncRejected('bad_return');
    }
  }

  /// A phone said it has sent everything it recorded up to [checkedAt]
  /// (its clock): count drafts waiting for it may be approved now.
  Future<int> phoneComplete(String deviceId, DateTime checkedAt, Duration clockOffset) async {
    final until = checkedAt.add(clockOffset);
    final d = await (db.select(db.pairedDevices)..where((x) => x.id.equals(deviceId)))
        .getSingleOrNull();
    if (d == null) return 0;
    if (d.completeUntil == null || d.completeUntil!.isBefore(until)) {
      await (db.update(db.pairedDevices)..where((x) => x.id.equals(deviceId)))
          .write(PairedDevicesCompanion(completeUntil: Value(until)));
    }
    // Everything recorded before the clock change has arrived.
    if (d.clockPrevOffsetMs != null) {
      await (db.update(db.pairedDevices)..where((x) => x.id.equals(deviceId)))
          .write(const PairedDevicesCompanion(clockPrevOffsetMs: Value(null)));
    }
    return InventoryService(db).settleDrafts();
  }

  /// Changes whenever anything the phone copies changes.
  Future<String> revision() async {
    String part(String t) => "(SELECT count(*) || ':' || coalesce(max(updated_at), 0) FROM $t)";
    final row = await db.customSelect(
      "SELECT ${part('products')} || '|' || ${part('product_barcodes')} || '|' || "
      "${part('product_prices')} || '|' || ${part('suppliers')} || '|' || "
      "${part('supplier_prices')} || '|' || ${part('customers')} || '|' || "
      "(SELECT count(*) || ':' || coalesce(max(rowid), 0) || ':' || coalesce(sum(qty), 0) FROM stock_movements) || '|' || "
      "(SELECT count(*) || ':' || coalesce(sum(amount_centimes), 0) FROM customer_payments) || '|' || "
      "(SELECT count(*) || ':' || coalesce(sum(debt_centimes), 0) FROM sales WHERE cancelled_at IS NULL) AS rev",
      readsFrom: {
        db.products,
        db.productBarcodes,
        db.productPrices,
        db.suppliers,
        db.supplierPrices,
        db.customers,
        db.stockMovements,
        db.customerPayments,
        db.sales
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
          'customerBalances': await CustomerService(db).balancesForPhones(),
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

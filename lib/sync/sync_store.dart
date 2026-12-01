import 'dart:convert';

import 'package:drift/drift.dart';

import '../data/database.dart';
import '../domain/periods.dart';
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

/// The computer refused a sale; the phone keeps it and shows why.
class SyncRejected implements Exception {
  SyncRejected(this.code);
  final String code;
  @override
  String toString() => 'SyncRejected($code)';
}

/// The same field changed on the phone and on the computer while they were
/// apart: the owner picks the version to keep.
class OpConflict {
  const OpConflict({
    required this.opId,
    required this.productId,
    required this.productName,
    required this.fields,
  });
  final String opId;
  final String? productId;
  final String productName;

  /// Field (nameAr, nameFr, barcodes) → value on each device.
  final Map<String, ({Object? phone, Object? computer})> fields;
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

  /// Sales and changes saved on this phone and not yet confirmed.
  Future<int> pendingCount() async {
    final c = db.syncOutbox.saleId.count();
    final q = db.selectOnly(db.syncOutbox)
      ..addColumns([c])
      ..where(db.syncOutbox.state.equals('pending'));
    final o = db.syncOps.id.count();
    final qo = db.selectOnly(db.syncOps)
      ..addColumns([o])
      ..where(db.syncOps.state.isIn(const ['pending', 'conflict']));
    return ((await q.getSingle()).read(c) ?? 0) + ((await qo.getSingle()).read(o) ?? 0);
  }

  /// Last refusal reason among pending sales and changes, if any.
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

  /// Pending sales with all their rows, ids included, oldest first.
  Future<List<Map<String, dynamic>>> pendingSalePayloads({int limit = 20}) async {
    final entries = await (db.select(db.syncOutbox)
          ..where((o) => o.state.equals('pending'))
          ..orderBy([(o) => OrderingTerm.asc(o.createdAt)])
          ..limit(limit))
        .get();
    final out = <Map<String, dynamic>>[];
    for (final e in entries) {
      out.addAll(await _salePayload(e.saleId));
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> _salePayload(String saleId) async {
    final sale =
        await (db.select(db.sales)..where((s) => s.id.equals(saleId))).getSingleOrNull();
    if (sale == null) return const [];
    final lines =
        await (db.select(db.saleLines)..where((l) => l.saleId.equals(saleId))).get();
    final moves = await (db.select(db.stockMovements)
          ..where((m) => m.refId.equals(saleId) & m.kind.equals('sale')))
        .get();
    final customer = sale.customerId == null
        ? null
        : await (db.select(db.customers)..where((c) => c.id.equals(sale.customerId!)))
            .getSingleOrNull();
    return [
      {
        'sale': sale.toJson(),
        'lines': [for (final l in lines) l.toJson()],
        'movements': [for (final m in moves) m.toJson()],
        if (customer != null) 'customer': customer.toJson(),
      }
    ];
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

  // ------------------------------------------------- phone: changes queue

  /// Called inside the change's transaction: queues it when the phone is
  /// linked to a computer. [id] is the change's fixed id.
  Future<void> enqueueOpIfLinked(String id, String kind, String? productId,
      Map<String, dynamic> payload, DateTime at) async {
    if (await db.readSetting(LinkKeys.token) == null) return;
    final seq = await db
        .customSelect('SELECT COALESCE(MAX(seq), 0) + 1 AS n FROM sync_ops',
            readsFrom: {db.syncOps})
        .getSingle();
    await db.into(db.syncOps).insert(
        SyncOpsCompanion.insert(
          id: id,
          seq: seq.read<int>('n'),
          kind: kind,
          productId: Value(productId),
          payload: jsonEncode(payload),
          at: at,
        ),
        mode: InsertMode.insertOrIgnore);
  }

  /// Changes waiting to be sent, oldest first.
  Future<List<SyncOp>> pendingOps({int? limit}) {
    final q = db.select(db.syncOps)
      ..where((o) => o.state.equals('pending'))
      ..orderBy([(o) => OrderingTerm.asc(o.seq)]);
    if (limit != null) q.limit(limit);
    return q.get();
  }

  /// Products with a change not yet confirmed by the computer.
  Future<Set<String>> pendingProductIds() async {
    final rows = await (db.selectOnly(db.syncOps, distinct: true)
          ..addColumns([db.syncOps.productId])
          ..where(db.syncOps.state.isIn(const ['pending', 'conflict']) &
              db.syncOps.productId.isNotNull()))
        .get();
    return {for (final r in rows) r.read(db.syncOps.productId)!};
  }

  Map<String, dynamic> opToWire(SyncOp o) => {
        'id': o.id,
        'kind': o.kind,
        'payload': jsonDecode(o.payload),
        if (o.force) 'force': true,
      };

  /// Applies the computer's answer to one change.
  Future<void> recordOpResult(Map<String, dynamic> r) async {
    final id = '${r['opId']}';
    final status = r['status'];
    if (status == 'saved' || status == 'duplicate') {
      await (db.update(db.syncOps)..where((o) => o.id.equals(id))).write(SyncOpsCompanion(
          state: const Value('synced'),
          lastError: const Value(null),
          syncedAt: Value(DateTime.now())));
    } else if (status == 'conflict') {
      await (db.update(db.syncOps)..where((o) => o.id.equals(id))).write(SyncOpsCompanion(
          state: const Value('conflict'),
          lastError: Value(jsonEncode(r['conflict'] ?? const {}))));
    } else {
      await db.customUpdate(
        'UPDATE sync_ops SET attempts = attempts + 1, last_error = ? WHERE id = ?',
        variables: [Variable.withString('${r['error'] ?? 'rejected'}'), Variable.withString(id)],
        updates: {db.syncOps},
      );
    }
  }

  /// Changes the computer refused because the same field was changed there
  /// too, oldest first. The owner chooses which version to keep.
  Future<List<OpConflict>> conflicts() async {
    final rows = await (db.select(db.syncOps)
          ..where((o) => o.state.equals('conflict'))
          ..orderBy([(o) => OrderingTerm.asc(o.seq)]))
        .get();
    final out = <OpConflict>[];
    for (final o in rows) {
      final p = o.productId == null
          ? null
          : await (db.select(db.products)..where((x) => x.id.equals(o.productId!)))
              .getSingleOrNull();
      final detail = (jsonDecode(o.lastError ?? '{}') as Map).cast<String, dynamic>();
      out.add(OpConflict(
        opId: o.id,
        productId: o.productId,
        productName: p?.nameAr ?? '',
        fields: {
          for (final e in detail.entries)
            e.key: (
              phone: (e.value as Map)['phone'],
              computer: (e.value as Map)['computer'],
            ),
        },
      ));
    }
    return out;
  }

  /// [keepPhone]: send the phone's values over the computer's. Otherwise
  /// the phone's change is dropped and the computer's values come back
  /// with the next copy.
  Future<void> resolveConflict(String opId, {required bool keepPhone}) =>
      db.transaction(() async {
        final o = await (db.select(db.syncOps)..where((x) => x.id.equals(opId)))
            .getSingleOrNull();
        if (o == null || o.state != 'conflict') return;
        await (db.update(db.syncOps)..where((x) => x.id.equals(opId))).write(SyncOpsCompanion(
            state: Value(keepPhone ? 'pending' : 'dropped'),
            force: Value(keepPhone),
            lastError: const Value(null)));
        // Later changes of the same product are checked again.
        if (o.productId != null) {
          await (db.update(db.syncOps)
                ..where((x) =>
                    x.productId.equals(o.productId!) &
                    x.state.equals('conflict') &
                    x.seq.isBiggerThanValue(o.seq)))
              .write(const SyncOpsCompanion(state: Value('pending'), lastError: Value(null)));
        }
        // Ask for a full copy from the computer.
        await db.writeSetting(LinkKeys.rev, '');
      });

  /// Waiting sales and changes made in [period] (Algiers time), for the
  /// «مزامنة فترة» preview.
  Future<int> pendingInPeriod(Period period) async {
    final ops = await (db.select(db.syncOps)
          ..where((o) =>
              o.state.equals('pending') &
              o.at.isBiggerOrEqualValue(period.start) &
              o.at.isSmallerThanValue(period.end)))
        .get();
    final sales = await _pendingSalesIn(period);
    return ops.length + sales.length;
  }

  Future<List<String>> _pendingSalesIn(Period period, {bool withConfirmed = false}) async {
    final q = db.select(db.syncOutbox).join([
      innerJoin(db.sales, db.sales.id.equalsExp(db.syncOutbox.saleId)),
    ])
      ..where(db.syncOutbox.state.isIn(withConfirmed ? const ['pending', 'synced'] : const ['pending']) &
          db.sales.at.isBiggerOrEqualValue(period.start) &
          db.sales.at.isSmallerThanValue(period.end))
      ..orderBy([OrderingTerm.asc(db.syncOutbox.createdAt)]);
    return [for (final r in await q.get()) r.readTable(db.syncOutbox).saleId];
  }

  /// What «مزامنة فترة» sends: every sale and change of [period], already
  /// confirmed ones included (the computer recognises them by their id and
  /// changes nothing), plus the changes they need first (a product created
  /// on the phone before a move or a sale of it, even outside the period).
  Future<({List<SyncOp> ops, List<String> saleIds})> selectionForPeriod(Period period) async {
    final all = await (db.select(db.syncOps)
          ..where((o) => o.state.isIn(const ['pending', 'synced']))
          ..orderBy([(o) => OrderingTerm.asc(o.seq)]))
        .get();
    final inside = all.where((o) => period.contains(o.at)).toList();
    final saleIds = await _pendingSalesIn(period, withConfirmed: true);
    final needed = <String>{
      for (final o in inside)
        if (o.productId != null) o.productId!,
    };
    if (saleIds.isNotEmpty) {
      final lines = await (db.select(db.saleLines)..where((l) => l.saleId.isIn(saleIds))).get();
      needed.addAll(lines.map((l) => l.productId));
    }
    for (final o in inside.where((o) => o.kind == OpKind.countCommit)) {
      final p = (jsonDecode(o.payload) as Map)['lines'] as List? ?? const [];
      needed.addAll(p.map((l) => '${(l as Map)['productId']}'));
    }
    final chosen = {for (final o in inside) o.id};
    for (final o in all) {
      if (o.kind == OpKind.productCreate && needed.contains(o.productId)) chosen.add(o.id);
    }
    return (ops: [for (final o in all) if (chosen.contains(o.id)) o], saleIds: saleIds);
  }

  /// Payloads of these sales (same format as [pendingSalePayloads]).
  Future<List<Map<String, dynamic>>> salePayloads(List<String> saleIds) async {
    final out = <Map<String, dynamic>>[];
    for (final id in saleIds) {
      out.addAll(await _salePayload(id));
    }
    return out;
  }

  /// After a copy from the computer: the phone's own changes not yet
  /// confirmed are put back on top of it.
  Future<void> _reapplyPendingOps() async {
    final ops = await (db.select(db.syncOps)
          ..where((o) => o.state.isIn(const ['pending', 'conflict']))
          ..orderBy([(o) => OrderingTerm.asc(o.seq)]))
        .get();
    for (final o in ops) {
      final p = (jsonDecode(o.payload) as Map).cast<String, dynamic>();
      if (o.kind == OpKind.productArchive) {
        await (db.update(db.products)..where((x) => x.id.equals('${p['productId']}')))
            .write(ProductsCompanion(archived: Value(p['archived'] == true)));
      } else if (o.kind == OpKind.productUpdate) {
        final id = '${p['productId']}';
        final f = (p['fields'] as Map).cast<String, dynamic>();
        if (f['nameAr'] != null) {
          await (db.update(db.products)..where((x) => x.id.equals(id)))
              .write(ProductsCompanion(nameAr: Value('${(f['nameAr'] as Map)['value']}')));
        }
        if (f['nameFr'] != null) {
          await (db.update(db.products)..where((x) => x.id.equals(id)))
              .write(ProductsCompanion(nameFr: Value((f['nameFr'] as Map)['value'] as String?)));
        }
        if (f['barcodes'] != null) {
          final want = [for (final c in (f['barcodes'] as Map)['value'] as List) '$c'];
          await (db.delete(db.productBarcodes)
                ..where((b) => b.productId.equals(id) | b.code.isIn(want)))
              .go();
          for (final c in want) {
            await db.into(db.productBarcodes).insert(
                ProductBarcodesCompanion.insert(code: c, productId: id),
                mode: InsertMode.insertOrIgnore);
          }
        }
      }
    }
  }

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
        // Movements of the phone's own changes (units in/out, counts) are
        // kept the same way: their ref is the change's id (the count's id).
        final queued = db.selectOnly(db.syncOutbox)..addColumns([db.syncOutbox.saleId]);
        final ownOps = db.selectOnly(db.syncOps)
          ..addColumns([db.syncOps.id])
          ..where(db.syncOps.state.isNotIn(const ['dropped']));
        for (final chunk in _chunks(ids)) {
          await (db.delete(db.stockMovements)
                ..where((m) =>
                    m.productId.isIn(chunk) &
                    (m.refId.isNull() |
                        (m.refId.isNotInQuery(queued) & m.refId.isNotInQuery(ownOps)))))
              .go();
        }
        final confirmed = <String, int>{};
        final r = await db.customSelect(
          "SELECT p, SUM(q) AS q FROM ("
          "SELECT m.product_id AS p, m.qty AS q FROM stock_movements m "
          "JOIN sync_outbox o ON o.sale_id = m.ref_id "
          "WHERE m.kind = 'sale' AND o.state = 'synced' "
          "UNION ALL "
          "SELECT m.product_id AS p, m.qty AS q FROM stock_movements m "
          "JOIN sync_ops o ON o.id = m.ref_id "
          "WHERE m.kind <> 'sale' AND o.state = 'synced'"
          ") GROUP BY p",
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
        await _reapplyPendingOps();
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

  /// Applies one change sent by a phone, all or nothing. Each change has a
  /// fixed id: the same change sent again returns `duplicate` and writes
  /// nothing. Returns `{opId, status[, error | conflict]}`.
  Future<Map<String, dynamic>> applyOp(Map<String, dynamic> op, String fromDevice) async {
    final id = '${op['id'] ?? ''}';
    final kind = '${op['kind'] ?? ''}';
    if (id.isEmpty) return {'opId': id, 'status': 'rejected', 'error': 'bad_op'};
    try {
      return await db.transaction(() async {
        final seen = await (db.select(db.appliedOps)..where((a) => a.opId.equals(id)))
            .getSingleOrNull();
        if (seen != null) return {'opId': id, 'status': 'duplicate'};
        final p = ((op['payload'] as Map?) ?? const {}).cast<String, dynamic>();
        final force = op['force'] == true;
        final conflict = switch (kind) {
          OpKind.productCreate => await _opCreate(p, fromDevice),
          OpKind.productUpdate => await _opUpdate(p, force),
          OpKind.productArchive => await _opArchive(p),
          OpKind.stockMove => await _opMove(p, fromDevice),
          OpKind.countCommit => await _opCount(p, fromDevice),
          _ => throw SyncRejected('unknown_kind'),
        };
        if (conflict != null) return {'opId': id, 'status': 'conflict', 'conflict': conflict};
        await db.into(db.appliedOps).insert(
            AppliedOpsCompanion.insert(opId: id, deviceId: fromDevice, kind: kind));
        return {'opId': id, 'status': 'saved'};
      });
    } on SyncRejected catch (e) {
      return {'opId': id, 'status': 'rejected', 'error': e.code};
    } on FormatException {
      return {'opId': id, 'status': 'rejected', 'error': 'bad_op'};
    } on TypeError {
      return {'opId': id, 'status': 'rejected', 'error': 'bad_op'};
    }
  }

  Future<Product> _product(String id) async {
    final p = await (db.select(db.products)..where((x) => x.id.equals(id))).getSingleOrNull();
    if (p == null) throw SyncRejected('unknown_product');
    return p;
  }

  Future<void> _attachCodes(String productId, List<String> codes) async {
    if (codes.isEmpty) return;
    final taken = await (db.select(db.productBarcodes)
          ..where((b) => b.code.isIn(codes) & b.productId.equals(productId).not()))
        .get();
    if (taken.isNotEmpty) throw SyncRejected('barcode_taken');
    for (final c in codes) {
      await db.into(db.productBarcodes).insert(
          ProductBarcodesCompanion.insert(code: c, productId: productId),
          mode: InsertMode.insertOrIgnore);
    }
  }

  Future<List<String>> _codes(String productId) async {
    final codes = await (db.select(db.productBarcodes)
          ..where((b) => b.productId.equals(productId)))
        .map((b) => b.code)
        .get();
    return codes..sort();
  }

  Future<Map<String, dynamic>?> _opCreate(Map<String, dynamic> p, String from) async {
    final product = Product.fromJson((p['product'] as Map).cast<String, dynamic>());
    final exists = await (db.select(db.products)..where((x) => x.id.equals(product.id)))
        .getSingleOrNull();
    if (exists != null) return null;
    await db.into(db.products).insert(product.copyWith(deviceId: from));
    await _attachCodes(product.id, [for (final c in p['barcodes'] as List? ?? const []) '$c']);
    for (final r in p['prices'] as List? ?? const []) {
      final price = ProductPrice.fromJson((r as Map).cast<String, dynamic>());
      if (price.productId != product.id) throw SyncRejected('bad_op');
      await db.into(db.productPrices).insertOnConflictUpdate(price.copyWith(deviceId: from));
    }
    return null;
  }

  /// Each field carries the value the phone replaced (`base`): when the
  /// computer's value is neither that nor the new one, both devices changed
  /// it and nothing is written until the owner chooses ([force]).
  Future<Map<String, dynamic>?> _opUpdate(Map<String, dynamic> p, bool force) async {
    final id = '${p['productId']}';
    final product = await _product(id);
    final fields = ((p['fields'] as Map?) ?? const {}).cast<String, dynamic>();
    final codes = await _codes(id);
    Object? current(String f) => switch (f) {
          'nameAr' => product.nameAr,
          'nameFr' => product.nameFr,
          'barcodes' => codes,
          _ => throw SyncRejected('bad_op'),
        };
    bool same(Object? a, Object? b) => a is List && b is List
        ? ([for (final x in a) '$x']..sort()).join('\n') ==
            ([for (final x in b) '$x']..sort()).join('\n')
        : a == b;

    final conflict = <String, dynamic>{};
    final apply = <String, Object?>{};
    for (final e in fields.entries) {
      final f = (e.value as Map).cast<String, dynamic>();
      final cur = current(e.key);
      if (same(cur, f['value'])) continue;
      if (force || same(cur, f['base'])) {
        apply[e.key] = f['value'];
      } else {
        conflict[e.key] = {'phone': f['value'], 'computer': cur};
      }
    }
    if (conflict.isNotEmpty) return conflict;
    if (apply.containsKey('nameAr') || apply.containsKey('nameFr')) {
      await (db.update(db.products)..where((x) => x.id.equals(id))).write(ProductsCompanion(
        nameAr: apply.containsKey('nameAr') ? Value('${apply['nameAr']}') : const Value.absent(),
        nameFr: apply.containsKey('nameFr')
            ? Value(apply['nameFr'] as String?)
            : const Value.absent(),
        updatedAt: Value(DateTime.now()),
      ));
    }
    if (apply.containsKey('barcodes')) {
      final want = [for (final c in apply['barcodes'] as List) '$c'];
      await (db.delete(db.productBarcodes)
            ..where((b) => b.productId.equals(id) & b.code.isNotIn(want)))
          .go();
      await _attachCodes(id, want.where((c) => !codes.contains(c)).toList());
      await (db.update(db.products)..where((x) => x.id.equals(id)))
          .write(ProductsCompanion(updatedAt: Value(DateTime.now())));
    }
    return null;
  }

  Future<Map<String, dynamic>?> _opArchive(Map<String, dynamic> p) async {
    final id = '${p['productId']}';
    await _product(id);
    await (db.update(db.products)..where((x) => x.id.equals(id))).write(ProductsCompanion(
        archived: Value(p['archived'] == true), updatedAt: Value(DateTime.now())));
    return null;
  }

  Future<void> _insertMove(StockMovement m, String from) async {
    await _product(m.productId);
    if (m.qty == 0) throw SyncRejected('bad_movement');
    if (!const ['manual_in', 'manual_out', 'count'].contains(m.kind)) {
      throw SyncRejected('bad_movement');
    }
    await db.into(db.stockMovements).insert(m.copyWith(deviceId: from, batchId: const Value(null)),
        mode: InsertMode.insertOrIgnore);
  }

  Future<Map<String, dynamic>?> _opMove(Map<String, dynamic> p, String from) async {
    await _insertMove(
        StockMovement.fromJson((p['movement'] as Map).cast<String, dynamic>()), from);
    return null;
  }

  Future<Map<String, dynamic>?> _opCount(Map<String, dynamic> p, String from) async {
    final count = InventoryCount.fromJson((p['count'] as Map).cast<String, dynamic>());
    await db.into(db.inventoryCounts).insertOnConflictUpdate(count.copyWith(deviceId: from));
    for (final l in p['lines'] as List? ?? const []) {
      final line = InventoryCountLine.fromJson((l as Map).cast<String, dynamic>());
      if (line.countId != count.id) throw SyncRejected('bad_op');
      await _product(line.productId);
      await db.into(db.inventoryCountLines).insertOnConflictUpdate(line.copyWith(deviceId: from));
    }
    for (final m in p['movements'] as List? ?? const []) {
      final move = StockMovement.fromJson((m as Map).cast<String, dynamic>());
      if (move.refId != count.id || move.kind != 'count') throw SyncRejected('bad_movement');
      await _insertMove(move, from);
    }
    return null;
  }

  /// Period stock report, computed on the computer (the phone only keeps
  /// the current stock, not its history).
  Future<List<Map<String, dynamic>>> stockReport(Period period) async => [
        for (final r in await InventoryService(db).periodReport(period)) r.toJson(),
      ];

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

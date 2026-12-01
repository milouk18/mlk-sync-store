import 'package:drift/drift.dart';

import '../data/database.dart';

/// One invoice in the list, with where it was made.
class InvoiceSummary {
  const InvoiceSummary({
    required this.id,
    required this.at,
    required this.totalCentimes,
    required this.method,
    required this.itemCount,
    required this.deviceId,
    this.deviceName,
    this.syncState,
  });

  final String id;
  final DateTime at;
  final int totalCentimes;
  final String method;

  /// Total quantity sold in the invoice.
  final int itemCount;

  /// `local` = made on this device.
  final String deviceId;

  /// Name of the paired phone that sent it (computer side).
  final String? deviceName;

  /// Phone side: `pending` until the computer confirmed it, then `synced`.
  /// Null for invoices that are not sent to a computer.
  final String? syncState;

  bool get fromThisDevice => deviceId == 'local';
}

class InvoiceLine {
  const InvoiceLine(this.productName, this.qty, this.unitPriceCentimes);
  final String productName;
  final int qty;
  final int unitPriceCentimes;
}

/// Sales history, newest first. Live: a sale arriving from a phone shows up
/// without reopening the screen.
class InvoiceService {
  InvoiceService(this.db);
  final AppDatabase db;

  Selectable<InvoiceSummary> _query(int limit) => db.customSelect(
        'SELECT s.id, s.at, s.total_centimes, s.method, s.device_id, '
        'd.name AS device_name, o.state AS sync_state, '
        '(SELECT coalesce(sum(l.qty), 0) FROM sale_lines l WHERE l.sale_id = s.id) AS items '
        'FROM sales s '
        'LEFT JOIN paired_devices d ON d.id = s.device_id '
        'LEFT JOIN sync_outbox o ON o.sale_id = s.id '
        'ORDER BY s.at DESC, s.rowid DESC LIMIT ?',
        variables: [Variable.withInt(limit)],
        readsFrom: {db.sales, db.saleLines, db.pairedDevices, db.syncOutbox},
      ).map((r) => InvoiceSummary(
            id: r.read<String>('id'),
            at: r.read<DateTime>('at'),
            totalCentimes: r.read<int>('total_centimes'),
            method: r.read<String>('method'),
            itemCount: r.read<int>('items'),
            deviceId: r.read<String>('device_id'),
            deviceName: r.readNullable<String>('device_name'),
            syncState: r.readNullable<String>('sync_state'),
          ));

  Future<List<InvoiceSummary>> recent({int limit = 200}) => _query(limit).get();

  Stream<List<InvoiceSummary>> watchRecent({int limit = 200}) => _query(limit).watch();

  Future<List<InvoiceLine>> lines(String saleId, String lang) async {
    final q = db.select(db.saleLines).join([
      innerJoin(db.products, db.products.id.equalsExp(db.saleLines.productId)),
    ])
      ..where(db.saleLines.saleId.equals(saleId));
    return [
      for (final r in await q.get())
        InvoiceLine(
          lang == 'fr'
              ? (r.readTable(db.products).nameFr ?? r.readTable(db.products).nameAr)
              : r.readTable(db.products).nameAr,
          r.readTable(db.saleLines).qty,
          r.readTable(db.saleLines).unitPriceCentimes,
        ),
    ];
  }
}

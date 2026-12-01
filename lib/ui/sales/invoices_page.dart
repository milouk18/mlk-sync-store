import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../domain/barcode.dart';
import '../../services/invoice_service.dart';
import '../../services/sale_service.dart';
import '../common.dart';
import '../print/print_ui.dart';
import '../services_scope.dart';
import '../theme.dart';

String _time(DateTime d) =>
    '${fmtDate(d)}  ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// «الفواتير»: every sale, newest first, with where it was made. On the
/// computer, invoices sent by a phone appear here by themselves.
class InvoicesPage extends StatefulWidget {
  const InvoicesPage({super.key});

  @override
  State<InvoicesPage> createState() => _InvoicesPageState();
}

class _InvoicesPageState extends State<InvoicesPage> {
  Stream<List<InvoiceSummary>>? _stream;
  late InvoiceService _invoices;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final db = ServicesScope.of(context).db;
    if (_stream == null || !identical(_invoices.db, db)) {
      _invoices = InvoiceService(db);
      _stream = _invoices.watchRecent();
    }
  }

  String _source(InvoiceSummary s) {
    final t = context.t;
    if (s.fromThisDevice) return t['thisDevice'];
    return s.deviceName ?? t['phoneDevice'];
  }

  Future<Uint8List> _pdf(InvoiceSummary s, List<InvoiceLine> lines) async {
    final db = ServicesScope.of(context).db;
    final shop = await db.readSetting('shop.name') ?? await db.readSetting('link.shop') ?? '';
    final ps = await printService();
    return ps.invoicePdf(
      shopName: shop,
      number: s.displayNumber,
      at: s.at,
      source: mounted ? _source(s) : '',
      lines: [
        for (final l in lines) (name: l.productName, qty: l.qty, unitPriceCentimes: l.unitPriceCentimes)
      ],
      totalCentimes: s.totalCentimes,
      returnedCentimes: s.returnedCentimes,
      cancelled: s.cancelled,
      lang: mounted ? context.lang : 'ar',
    );
  }

  /// Goods brought back: how many of each product (never more than left).
  Future<void> _return(InvoiceSummary s, List<InvoiceLine> lines) async {
    final t = context.t;
    final sales = ServicesScope.of(context).sales;
    final left = {for (final r in await sales.returnable(s.id)) r.productId: r.left};
    if (!mounted) return;
    final names = {for (final l in lines) l.productId: l.productName};
    final ctrls = {for (final id in left.keys) id: TextEditingController(text: '0')};
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('${t['returnGoods']} — ${s.displayNumber}'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final e in left.entries)
              TextField(
                key: Key('return-${e.key}'),
                controller: ctrls[e.key],
                enabled: e.value > 0,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                    labelText: '${names[e.key] ?? e.key} (${t['maxQty']} ${e.value})'),
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
          FilledButton(
              key: const Key('returnSave'),
              onPressed: () => Navigator.pop(d, true),
              child: Text(t['save'])),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final qty = <String, int>{
      for (final e in ctrls.entries)
        if ((int.tryParse(normalizeBarcode(e.value.text)) ?? 0) > 0)
          e.key: int.parse(normalizeBarcode(e.value.text)),
    };
    if (qty.isEmpty) return;
    try {
      await sales.returnItems(s.id, qtyByProduct: qty);
      if (mounted) context.toast(t['returnSaved']);
    } on ReturnTooLargeException catch (e) {
      if (mounted) context.toast('${t['returnTooLarge']} (${e.left})');
    } catch (e) {
      if (mounted) context.toast('${t['saveFailed']}: $e');
    }
  }

  Future<void> _cancel(InvoiceSummary s) async {
    final t = context.t;
    if (!await confirmDialog(context,
        title: '${t['cancelInvoice']} ${s.displayNumber}', body: t['cancelInvoiceBody'], ok: t['cancelInvoice'])) {
      return;
    }
    if (!mounted) return;
    try {
      await ServicesScope.of(context).sales.returnItems(s.id, cancelAll: true);
      if (mounted) context.toast(t['invoiceCancelled']);
    } catch (e) {
      if (mounted) context.toast('${t['saveFailed']}: $e');
    }
  }

  Future<void> _open(InvoiceSummary s) async {
    final t = context.t;
    final lines = await _invoices.lines(s.id, context.lang);
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
          Text('${t['invoice']} ${s.displayNumber} — ${_time(s.at)}',
              key: const Key('invoiceTitle'),
              style: Theme.of(c).textTheme.titleMedium),
          Text('${t['source']}: ${_source(s)}  ·  ${t[s.method]}',
              style: const TextStyle(color: Brand.muted)),
          if (s.cancelled)
            Text(t['invoiceCancelled'], style: const TextStyle(color: Brand.danger, fontWeight: FontWeight.w700)),
          const Divider(),
          for (final l in lines)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(l.productName),
              subtitle: Text('${l.qty} × ${c.dzd(l.unitPriceCentimes)}'),
              trailing: Text(c.dzd(l.qty * l.unitPriceCentimes)),
            ),
          const Divider(),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Text('${t['total']}: ${c.dzd(s.totalCentimes)}',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          ),
          if (s.returnedCentimes > 0)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Text('${t['returned']}: − ${c.dzd(s.returnedCentimes)}'),
            ),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              key: const Key('printInvoice'),
              onPressed: () async => printPdf(c, await _pdf(s, lines), 'invoice-${s.displayNumber}'),
              icon: const Icon(Icons.print_outlined),
              label: Text(t['print']),
            ),
            OutlinedButton.icon(
              onPressed: () async => sharePdf(c, await _pdf(s, lines), 'invoice-${s.displayNumber}.pdf'),
              icon: const Icon(Icons.share_outlined),
              label: Text(t['shareOrSave']),
            ),
            if (!s.cancelled) ...[
              OutlinedButton.icon(
                key: const Key('returnGoods'),
                onPressed: () {
                  Navigator.pop(c);
                  _return(s, lines);
                },
                icon: const Icon(Icons.assignment_return_outlined),
                label: Text(t['returnGoods']),
              ),
              OutlinedButton.icon(
                key: const Key('cancelInvoice'),
                style: OutlinedButton.styleFrom(foregroundColor: Brand.danger),
                onPressed: () {
                  Navigator.pop(c);
                  _cancel(s);
                },
                icon: const Icon(Icons.cancel_outlined),
                label: Text(t['cancelInvoice']),
              ),
            ],
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return StreamBuilder<List<InvoiceSummary>>(
      stream: _stream,
      builder: (context, snap) {
        final list = snap.data;
        if (list == null) return const Center(child: CircularProgressIndicator());
        if (list.isEmpty) return Center(child: Text(t['noInvoices']));
        return ListView.separated(
          padding: const EdgeInsets.all(12),
          itemCount: list.length,
          separatorBuilder: (_, __) => const SizedBox(height: 6),
          itemBuilder: (context, i) {
            final s = list[i];
            final pending = s.syncState == 'pending';
            return Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                onTap: () => _open(s),
                leading: Icon(
                    s.fromThisDevice ? Icons.receipt_long_outlined : Icons.smartphone,
                    color: s.fromThisDevice ? Brand.muted : Brand.primary),
                title: Text(context.dzd(s.totalCentimes),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${s.displayNumber} · ${_time(s.at)} · ${s.itemCount} ${t['pieces']} · ${_source(s)}'),
                  if (s.cancelled)
                    Text(t['invoiceCancelled'],
                        style: const TextStyle(color: Brand.danger, fontWeight: FontWeight.w600))
                  else if (s.returnedCentimes > 0)
                    Text('${t['returned']}: ${context.dzd(s.returnedCentimes)}'),
                  // Phone: whether the computer confirmed this invoice.
                  if (s.syncState != null)
                    Text(pending ? t['pendingSync'] : t['allSynced'],
                        key: ValueKey('sync-${s.id}'),
                        style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: pending ? Colors.orange.shade800 : Colors.green.shade700)),
                ]),
                trailing: s.syncState == null
                    ? null
                    : Icon(pending ? Icons.cloud_upload_outlined : Icons.cloud_done,
                        color: pending ? Colors.orange.shade800 : Colors.green.shade700),
              ),
            );
          },
        );
      },
    );
  }
}

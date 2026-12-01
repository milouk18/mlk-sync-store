import 'package:flutter/material.dart';

import '../../services/invoice_service.dart';
import '../common.dart';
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

  Future<void> _open(InvoiceSummary s) async {
    final t = context.t;
    final lines = await _invoices.lines(s.id, context.lang);
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
          Text('${t['invoice']} — ${_time(s.at)}',
              style: Theme.of(c).textTheme.titleMedium),
          Text('${t['source']}: ${_source(s)}  ·  ${t[s.method]}',
              style: const TextStyle(color: Brand.muted)),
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
                  Text('${_time(s.at)} · ${s.itemCount} ${t['pieces']} · ${_source(s)}'),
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

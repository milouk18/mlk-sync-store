import 'package:flutter/material.dart';

import '../../domain/period.dart';
import '../../services/inventory_service.dart';
import '../../sync/protocol.dart';
import '../../sync/sync_client.dart';
import '../common.dart';
import '../scan/barcode_scan_page.dart';
import '../services_scope.dart';
import '../theme.dart';
import 'stock_dialogs.dart';

/// «الجرد»: stock of every product over a week, a month, a year or any
/// dates — at the start, in, out, count corrections, at the end — and the
/// physical count. On a linked phone the figures come from the shop
/// computer (all devices together) when it can be reached.
class InventoryPage extends StatefulWidget {
  const InventoryPage({super.key, this.now});

  /// Today (tests).
  final DateTime? now;

  @override
  State<InventoryPage> createState() => _InventoryPageState();
}

class _InventoryPageState extends State<InventoryPage> {
  late Period period = Period.monthOf(widget.now ?? DateTime.now());
  InventoryReport? report;

  /// Counts not approved yet (this device's database).
  List<CountDraft> drafts = const [];
  bool loading = true;

  /// Linked phone, computer not reachable: figures of this phone only.
  bool localOnly = false;
  String filter = '';
  final search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
    // Computer: a phone that syncs may approve a draft.
    _hub?.changes.addListener(_load);
  }

  @override
  void dispose() {
    _hub?.changes.removeListener(_load);
    search.dispose();
    super.dispose();
  }

  late final _hub = ServicesScope.of(context).hub;

  Future<void> _load() async {
    if (report != null) setState(() => loading = true);
    final s = ServicesScope.of(context);
    InventoryReport r;
    var local = false;
    final client = s.client;
    if (client != null && client.status.value.linked) {
      try {
        r = await client.fetchInventory(period);
      } on SyncFailure {
        r = await s.inventory.report(period);
        local = true;
      }
    } else {
      r = await s.inventory.report(period);
    }
    final d = await s.inventory.drafts();
    if (!mounted) return;
    setState(() {
      report = r;
      drafts = d;
      localOnly = local;
      loading = false;
    });
  }

  Widget _draft(CountDraft d) {
    final t = context.t;
    final recount = d.count.status == CountStatus.recount;
    return Card(
      key: Key('draft-${d.count.productId}'),
      color: recount ? const Color(0xFFFFF1E6) : const Color(0xFFFFF8DC),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${d.productName} — ${t['countedQty']}: ${d.count.countedQty}',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(recount
              ? t['countNeedsRecount']
              : '${t['countWaitingFor']}: ${d.waitingFor.join('، ')}'),
          Wrap(spacing: 8, children: [
            if (recount)
              TextButton.icon(
                key: Key('recount-${d.count.productId}'),
                onPressed: () async {
                  final stock =
                      await ServicesScope.of(context).catalog.stockOf(d.count.productId);
                  if (!mounted) return;
                  if (await showCountDialog(context,
                      productId: d.count.productId, productName: d.productName, stock: stock)) {
                    _load();
                  }
                },
                icon: const Icon(Icons.fact_check_outlined, size: 18),
                label: Text(t['recountNow']),
              ),
            TextButton(
              onPressed: () async {
                await ServicesScope.of(context).inventory.cancelDraft(d.count.id);
                _load();
              },
              child: Text(t['cancelDraft']),
            ),
          ]),
        ]),
      ),
    );
  }

  Future<void> _setKind(PeriodKind k) async {
    if (k == PeriodKind.custom) {
      final now = widget.now ?? DateTime.now();
      final r = await showDateRangePicker(
        context: context,
        firstDate: DateTime(now.year - 10),
        lastDate: DateTime(now.year + 1),
        initialDateRange: DateTimeRange(start: period.from, end: period.lastDay),
      );
      if (r == null || !mounted) return;
      period = Period.days(r.start, r.end);
    } else {
      period = Period.of(k, period.from);
    }
    _load();
  }

  void _shift(bool forward) {
    period = forward ? period.next() : period.previous();
    _load();
  }

  Future<void> _countByCode(String code) async {
    final s = ServicesScope.of(context);
    final v = await s.catalog.findByBarcode(code);
    if (!mounted) return;
    if (v == null) {
      context.toast(context.t['notFound']);
      return;
    }
    if (await showCountDialog(context,
        productId: v.product.id, productName: v.nameFor(context.lang), stock: v.stock)) {
      _load();
    }
  }

  Future<void> _syncPeriod() async {
    final client = ServicesScope.of(context).client;
    if (client == null) return;
    final t = context.t;
    final r = await client.syncPeriod(period);
    if (!mounted) return;
    context.toast(r.status.state == LinkState.connected
        ? '${t['periodSynced']} (${r.requeued})'
        : t['periodSyncLater']);
    _load();
  }

  String _label(Period p) =>
      p.from == p.lastDay ? fmtDate(p.from) : '${fmtDate(p.from)} → ${fmtDate(p.lastDay)}';

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final s = ServicesScope.of(context);
    final linked = s.client?.status.value.linked ?? false;
    final lines = (report?.lines ?? const <InventoryLine>[])
        .where((l) =>
            filter.isEmpty ||
            l.nameAr.contains(filter) ||
            (l.nameFr ?? '').toLowerCase().contains(filter.toLowerCase()))
        .toList();
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
        Text(t['inventoryTitle'],
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SegmentedButton<PeriodKind>(
            key: const Key('periodKind'),
            segments: [
              ButtonSegment(value: PeriodKind.week, label: Text(t['periodWeek'])),
              ButtonSegment(value: PeriodKind.month, label: Text(t['periodMonth'])),
              ButtonSegment(value: PeriodKind.year, label: Text(t['periodYear'])),
              ButtonSegment(value: PeriodKind.custom, label: Text(t['periodCustom'])),
            ],
            selected: {period.kind},
            showSelectedIcon: false,
            onSelectionChanged: (v) => _setKind(v.first),
          ),
        ),
        const SizedBox(height: 8),
        Row(children: [
          IconButton(
              tooltip: t['previousPeriod'],
              onPressed: () => _shift(false),
              icon: const Icon(Icons.chevron_left)),
          Expanded(
            child: Text(_label(period),
                key: const Key('periodLabel'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
          IconButton(
              tooltip: t['nextPeriod'],
              onPressed: () => _shift(true),
              icon: const Icon(Icons.chevron_right)),
        ]),
        if (linked)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (localOnly)
                Text(t['inventoryLocal'], style: const TextStyle(color: Brand.danger)),
              OutlinedButton.icon(
                key: const Key('syncPeriod'),
                onPressed: _syncPeriod,
                icon: const Icon(Icons.sync),
                label: Text(t['syncPeriod']),
              ),
            ]),
          ),
        TextField(
          controller: search,
          decoration: InputDecoration(
            hintText: t['inventorySearch'],
            prefixIcon: const Icon(Icons.search),
            suffixIcon: cameraScanAvailable ? ScanBarcodeButton(onCode: _countByCode) : null,
          ),
          onChanged: (v) => setState(() => filter = v.trim()),
          onSubmitted: (v) {
            if (v.trim().isNotEmpty) _countByCode(v);
          },
        ),
        const SizedBox(height: 12),
        if (drafts.isNotEmpty) ...[
          Text(t['countDrafts'],
              style: const TextStyle(fontWeight: FontWeight.w700, color: Brand.danger)),
          const SizedBox(height: 6),
          for (final d in drafts) _draft(d),
          const SizedBox(height: 8),
        ],
        if (report != null)
          Text(
              '${t['productsCount']}: ${lines.length} • ${t['countsInPeriod']}: ${report!.countsInPeriod}',
              style: const TextStyle(color: Brand.muted)),
        const SizedBox(height: 8),
        if (loading)
          const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()))
        else if (lines.isEmpty)
          Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                  child: Text(t['noProducts'], style: const TextStyle(color: Brand.muted))))
        else
          for (final l in lines) _line(l),
      ]),
    );
  }

  Widget _line(InventoryLine l) {
    final t = context.t;
    String signed(int n) => n > 0 ? '+$n' : '$n';
    Widget cell(String k, String v, {Color? color}) => Padding(
          padding: const EdgeInsetsDirectional.only(end: 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(k, style: const TextStyle(color: Brand.muted, fontSize: 12)),
            Text(v, style: TextStyle(fontWeight: FontWeight.w700, color: color)),
          ]),
        );
    return Card(
      key: Key('inv-${l.productId}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(
                  l.archived ? '${l.nameFor(context.lang)} (${t['archivedLabel']})' : l.nameFor(context.lang),
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            ),
            Text('${l.closing}',
                key: Key('closing-${l.productId}'),
                style: const TextStyle(
                    fontWeight: FontWeight.w800, fontSize: 20, color: Brand.primary)),
          ]),
          const SizedBox(height: 6),
          Wrap(runSpacing: 6, children: [
            cell(t['openingStock'], '${l.opening}'),
            cell(t['purchasedQty'], '+${l.purchased}'),
            cell(t['soldQty'], '−${l.sold}'),
            cell(t['adjustedQty'], signed(l.adjusted)),
            cell(t['countDiff'], signed(l.counted),
                color: l.counted < 0 ? Brand.danger : null),
            cell(t['closingStock'], '${l.closing}'),
            if (l.lastCountAt != null)
              cell(t['lastCount'], '${fmtDate(l.lastCountAt)} • ${l.lastCountQty}'),
          ]),
          const SizedBox(height: 6),
          Wrap(spacing: 8, children: [
            TextButton.icon(
              key: Key('count-${l.productId}'),
              onPressed: () async {
                final stock = await ServicesScope.of(context).catalog.stockOf(l.productId);
                if (!mounted) return;
                if (await showCountDialog(context,
                    productId: l.productId, productName: l.nameFor(context.lang), stock: stock)) {
                  _load();
                }
              },
              icon: const Icon(Icons.fact_check_outlined, size: 18),
              label: Text(t['physicalCount']),
            ),
            TextButton.icon(
              onPressed: () async {
                final stock = await ServicesScope.of(context).catalog.stockOf(l.productId);
                if (!mounted) return;
                if (await showStockAdjustDialog(context,
                    productId: l.productId, productName: l.nameFor(context.lang), stock: stock)) {
                  _load();
                }
              },
              icon: const Icon(Icons.swap_vert, size: 18),
              label: Text(t['stockInOut']),
            ),
          ]),
        ]),
      ),
    );
  }
}

import 'dart:async';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../domain/periods.dart';
import '../../services/catalog_service.dart';
import '../../services/inventory_service.dart';
import '../common.dart';
import '../scan/barcode_scan_page.dart';
import '../scan/scan_flow.dart';
import '../services_scope.dart';
import '../theme.dart';
import 'period_picker.dart';

/// «الجرد»: stock movement by period, physical count, count history.
class InventoryPage extends StatelessWidget {
  const InventoryPage({super.key, this.initialTab = 0});

  /// 0 movement by period, 1 physical count, 2 count history.
  final int initialTab;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return DefaultTabController(
      length: 3,
      initialIndex: initialTab,
      child: Column(children: [
        Material(
          color: Colors.transparent,
          child: TabBar(isScrollable: true, tabs: [
            Tab(key: const Key('movesTab'), text: t['movesTab']),
            Tab(key: const Key('countTab'), text: t['countTab']),
            Tab(key: const Key('historyTab'), text: t['historyTab']),
          ]),
        ),
        const Expanded(
          child: TabBarView(children: [_MovesTab(), _CountTab(), _HistoryTab()]),
        ),
      ]),
    );
  }
}

/// Reloads [load] whenever stock or products change in the database.
mixin _Follows<T extends StatefulWidget> on State<T> {
  StreamSubscription<void>? _watch;
  Timer? _debounce;

  Future<void> load();

  void follow() {
    final db = ServicesScope.of(context).db;
    _watch = db
        .tableUpdates(TableUpdateQuery.onAllTables([
          db.products,
          db.stockMovements,
          db.inventoryCounts,
          db.inventoryCountLines,
        ]))
        .listen((_) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 200), () {
        if (mounted) load();
      });
    });
  }

  @override
  void dispose() {
    _watch?.cancel();
    _debounce?.cancel();
    super.dispose();
  }
}

// ------------------------------------------------------------------ moves

class _MovesTab extends StatefulWidget {
  const _MovesTab();

  @override
  State<_MovesTab> createState() => _MovesTabState();
}

class _MovesTabState extends State<_MovesTab> with _Follows<_MovesTab> {
  Period period = PeriodPicker.initial(PeriodKind.month);
  List<StockReportRow>? rows;
  bool phoneOnly = false;

  @override
  void initState() {
    super.initState();
    follow();
    load();
  }

  @override
  Future<void> load() async {
    final s = ServicesScope.of(context);
    final p = period;
    List<StockReportRow> r;
    var local = false;
    // A linked phone only has today's stock: the history is on the computer.
    if (s.client != null && s.client!.status.value.linked) {
      try {
        r = await s.client!.remoteStockReport(p);
      } catch (_) {
        r = await s.inventory.periodReport(p);
        local = true;
      }
    } else {
      r = await s.inventory.periodReport(p);
    }
    if (!mounted || p != period) return;
    setState(() {
      rows = r;
      phoneOnly = local;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final list = rows;
    return ListView(padding: const EdgeInsets.all(16), children: [
      PeriodPicker(
          value: period,
          onChanged: (p) {
            setState(() => period = p);
            load();
          }),
      if (phoneOnly)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(t['phoneDataOnly'], style: TextStyle(color: Colors.orange.shade900)),
        ),
      const SizedBox(height: 8),
      if (list == null)
        const Center(child: CircularProgressIndicator())
      else if (list.isEmpty)
        Center(child: Text(t['noMoves'], style: const TextStyle(color: Brand.muted)))
      else
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            key: const Key('stockReport'),
            columnSpacing: 18,
            columns: [
              DataColumn(label: Text(t['product'])),
              DataColumn(numeric: true, label: Text(t['opening'])),
              DataColumn(numeric: true, label: Text(t['inQty'])),
              DataColumn(numeric: true, label: Text(t['outQty'])),
              DataColumn(numeric: true, label: Text(t['closing'])),
            ],
            rows: [
              for (final r in list)
                DataRow(cells: [
                  DataCell(Text(r.archived
                      ? '${r.nameFor(context.lang)} (${t['archived']})'
                      : r.nameFor(context.lang))),
                  DataCell(Text('${r.opening}')),
                  DataCell(Text('${r.inQty}', style: const TextStyle(color: Brand.primary))),
                  DataCell(Text('${r.outQty}', style: const TextStyle(color: Brand.danger))),
                  DataCell(Text('${r.closing}',
                      style: const TextStyle(fontWeight: FontWeight.w700))),
                ]),
            ],
          ),
        ),
    ]);
  }
}

// ------------------------------------------------------------------ count

class _CountTab extends StatefulWidget {
  const _CountTab();

  @override
  State<_CountTab> createState() => _CountTabState();
}

class _CountTabState extends State<_CountTab> with _Follows<_CountTab> {
  InventoryCount? count;
  List<CountLineView> lines = [];
  bool loaded = false, busy = false;
  final search = TextEditingController();

  @override
  void initState() {
    super.initState();
    follow();
    load();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Future<void> load() async {
    final inv = ServicesScope.of(context).inventory;
    final c = await inv.openCount();
    final l = c == null ? <CountLineView>[] : await inv.countLines(c.id);
    if (!mounted) return;
    setState(() {
      count = c;
      lines = l;
      loaded = true;
    });
  }

  Future<void> _start() async {
    await ServicesScope.of(context).inventory.startCount();
    await load();
  }

  Future<int?> _askQty(String name, int? current) async {
    final t = context.t;
    final c = TextEditingController(text: current == null ? '' : '$current');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(name),
        content: TextField(
          key: const Key('countedQty'),
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: t['setCount']),
          onSubmitted: (_) => Navigator.pop(d, true),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
          FilledButton(
              key: const Key('countedOk'),
              onPressed: () => Navigator.pop(d, true),
              child: Text(t['save'])),
        ],
      ),
    );
    final n = int.tryParse(c.text.trim());
    return ok == true && n != null && n >= 0 ? n : null;
  }

  Future<void> _setQty(ProductView v) async {
    final id = count?.id;
    if (id == null) return;
    int? current;
    for (final l in lines) {
      if (l.line.productId == v.product.id) current = l.line.countedQty;
    }
    final n = await _askQty(v.nameFor(context.lang), current);
    if (n == null || !mounted) return;
    await ServicesScope.of(context).inventory.setCounted(id, v.product.id, n);
    await load();
  }

  /// Field: a barcode (USB reader or typed) or a name.
  Future<void> _onSearch(String text) async {
    final q = text.trim();
    if (q.isEmpty) return;
    final catalog = ServicesScope.of(context).catalog;
    final r = await lookupCode(catalog, q);
    ProductView? v;
    if (r is ScanFound) {
      v = r.view;
    } else if (r is ScanArchived) {
      v = r.view;
    } else {
      final found = await catalog.searchProducts(q, limit: 2, includeArchived: true);
      if (found.length == 1) {
        v = found.first;
      } else if (mounted && RegExp(r'^\d{6,}$').hasMatch(q)) {
        v = await offerNewProduct(context, q);
      } else if (mounted) {
        context.toast(context.t['notFound']);
      }
    }
    search.clear();
    if (v != null && mounted) await _setQty(v);
  }

  /// Camera: every new reading counts one unit.
  Future<void> _camera() async {
    final id = count?.id;
    if (id == null) return;
    final t = context.t;
    final s = ServicesScope.of(context);
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => BarcodeScanPage(
        title: t['countTab'],
        onCode: (code) async {
          final r = await lookupCode(s.catalog, code);
          ProductView? v = switch (r) {
            ScanFound(:final view) => view,
            ScanArchived(:final view) => view,
            ScanUnknown() => null,
          };
          if (v == null) {
            if (!mounted) return null;
            v = await offerNewProduct(context, code);
            if (v == null) return '${t['unknownCode']}: $code';
          }
          final n = await s.inventory.countOne(id, v.product.id);
          if (!mounted) return null;
          return '${v.nameFor(context.lang)}: $n';
        },
      ),
    ));
    await load();
  }

  Future<void> _commit() async {
    final t = context.t;
    final id = count?.id;
    if (id == null || busy) return;
    if (!await confirmDialog(context,
        title: t['commitCountTitle'], body: t['commitCountBody'], ok: t['commitCount'])) {
      return;
    }
    if (!mounted) return;
    setState(() => busy = true);
    final s = ServicesScope.of(context);
    try {
      await s.inventory.commitCount(id);
      s.changed();
      if (mounted) context.toast(s.catalogLocked ? t['savedPendingSync'] : t['countCommitted']);
    } on CountAlreadyClosedException {
      // Approved from another screen meanwhile: nothing to do.
    } finally {
      if (mounted) setState(() => busy = false);
    }
    await load();
  }

  Future<void> _cancel() async {
    final id = count?.id;
    if (id == null) return;
    final t = context.t;
    if (!await confirmDialog(context, title: t['cancelCount'], body: '', ok: t['cancelCount'])) {
      return;
    }
    if (!mounted) return;
    await ServicesScope.of(context).inventory.cancelCount(id);
    await load();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    if (!loaded) return const Center(child: CircularProgressIndicator());
    final c = count;
    if (c == null) {
      return Center(
        child: FilledButton.icon(
          key: const Key('startCount'),
          onPressed: _start,
          icon: const Icon(Icons.fact_check_outlined),
          label: Text(t['startCount']),
        ),
      );
    }
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('${t['countStarted']} ${fmtDate(c.startedAt)}',
          style: const TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      Text(t['countHint'], style: const TextStyle(color: Brand.muted)),
      const SizedBox(height: 10),
      TextField(
        key: const Key('countSearch'),
        controller: search,
        decoration: InputDecoration(
          hintText: t['scanHint'],
          prefixIcon: const Icon(Icons.qr_code_scanner),
          suffixIcon: cameraScanAvailable
              ? IconButton(
                  tooltip: t['scanCamera'],
                  icon: const Icon(Icons.photo_camera_outlined),
                  onPressed: _camera,
                )
              : null,
        ),
        onSubmitted: _onSearch,
      ),
      const SizedBox(height: 12),
      if (lines.isEmpty)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(t['noCountLines'],
              textAlign: TextAlign.center, style: const TextStyle(color: Brand.muted)),
        ),
      for (final l in lines)
        Card(
          child: ListTile(
            title: Text(l.nameFor(context.lang),
                style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
                '${t['theoretical']}: ${l.line.theoreticalQty} • ${t['counted']}: ${l.line.countedQty}'),
            trailing: Text(
              '${l.difference > 0 ? '+' : ''}${l.difference}',
              key: Key('diff_${l.line.productId}'),
              textDirection: TextDirection.ltr, // −1, not «1-», in Arabic
              style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                  color: l.difference == 0
                      ? Brand.muted
                      : l.difference < 0
                          ? Brand.danger
                          : Brand.primary),
            ),
            onTap: () async {
              final n = await _askQty(l.nameFor(context.lang), l.line.countedQty);
              if (n == null || !mounted) return;
              await ServicesScope.of(context).inventory.setCounted(c.id, l.line.productId, n);
              await load();
            },
          ),
        ),
      const SizedBox(height: 16),
      Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton.icon(
          key: const Key('commitCount'),
          onPressed: lines.isEmpty || busy ? null : _commit,
          icon: const Icon(Icons.done_all),
          label: Text(t['commitCount']),
        ),
        OutlinedButton(onPressed: busy ? null : _cancel, child: Text(t['cancelCount'])),
      ]),
    ]);
  }
}

// ---------------------------------------------------------------- history

class _HistoryTab extends StatefulWidget {
  const _HistoryTab();

  @override
  State<_HistoryTab> createState() => _HistoryTabState();
}

class _HistoryTabState extends State<_HistoryTab> with _Follows<_HistoryTab> {
  Period period = PeriodPicker.initial(PeriodKind.month);
  List<InventoryCount>? counts;

  @override
  void initState() {
    super.initState();
    follow();
    load();
  }

  @override
  Future<void> load() async {
    final p = period;
    final r = await ServicesScope.of(context).inventory.counts(period: p);
    if (!mounted || p != period) return;
    setState(() => counts = r);
  }

  Future<void> _show(InventoryCount c) async {
    final t = context.t;
    final lines = await ServicesScope.of(context).inventory.countLines(c.id);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('${fmtDate(c.startedAt)} — ${t['status_${c.status}']}'),
        content: SizedBox(
          width: 420,
          child: ListView(shrinkWrap: true, children: [
            for (final l in lines)
              ListTile(
                dense: true,
                title: Text(l.nameFor(context.lang)),
                subtitle: Text(
                    '${t['theoretical']}: ${l.line.theoreticalQty} • ${t['counted']}: ${l.line.countedQty}'),
                trailing: Text(
                    '${t['adjustment']}: \u2066${l.line.adjustmentQty ?? l.difference}\u2069',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: Text(t['done']))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final list = counts;
    return ListView(padding: const EdgeInsets.all(16), children: [
      PeriodPicker(
          value: period,
          onChanged: (p) {
            setState(() => period = p);
            load();
          }),
      const SizedBox(height: 8),
      if (list == null)
        const Center(child: CircularProgressIndicator())
      else if (list.isEmpty)
        Center(child: Text(t['noCounts'], style: const TextStyle(color: Brand.muted)))
      else
        for (final c in list)
          Card(
            child: ListTile(
              leading: Icon(
                  c.status == 'committed'
                      ? Icons.verified_outlined
                      : c.status == 'open'
                          ? Icons.pending_actions
                          : Icons.block,
                  color: c.status == 'committed' ? Brand.primary : Brand.muted),
              title: Text(fmtDate(c.startedAt)),
              subtitle: Text(t['status_${c.status}']),
              onTap: () => _show(c),
            ),
          ),
    ]);
  }
}

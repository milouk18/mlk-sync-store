import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../domain/money.dart';
import '../../services/cash_service.dart';
import '../common.dart';
import '../services_scope.dart';
import '../theme.dart';

/// Cash drawer of this device (open, expected, close with the counted
/// cash) and expenses / other income.
class CashPage extends StatefulWidget {
  const CashPage({super.key});

  @override
  State<CashPage> createState() => _CashPageState();
}

class _CashPageState extends State<CashPage> {
  DrawerStatus? status;
  bool loaded = false;
  List<CashEntry> entries = const [];
  List<CashSession> past = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!loaded) _load();
  }

  Future<void> _load() async {
    final c = ServicesScope.of(context).cash;
    final now = DateTime.now();
    final s = await c.status(now: now);
    final e = await c.entries(DateTime(now.year, now.month, now.day - 30), now.add(const Duration(minutes: 1)));
    final p = await c.closedSessions(limit: 10);
    if (mounted) {
      setState(() {
        status = s;
        entries = e;
        past = p;
        loaded = true;
      });
    }
  }

  Future<int?> _askAmount(String title, {String? hint}) async {
    final t = context.t;
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          if (hint != null) Text(hint),
          TextField(
              key: const Key('cashAmount'),
              controller: ctrl,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: t['amount'])),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
          FilledButton(
              key: const Key('cashOk'), onPressed: () => Navigator.pop(d, true), child: Text(t['save'])),
        ],
      ),
    );
    if (ok != true) return null;
    final v = parseDzd(ctrl.text);
    if (v == null || v < 0) {
      if (mounted) context.toast(t['invalidNumber']);
      return null;
    }
    return v;
  }

  Future<void> _open() async {
    final v = await _askAmount(context.t['openingCash']);
    if (v == null || !mounted) return;
    try {
      await ServicesScope.of(context).cash.open(v);
    } on CashDrawerStateException {
      // Opened meanwhile on this device: just refresh.
    }
    _load();
  }

  Future<void> _close() async {
    final t = context.t;
    final st = status;
    if (st == null) return;
    final v = await _askAmount(t['countedCash'], hint: '${t['expectedCash']}: ${context.dzd(st.expectedCentimes)}');
    if (v == null || !mounted) return;
    final diff = await ServicesScope.of(context).cash.close(v);
    if (mounted) context.toast('${t['drawerClosedResult']} ${context.dzd(diff)}');
    _load();
  }

  Future<void> _entry(String kind) async {
    final t = context.t;
    final svc = ServicesScope.of(context).cash;
    final cats = await svc.categories(kind);
    if (!mounted) return;
    final amount = TextEditingController(), cat = TextEditingController(), note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(kind == CashService.expense ? t['addExpense'] : t['addIncome']),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                key: const Key('entryAmount'),
                controller: amount,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: t['amount'])),
            TextField(
                key: const Key('entryCategory'),
                controller: cat,
                decoration: InputDecoration(labelText: t['categoryLabel'])),
            if (cats.isNotEmpty)
              Wrap(spacing: 6, children: [
                for (final c in cats.take(8))
                  ActionChip(label: Text(c), onPressed: () => cat.text = c),
              ]),
            TextField(controller: note, decoration: InputDecoration(labelText: t['note'])),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
          FilledButton(
              key: const Key('saveEntry'), onPressed: () => Navigator.pop(d, true), child: Text(t['save'])),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final v = parseDzd(amount.text);
    if (v == null || v <= 0 || cat.text.trim().isEmpty) {
      context.toast(t['invalidNumber']);
      return;
    }
    await svc.addEntry(kind: kind, category: cat.text, amountCentimes: v, note: note.text);
    if (mounted) context.toast(t['entrySaved']);
    _load();
  }

  String _when(DateTime d) =>
      '${fmtDate(d)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final st = status;
    Widget row(String label, int v, {bool bold = false, Key? key}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Expanded(child: Text(label)),
            Text(context.dzd(v),
                key: key, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.normal)),
          ]),
        );
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: !loaded
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
                if (!openedOnTop(context)) ...[
                  Text(t['cashDrawer'],
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                ],
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: st == null
                        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Text(t['drawerClosed'], key: const Key('drawerClosed')),
                            const SizedBox(height: 8),
                            FilledButton.icon(
                                key: const Key('openDrawer'),
                                onPressed: _open,
                                icon: const Icon(Icons.lock_open),
                                label: Text(t['openDrawer'])),
                          ])
                        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Text('${t['drawerOpenSince']} ${_when(st.session.openedAt)}',
                                style: Theme.of(context).textTheme.bodySmall),
                            const SizedBox(height: 8),
                            row(t['openingCash'], st.session.openingCentimes),
                            row(t['cashSales'], st.cashSalesCentimes),
                            row(t['debtPayments'], st.paymentsCentimes),
                            row(t['incomes'], st.incomesCentimes),
                            row(t['expenses'], -st.expensesCentimes),
                            row(t['refunds'], -st.refundsCentimes),
                            const Divider(),
                            row(t['expectedCash'], st.expectedCentimes, bold: true, key: const Key('expectedCash')),
                            const SizedBox(height: 8),
                            FilledButton.icon(
                                key: const Key('closeDrawer'),
                                onPressed: _close,
                                icon: const Icon(Icons.lock_outline),
                                label: Text(t['closeDrawer'])),
                          ]),
                  ),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                        key: const Key('addExpense'),
                        onPressed: () => _entry(CashService.expense),
                        icon: const Icon(Icons.remove_circle_outline, color: Brand.danger),
                        label: Text(t['addExpense'])),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                        key: const Key('addIncome'),
                        onPressed: () => _entry(CashService.income),
                        icon: const Icon(Icons.add_circle_outline),
                        label: Text(t['addIncome'])),
                  ),
                ]),
                const SizedBox(height: 16),
                Text(t['recentEntries'], style: const TextStyle(fontWeight: FontWeight.w700)),
                if (entries.isEmpty)
                  Padding(padding: const EdgeInsets.all(12), child: Text(t['noLines']))
                else
                  for (final e in entries)
                    ListTile(
                      dense: true,
                      leading: Icon(
                          e.kind == CashService.expense ? Icons.remove_circle_outline : Icons.add_circle_outline,
                          color: e.kind == CashService.expense ? Brand.danger : Brand.primary),
                      title: Text(e.category),
                      subtitle: Text([_when(e.at), if (e.note != null) e.note!].join(' — ')),
                      trailing: Text(context.dzd(e.kind == CashService.expense ? -e.amountCentimes : e.amountCentimes)),
                    ),
                if (past.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(t['pastSessions'], style: const TextStyle(fontWeight: FontWeight.w700)),
                  for (final p in past)
                    ListTile(
                      dense: true,
                      title: Text('${_when(p.openedAt)} → ${_when(p.closedAt!)}'),
                      subtitle: Text(
                          '${t['expectedCash']}: ${context.dzd(p.expectedCentimes ?? 0)} — ${t['countedCash']}: ${context.dzd(p.countedCentimes ?? 0)}'),
                      trailing: Text(
                        context.dzd((p.countedCentimes ?? 0) - (p.expectedCentimes ?? 0)),
                        style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: (p.countedCentimes ?? 0) == (p.expectedCentimes ?? 0)
                                ? null
                                : Brand.danger),
                      ),
                    ),
                ],
              ]),
            ),
    );
  }
}

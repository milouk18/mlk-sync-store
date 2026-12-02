import 'package:flutter/material.dart';

import '../../domain/period.dart';
import '../../services/cash_service.dart';
import '../common.dart';
import '../print/print_ui.dart';
import '../services_scope.dart';
import '../theme.dart';

/// Period choice of the dashboard: a day, or the inventory's periods.
enum DashPeriod { day, week, month, year, custom }

/// Sales, profit, expenses, debts, stock and sync at a glance, for a day,
/// week, month, year or any range. Exports a PDF report.
class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key, this.now});
  final DateTime? now;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardData {
  _DashboardData({
    required this.report,
    required this.debts,
    required this.stockValue,
    required this.lowStock,
    required this.best,
    required this.slow,
    required this.pending,
    required this.devices,
  });
  final PeriodReport report;
  final int debts, stockValue, lowStock, pending, devices;
  final List<(String, String, int, int)> best, slow;
}

class _DashboardPageState extends State<DashboardPage> {
  DashPeriod kind = DashPeriod.day;
  late Period period = Period.days(widget.now ?? DateTime.now(), widget.now ?? DateTime.now());
  _DashboardData? data;
  bool started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!started) {
      started = true;
      _load();
    }
  }

  Future<void> _load() async {
    final s = ServicesScope.of(context);
    final cash = s.cash;
    final r = await cash.report(period.from, period.to);
    final d = _DashboardData(
      report: r,
      debts: await s.customers.totalDebts(),
      stockValue: await cash.stockValueCentimes(),
      lowStock: (await s.catalog.lowStock()).length,
      best: await cash.topProducts(period.from, period.to, limit: 5),
      slow: await cash.topProducts(period.from, period.to, limit: 5, desc: false),
      pending: await s.sync.pendingCount(),
      devices: s.hub == null ? 0 : (await s.hub!.devices()).length,
    );
    if (mounted) setState(() => data = d);
  }

  Future<void> _setKind(DashPeriod k) async {
    final day = period.from;
    switch (k) {
      case DashPeriod.day:
        period = Period.days(widget.now ?? DateTime.now(), widget.now ?? DateTime.now());
      case DashPeriod.week:
        period = Period.weekOf(day);
      case DashPeriod.month:
        period = Period.monthOf(day);
      case DashPeriod.year:
        period = Period.yearOf(day);
      case DashPeriod.custom:
        final now = widget.now ?? DateTime.now();
        final r = await showDateRangePicker(
          context: context,
          firstDate: DateTime(now.year - 10),
          lastDate: DateTime(now.year + 1),
          initialDateRange: DateTimeRange(start: period.from, end: period.lastDay),
        );
        if (r == null || !mounted) return;
        period = Period.days(r.start, r.end);
    }
    kind = k;
    _load();
  }

  String _label(Period p) =>
      p.from == p.lastDay ? fmtDate(p.from) : '${fmtDate(p.from)} → ${fmtDate(p.lastDay)}';

  List<(String, String)> _rows(_DashboardData d) {
    final t = context.t, r = d.report;
    return [
      (t['salesCount'], '${r.salesCount}'),
      (t['sales'], context.dzd(r.salesCentimes)),
      (t['returns'], context.dzd(r.returnsCentimes)),
      (t['netSales'], context.dzd(r.netSalesCentimes)),
      (t['cash'], context.dzd(r.cashCentimes)),
      (t['card'], context.dzd(r.cardCentimes)),
      (t['onDebt'], context.dzd(r.debtCentimes)),
      (t['debtPayments'], context.dzd(r.paymentsCentimes)),
      (t['grossProfit'], context.dzd(r.grossProfitCentimes)),
      (t['expenses'], context.dzd(r.expensesCentimes)),
      (t['incomes'], context.dzd(r.incomesCentimes)),
      (t['netProfit'], context.dzd(r.netProfitCentimes)),
      (t['totalDebts'], context.dzd(d.debts)),
      (t['stockValue'], context.dzd(d.stockValue)),
    ];
  }

  Future<void> _export() async {
    final d = data;
    if (d == null) return;
    final t = context.t, lang = context.lang;
    final rows = _rows(d);
    final best = [for (final b in d.best) (b.$2, '${b.$3}')];
    final slow = [for (final b in d.slow) (b.$2, '${b.$3}')];
    final label = _label(period);
    final db = ServicesScope.of(context).db;
    final shop = await db.readSetting('shop.name') ?? await db.readSetting('link.shop') ?? '';
    final ps = await printService();
    final bytes = await ps.reportPdf(
      shopName: shop,
      title: t['navDashboard'],
      period: label,
      rows: rows,
      sections: [(t['bestSellers'], best), (t['slowMovers'], slow)],
      lang: lang,
    );
    if (mounted) await sharePdf(context, bytes, 'rapport-${period.from.toIso8601String().substring(0, 10)}.pdf');
  }

  Widget _tile(String label, String value, IconData icon, {Color? color, Key? key}) => SizedBox(
        width: 170,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, color: color ?? Brand.primary),
              const SizedBox(height: 6),
              Text(label, style: Theme.of(context).textTheme.bodySmall),
              Text(value,
                  key: key,
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700, color: color)),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final d = data;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
          Row(children: [
            Expanded(
              child: openedOnTop(context)
                  ? const SizedBox.shrink()
                  : Text(t['navDashboard'],
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            ),
            IconButton(
                key: const Key('exportReport'),
                tooltip: t['exportReport'],
                onPressed: d == null ? null : _export,
                icon: const Icon(Icons.picture_as_pdf_outlined)),
          ]),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<DashPeriod>(
              key: const Key('dashPeriod'),
              segments: [
                ButtonSegment(value: DashPeriod.day, label: Text(t['day'])),
                ButtonSegment(value: DashPeriod.week, label: Text(t['week'])),
                ButtonSegment(value: DashPeriod.month, label: Text(t['month'])),
                ButtonSegment(value: DashPeriod.year, label: Text(t['year'])),
                ButtonSegment(value: DashPeriod.custom, label: Text(t['custom'])),
              ],
              selected: {kind},
              showSelectedIcon: false,
              onSelectionChanged: (v) => _setKind(v.first),
            ),
          ),
          Row(children: [
            IconButton(
                onPressed: () {
                  period = period.previous();
                  _load();
                },
                icon: const Icon(Icons.chevron_left)),
            Expanded(
                child: Text(_label(period),
                    key: const Key('dashPeriodLabel'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w600))),
            IconButton(
                onPressed: () {
                  period = period.next();
                  _load();
                },
                icon: const Icon(Icons.chevron_right)),
          ]),
          if (d == null)
            const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
          else ...[
            Wrap(spacing: 4, runSpacing: 4, children: [
              _tile(t['netSales'], context.dzd(d.report.netSalesCentimes), Icons.point_of_sale,
                  key: const Key('dashNetSales')),
              _tile(t['salesCount'], '${d.report.salesCount}', Icons.receipt_long_outlined),
              _tile(t['grossProfit'], context.dzd(d.report.grossProfitCentimes), Icons.trending_up,
                  key: const Key('dashGrossProfit')),
              _tile(t['expenses'], context.dzd(d.report.expensesCentimes), Icons.remove_circle_outline,
                  color: Brand.danger),
              _tile(t['netProfit'], context.dzd(d.report.netProfitCentimes), Icons.savings_outlined,
                  key: const Key('dashNetProfit')),
              _tile(t['totalDebts'], context.dzd(d.debts), Icons.account_balance_wallet_outlined,
                  color: Brand.danger, key: const Key('dashDebts')),
              _tile(t['stockValue'], context.dzd(d.stockValue), Icons.inventory_2_outlined),
              _tile(t['lowStockCount'], '${d.lowStock}', Icons.warning_amber_outlined,
                  color: d.lowStock > 0 ? Brand.danger : null),
              _tile(t['pendingToSend'], '${d.pending}', Icons.sync,
                  color: d.pending > 0 ? Brand.danger : null),
              if (ServicesScope.of(context).hub != null)
                _tile(t['devices'], '${d.devices}', Icons.devices_other),
            ]),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(children: [
                  for (final r in _rows(d))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(children: [Expanded(child: Text(r.$1)), Text(r.$2)]),
                    ),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            for (final (title, list) in [(t['bestSellers'], d.best), (t['slowMovers'], d.slow)]) ...[
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              if (list.isEmpty)
                Padding(padding: const EdgeInsets.all(8), child: Text(t['noLines']))
              else
                for (final p in list)
                  ListTile(
                    dense: true,
                    title: Text(p.$2),
                    trailing: Text('${p.$3}  •  ${context.dzd(p.$4)}'),
                  ),
              const SizedBox(height: 8),
            ],
          ],
        ]),
      ),
    );
  }
}

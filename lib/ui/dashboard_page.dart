import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../data/repo.dart';
import 'widgets.dart';

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  Stats? stats;
  List<Map<String, Object?>> recent = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await Repo.stats();
    final r = await Repo.recentSales();
    if (!mounted) return;
    setState(() {
      stats = s;
      recent = r;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final cs = Theme.of(context).colorScheme;
    if (s == null) return const Center(child: CircularProgressIndicator());
    final cards = [
      _StatCard(Icons.payments, tr('today_sales'), money(s.todayTotal), cs.primary),
      _StatCard(Icons.receipt_long, tr('today_count'), '${s.todayCount}', cs.tertiary),
      _StatCard(Icons.inventory_2, tr('products_count'), '${s.products}', Colors.teal),
      _StatCard(Icons.warning_amber, tr('low_stock'), '${s.lowStock}',
          s.lowStock > 0 ? Colors.orange : Colors.green),
      _StatCard(Icons.local_shipping, tr('suppliers_count'), '${s.suppliers}', Colors.indigo),
    ];
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          PageHeader(title: tr('dashboard'), actions: [
            IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
          ]),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(spacing: 8, runSpacing: 8, children: cards),
          ),
          PageHeader(title: tr('recent_sales')),
          if (recent.isEmpty)
            const Padding(padding: EdgeInsets.all(24), child: EmptyView())
          else
            for (final r in recent)
              Card(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: ListTile(
                  leading: Icon(r['payment_method'] == 'card'
                      ? Icons.credit_card
                      : Icons.payments_outlined),
                  title: Text(money((r['total'] as num).toDouble())),
                  subtitle: Text(
                      '${fmtDate(r['created_at'])} • ${r['items_count']} ${tr('items')} • ${tr(r['price_level'] as String)}'),
                  trailing: Text(tr(r['payment_method'] == 'card' ? 'card' : 'cash'),
                      style: Theme.of(context).textTheme.bodySmall),
                ),
              ),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color color;
  const _StatCard(this.icon, this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 210,
      child: Card(
        elevation: 0,
        color: color.withValues(alpha: 0.12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: color,
                foregroundColor: Colors.white,
                child: Icon(icon),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: 4),
                    Text(value,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 17)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../domain/pricing.dart';
import '../../services/catalog_service.dart';
import '../common.dart';
import '../services_scope.dart';
import '../theme.dart';
import 'product_detail_page.dart';
import 'product_edit_page.dart';

class ProductListPage extends StatefulWidget {
  const ProductListPage({super.key});

  @override
  State<ProductListPage> createState() => _ProductListPageState();
}

class _ProductListPageState extends State<ProductListPage> {
  List<ProductView> items = [];
  String query = '';
  bool loading = true;
  bool archived = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await ServicesScope.of(context)
        .catalog
        .searchProducts(query, onlyArchived: archived);
    if (!mounted) return;
    setState(() {
      items = r;
      loading = false;
    });
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _open(const ProductEditPage()),
        icon: const Icon(Icons.add),
        label: Text(t['addProduct']),
      ),
      body: Column(children: [
        if (ServicesScope.of(context).sendsChangesToComputer)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Row(children: [
              const Icon(Icons.sync, size: 18, color: Brand.muted),
              const SizedBox(width: 6),
              Expanded(
                  child: Text(t['changesSentToComputer'],
                      style: const TextStyle(color: Brand.muted))),
            ]),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(children: [
            Expanded(
              child: TextField(
                decoration: InputDecoration(
                  hintText: t['search'],
                  prefixIcon: const Icon(Icons.search),
                ),
                onChanged: (v) {
                  query = v;
                  _load();
                },
              ),
            ),
            const SizedBox(width: 8),
            FilterChip(
              key: const Key('archivedFilter'),
              label: Text(t['archivedProducts']),
              selected: archived,
              onSelected: (v) {
                setState(() => archived = v);
                _load();
              },
            ),
          ]),
        ),
        Expanded(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : items.isEmpty
                  ? Center(
                      child: Text(t['noProducts'],
                          style: const TextStyle(color: Brand.muted)))
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 88),
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, i) => _ProductTile(
                        view: items[i],
                        onTap: () => _open(
                            ProductDetailPage(productId: items[i].product.id)),
                      ),
                    ),
        ),
      ]),
    );
  }
}

class _ProductTile extends StatelessWidget {
  const _ProductTile({required this.view, required this.onTap});
  final ProductView view;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final best = view.best;
    final retail = view.tierPrices[PriceTier.retail];
    final low = view.stock <= view.product.minStock;
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        onTap: onTap,
        leading: CircleAvatar(
          backgroundColor: low ? Brand.accent : Brand.primary,
          foregroundColor: low ? Brand.ink : Colors.white,
          child: Text('${view.stock}', style: const TextStyle(fontSize: 13)),
        ),
        title: Text(view.nameFor(context.lang),
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(best == null
            ? '${t['bestPrice']}: —'
            : '${t['bestPrice']}: ${best.supplierName} ${context.dzd(best.unitCostCentimes)}'),
        trailing: Text(retail == null ? '—' : context.dzd(retail),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
      ),
    );
  }
}

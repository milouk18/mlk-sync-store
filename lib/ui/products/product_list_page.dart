import 'dart:async';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/material.dart';

import '../../domain/pricing.dart';
import '../../services/catalog_service.dart';
import '../common.dart';
import '../services_scope.dart';
import '../sync/conflicts_page.dart';
import '../theme.dart';
import 'product_detail_page.dart';
import 'product_edit_page.dart';

/// Product list. It follows the database: a product added or changed from
/// the phone shows up on the computer by itself, without reopening.
class ProductListPage extends StatefulWidget {
  const ProductListPage({super.key});

  @override
  State<ProductListPage> createState() => _ProductListPageState();
}

class _ProductListPageState extends State<ProductListPage> {
  List<ProductView> items = [];
  Set<String> pending = {};
  String query = '';
  bool loading = true, showArchived = false;
  StreamSubscription<void>? _watch;
  Timer? _debounce;
  bool _loading = false, _again = false;

  @override
  void initState() {
    super.initState();
    final db = ServicesScope.of(context).db;
    _watch = db
        .tableUpdates(TableUpdateQuery.onAllTables([
          db.products,
          db.productBarcodes,
          db.productPrices,
          db.stockMovements,
          db.syncOps,
        ]))
        .listen((_) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 150), _load);
    });
    _load();
  }

  @override
  void dispose() {
    _watch?.cancel();
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) {
      _again = true;
      return;
    }
    _loading = true;
    try {
      do {
        _again = false;
        final s = ServicesScope.of(context);
        final r = await s.catalog.searchProducts(query, includeArchived: showArchived);
        final p = s.client == null ? <String>{} : await s.sync.pendingProductIds();
        if (!mounted) return;
        setState(() {
          items = r;
          pending = p;
          loading = false;
        });
      } while (_again && mounted);
    } finally {
      _loading = false;
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final services = ServicesScope.of(context);
    final client = services.client;
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _open(const ProductEditPage()),
        icon: const Icon(Icons.add),
        label: Text(t['addProduct']),
      ),
      body: Column(children: [
        if (client != null)
          ValueListenableBuilder(
            valueListenable: client.status,
            builder: (context, s, _) => s.conflicts == 0
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Material(
                      color: const Color(0xFFFDF1F0),
                      borderRadius: BorderRadius.circular(12),
                      child: ListTile(
                        key: const Key('conflictsBanner'),
                        leading: const Icon(Icons.warning_amber, color: Brand.danger),
                        title: Text('${t['conflictsTitle']} (${s.conflicts})'),
                        subtitle: Text(t['conflictsBanner']),
                        onTap: () => _open(const ConflictsPage()),
                      ),
                    ),
                  ),
          ),
        if (services.catalogLocked)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Row(children: [
              const Icon(Icons.info_outline, size: 18, color: Brand.muted),
              const SizedBox(width: 6),
              Expanded(
                  child: Text(t['catalogOnComputer'],
                      style: const TextStyle(color: Brand.muted))),
            ]),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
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
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: FilterChip(
              key: const Key('showArchived'),
              label: Text(t['showArchived']),
              selected: showArchived,
              onSelected: (v) {
                setState(() => showArchived = v);
                _load();
              },
            ),
          ),
        ),
        Expanded(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : items.isEmpty
                  ? Center(
                      child: Text(t['noProducts'],
                          style: const TextStyle(color: Brand.muted)))
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, i) => _ProductTile(
                        view: items[i],
                        waiting: pending.contains(items[i].product.id),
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
  const _ProductTile({required this.view, required this.onTap, this.waiting = false});
  final ProductView view;
  final VoidCallback onTap;

  /// Changed on this phone, not yet confirmed by the computer.
  final bool waiting;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final best = view.best;
    final retail = view.tierPrices[PriceTier.retail];
    final low = view.stock <= view.product.minStock;
    final archived = view.product.archived;
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        onTap: onTap,
        leading: CircleAvatar(
          backgroundColor: archived
              ? Brand.border
              : low
                  ? Brand.accent
                  : Brand.primary,
          foregroundColor: low || archived ? Brand.ink : Colors.white,
          child: Text('${view.stock}', style: const TextStyle(fontSize: 13)),
        ),
        title: Text(view.nameFor(context.lang),
            style: TextStyle(
                fontWeight: FontWeight.w600,
                color: archived ? Brand.muted : null,
                decoration: archived ? TextDecoration.lineThrough : null)),
        subtitle: Text([
          if (archived) t['archived'],
          if (waiting) t['waitingSync'],
          best == null
              ? '${t['bestPrice']}: —'
              : '${t['bestPrice']}: ${best.supplierName} ${context.dzd(best.unitCostCentimes)}',
        ].join(' • ')),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (waiting)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: Icon(Icons.cloud_upload_outlined,
                  size: 18, color: Colors.orange.shade800, semanticLabel: t['waitingSync']),
            ),
          Text(retail == null ? '—' : context.dzd(retail),
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        ]),
      ),
    );
  }
}

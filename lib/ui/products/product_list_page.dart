import 'dart:io';

import 'package:flutter/material.dart';

import '../../domain/pricing.dart';
import '../../services/catalog_service.dart';
import '../common.dart';
import '../scan/barcode_scan_page.dart';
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

  /// Only products at or under their alert level.
  bool lowOnly = false;
  int lowCount = 0;
  final search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final catalog = ServicesScope.of(context).catalog;
    final low = await catalog.lowStock();
    final r = lowOnly ? low : await catalog.searchProducts(query, onlyArchived: archived);
    if (!mounted) return;
    setState(() {
      items = r;
      lowCount = low.length;
      loading = false;
    });
  }

  /// A scanned code: open its product, or offer to create it.
  Future<void> _byCode(String code) async {
    final t = context.t;
    final v = await ServicesScope.of(context).catalog.findByBarcode(code);
    if (!mounted) return;
    if (v != null) {
      await _open(ProductDetailPage(productId: v.product.id));
      return;
    }
    if (await confirmDialog(context,
        title: '${t['notFound']}: $code', body: t['addProductWithCode'], ok: t['addProduct'])) {
      if (mounted) await _open(ProductEditPage(initialBarcode: code));
    }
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
          child: Column(children: [
            TextField(
              key: const Key('productSearch'),
              controller: search,
              decoration: InputDecoration(
                hintText: t['search'],
                prefixIcon: const Icon(Icons.search),
                suffixIcon: cameraScanAvailable ? ScanBarcodeButton(onCode: _byCode) : null,
              ),
              onChanged: (v) {
                query = v;
                _load();
              },
              // USB scanner on the computer: Enter after the code.
              onSubmitted: (v) async {
                if (v.trim().isEmpty) return;
                final found = await ServicesScope.of(context).catalog.findByBarcode(v);
                if (found != null && mounted) {
                  search.clear();
                  query = '';
                  await _open(ProductDetailPage(productId: found.product.id));
                }
              },
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              FilterChip(
                key: const Key('lowStockFilter'),
                avatar: const Icon(Icons.warning_amber_rounded, size: 18),
                label: Text('${t['lowStock']} ($lowCount)'),
                selected: lowOnly,
                onSelected: (v) {
                  setState(() => lowOnly = v);
                  _load();
                },
              ),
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
        leading: Stack(clipBehavior: Clip.none, children: [
          view.mainImage == null
              ? CircleAvatar(
                  backgroundColor: low ? Brand.accent : Brand.primary,
                  foregroundColor: low ? Brand.ink : Colors.white,
                  child: Text('${view.stock}', style: const TextStyle(fontSize: 13)),
                )
              : CircleAvatar(
                  backgroundImage: FileImage(File(view.mainImage!.localPath)),
                  onBackgroundImageError: (_, __) {},
                ),
          if (view.mainImage != null)
            PositionedDirectional(
              end: -6,
              bottom: -4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                    color: low ? Brand.accent : Brand.primary, borderRadius: BorderRadius.circular(8)),
                child: Text('${view.stock}',
                    style: TextStyle(fontSize: 11, color: low ? Brand.ink : Colors.white)),
              ),
            ),
        ]),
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

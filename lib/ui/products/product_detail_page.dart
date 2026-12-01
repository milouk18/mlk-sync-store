import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../domain/money.dart';
import '../../domain/pricing.dart';
import '../../services/catalog_service.dart';
import '../common.dart';
import '../inventory/stock_dialogs.dart';
import '../services_scope.dart';
import '../theme.dart';
import 'product_edit_page.dart';

class ProductDetailPage extends StatefulWidget {
  const ProductDetailPage({super.key, required this.productId});
  final String productId;

  @override
  State<ProductDetailPage> createState() => _ProductDetailPageState();
}

class _ProductDetailPageState extends State<ProductDetailPage> {
  ProductView? view;
  List<Supplier> suppliers = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = ServicesScope.of(context);
    final v = await s.catalog.productView(widget.productId);
    final sup = await s.catalog.suppliers();
    if (!mounted) return;
    setState(() {
      view = v;
      suppliers = sup;
    });
  }

  Future<void> _setPrice(Supplier supplier, int? current) async {
    final c = TextEditingController(
        text: current == null ? '' : (current / 100).toStringAsFixed(0));
    final t = context.t;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('${t['setPrice']} — ${supplier.name}'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: t['cost']),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
          FilledButton(
              onPressed: () => Navigator.pop(d, true), child: Text(t['save'])),
        ],
      ),
    );
    final cost = parseDzd(c.text);
    if (ok != true || cost == null || !mounted) return;
    await ServicesScope.of(context)
        .catalog
        .setSupplierPrice(widget.productId, supplier.id, cost);
    _load();
  }

  Future<void> _applySuggested(int price) async {
    final v = view!;
    final catalog = ServicesScope.of(context).catalog;
    await catalog.saveProduct(ProductInput(
      id: v.product.id,
      nameAr: v.product.nameAr,
      nameFr: v.product.nameFr,
      unit: v.product.unit,
      minStock: v.product.minStock,
      marginPercent: v.product.marginPercent,
      tracksExpiry: v.product.tracksExpiry,
      barcodes: v.barcodes,
      tierPrices: {...v.tierPrices, PriceTier.retail: price},
    ));
    if (mounted) context.toast(context.t['saved']);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final v = view;
    final t = context.t;
    if (v == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final best = v.best;
    final highest = v.highest;
    final suggested = v.suggestedSellCentimes;
    final cost = v.actualCostCentimes;
    // Linked phone: supplier prices are set on the computer; the product
    // itself and its stock can be changed here (sent automatically).
    final locked = ServicesScope.of(context).catalogLocked;
    final name = v.nameFor(context.lang);
    final priceBySupplier = {
      for (final p in v.supplierPrices) p.supplierId: p.unitCostCentimes
    };

    Widget box(Widget child, {Color? color}) => Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: color ?? Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: color == null ? Border.all(color: Brand.border) : null,
          ),
          child: child,
        );

    return Scaffold(
      appBar: AppBar(
        title: Text(v.nameFor(context.lang)),
        actions: [
          if (v.barcodes.isEmpty)
            TextButton.icon(
              onPressed: () async {
                await ServicesScope.of(context)
                    .catalog
                    .generateBarcode(v.product.id);
                _load();
              },
              icon: const Icon(Icons.qr_code_2),
              label: Text(t['generateBarcode']),
            ),
          IconButton(
            tooltip: t['edit'],
            icon: const Icon(Icons.edit_outlined),
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ProductEditPage(view: v)));
              _load();
            },
          ),
          IconButton(
            key: const Key('archiveToggle'),
            tooltip: v.product.archived ? t['unarchive'] : t['archive'],
            icon: Icon(v.product.archived
                ? Icons.unarchive_outlined
                : Icons.archive_outlined),
            onPressed: () async {
              final archive = !v.product.archived;
              if (archive &&
                  !await confirmDialog(context,
                      title: t['archive'], body: t['archiveConfirm'], ok: t['archive'])) {
                return;
              }
              if (!context.mounted) return;
              await ServicesScope.of(context).catalog.setArchived(v.product.id, archive);
              if (context.mounted) context.toast(t[archive ? 'archivedOk' : 'unarchivedOk']);
              _load();
            },
          ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Wrap(spacing: 16, runSpacing: 8, children: [
          Text('${t['barcode']}: ${v.barcodes.isEmpty ? '—' : v.barcodes.join('، ')}',
              style: const TextStyle(color: Brand.muted)),
          Text('${t['stock']}: ${v.stock}',
              style: const TextStyle(
                  fontWeight: FontWeight.w700, color: Brand.primary)),
          if (v.product.archived)
            Text(t['archivedLabel'], style: const TextStyle(color: Brand.danger)),
        ]),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(
            key: const Key('stockInOut'),
            onPressed: () async {
              if (await showStockAdjustDialog(context,
                  productId: v.product.id, productName: name, stock: v.stock)) {
                _load();
              }
            },
            icon: const Icon(Icons.swap_vert),
            label: Text(t['stockInOut']),
          ),
          OutlinedButton.icon(
            key: const Key('physicalCount'),
            onPressed: () async {
              if (await showCountDialog(context,
                  productId: v.product.id, productName: name, stock: v.stock)) {
                _load();
              }
            },
            icon: const Icon(Icons.fact_check_outlined),
            label: Text(t['physicalCount']),
          ),
        ]),
        const SizedBox(height: 16),
        Wrap(spacing: 12, runSpacing: 12, children: [
          for (final tier in PriceTier.values)
            SizedBox(
              width: 200,
              child: box(Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tierLabel(t, tier),
                      style: const TextStyle(color: Brand.muted)),
                  const SizedBox(height: 4),
                  Text(
                      v.tierPrices[tier] == null
                          ? '—'
                          : context.dzd(v.tierPrices[tier]!),
                      style: const TextStyle(
                          fontSize: 22, fontWeight: FontWeight.w700)),
                  if (v.tierPrices[tier] != null && cost != null && cost > 0)
                    Text(
                      '${t['profit']} ${context.dzd(v.tierPrices[tier]! - cost)} • '
                      '${((v.tierPrices[tier]! - cost) * 100 / cost).toStringAsFixed(0)}%',
                      style: TextStyle(
                          fontSize: 13,
                          color: v.tierPrices[tier]! < cost
                              ? Brand.danger
                              : Brand.primary),
                    ),
                ],
              )),
            ),
        ]),
        const SizedBox(height: 16),
        if (suggested != null)
          box(
            color: Brand.ink,
            Row(children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t['suggestedPrice'],
                          style: const TextStyle(color: Brand.sidebarText)),
                      Text(context.dzd(suggested),
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 26,
                              fontWeight: FontWeight.w700)),
                      Text(
                          '${t['suggestedHint']}: ${context.dzd(highest!.unitCostCentimes)} + ${v.product.marginPercent.toStringAsFixed(0)}%',
                          style: const TextStyle(
                              color: Brand.sidebarText, fontSize: 13)),
                    ]),
              ),
              if (v.tierPrices[PriceTier.retail] != suggested)
                FilledButton(
                  style: FilledButton.styleFrom(
                      backgroundColor: Brand.accent,
                      foregroundColor: Brand.ink),
                  onPressed: () => _applySuggested(suggested),
                  child: Text(t['applyToRetail']),
                ),
            ]),
          ),
        const SizedBox(height: 16),
        Text(t['supplierPrices'],
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        if (best != null)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
                color: const Color(0xFFE7F3EE),
                borderRadius: BorderRadius.circular(12)),
            child: Text(
                '${t['bestPrice']}: ${best.supplierName} ${context.dzd(best.unitCostCentimes)}',
                style: const TextStyle(
                    fontWeight: FontWeight.w700, color: Color(0xFF0B4F39))),
          ),
        if (suppliers.isEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(t['noSuppliers'],
                style: const TextStyle(color: Brand.muted)),
          ),
        for (final s in suppliers)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: CircleAvatar(
              backgroundColor: s.id == best?.supplierId
                  ? Brand.primary
                  : const Color(0xFFE4ECE8),
              foregroundColor:
                  s.id == best?.supplierId ? Colors.white : Brand.ink,
              child: Text(s.name.isEmpty ? '?' : s.name.substring(0, 1)),
            ),
            title: Text(s.name),
            subtitle: s.id == highest?.supplierId &&
                    v.supplierPrices.length > 1
                ? Text(t['highestCost'],
                    style: const TextStyle(color: Color(0xFF7A4B00)))
                : null,
            trailing: Text(
              priceBySupplier[s.id] == null
                  ? '—'
                  : context.dzd(priceBySupplier[s.id]!),
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            onTap: locked ? null : () => _setPrice(s, priceBySupplier[s.id]),
          ),
        const SizedBox(height: 16),
        box(Column(children: [
          _kv(t['lastPurchase'],
              v.product.lastPurchaseAt == null
                  ? '—'
                  : '${fmtDate(v.product.lastPurchaseAt)} • ${context.dzd(v.product.lastPurchaseCostCentimes ?? 0)}'),
          const SizedBox(height: 8),
          _kv(t['lastSale'],
              v.product.lastSaleAt == null
                  ? '—'
                  : '${fmtDate(v.product.lastSaleAt)} • ${context.dzd(v.product.lastSalePriceCentimes ?? 0)}'),
        ])),
      ]),
    );
  }

  Widget _kv(String k, String v) => Row(children: [
        Expanded(child: Text(k, style: const TextStyle(color: Brand.muted))),
        Text(v, style: const TextStyle(fontWeight: FontWeight.w600)),
      ]);
}

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../data/database.dart';
import '../../domain/money.dart';
import '../../domain/pricing.dart';
import '../../services/catalog_service.dart';
import '../common.dart';
import '../../services/print_service.dart';
import '../inventory/stock_dialogs.dart';
import '../print/print_ui.dart';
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
  List<StockMovement> moves = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = ServicesScope.of(context);
    final v = await s.catalog.productView(widget.productId);
    final sup = await s.catalog.suppliers();
    final mv = await s.inventory.movementsOf(widget.productId);
    if (!mounted) return;
    setState(() {
      view = v;
      suppliers = sup;
      moves = mv;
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

  /// Deletes a product never used; otherwise explains to archive it.
  Future<void> _delete(ProductView v) async {
    final t = context.t;
    final catalog = ServicesScope.of(context).catalog;
    if (await catalog.hasHistory(v.product.id)) {
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (d) => AlertDialog(
            title: Text(t['cannotDelete']),
            content: Text(t['cannotDeleteBody']),
            actions: [TextButton(onPressed: () => Navigator.pop(d), child: Text(t['ok']))],
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    if (!await confirmDialog(context,
        title: t['deleteProduct'], body: t['deleteProductBody'], ok: t['deleteProduct'])) {
      return;
    }
    try {
      await catalog.deleteProduct(v.product.id);
      if (mounted) {
        context.toast(t['deleted']);
        Navigator.pop(context);
      }
    } on ProductHasHistoryException {
      if (mounted) context.toast(t['cannotDeleteBody']);
    }
  }

  /// A picture from the gallery or the camera, copied into the app's folder.
  Future<void> _addImage(ProductView v) async {
    final t = context.t;
    final catalog = ServicesScope.of(context).catalog;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (c) => SafeArea(
        child: Wrap(children: [
          ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(t['fromGallery']),
              onTap: () => Navigator.pop(c, ImageSource.gallery)),
          ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(t['fromCamera']),
              onTap: () => Navigator.pop(c, ImageSource.camera)),
        ]),
      ),
    );
    if (source == null) return;
    try {
      final img = await ImagePicker().pickImage(source: source, maxWidth: 1600, imageQuality: 85);
      if (img == null) return;
      final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/product_images');
      await dir.create(recursive: true);
      final dot = img.path.lastIndexOf('.');
      final ext = dot >= 0 ? img.path.substring(dot) : '.jpg';
      final file = File('${dir.path}/${v.product.id}-${DateTime.now().millisecondsSinceEpoch}$ext');
      await File(img.path).copy(file.path);
      await catalog.addImage(v.product.id, file.path);
      _load();
    } on TooManyImagesException {
      if (mounted) context.toast(t['tooManyImages']);
    } catch (e) {
      if (mounted) context.toast('${t['saveFailed']}: $e');
    }
  }

  Widget _images(ProductView v) {
    final t = context.t;
    if (v.images.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 96,
      child: ListView(scrollDirection: Axis.horizontal, children: [
        for (final img in v.images)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: GestureDetector(
              onTap: () async {
                await ServicesScope.of(context).catalog.setMainImage(v.product.id, img.id);
                _load();
              },
              onLongPress: () async {
                if (await confirmDialog(context,
                    title: t['removeImage'], body: t['removeImageBody'], ok: t['remove'])) {
                  if (!mounted) return;
                  await ServicesScope.of(context).catalog.removeImage(img.id);
                  _load();
                }
              },
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(
                      color: img.isMain ? Brand.primary : Brand.border, width: img.isMain ? 3 : 1),
                  borderRadius: BorderRadius.circular(10),
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.file(File(img.localPath),
                    width: 96,
                    height: 96,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) =>
                        const SizedBox(width: 96, height: 96, child: Icon(Icons.broken_image_outlined))),
              ),
            ),
          ),
      ]),
    );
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
          PopupMenuButton<String>(
            key: const Key('productMenu'),
            onSelected: (a) {
              if (a == 'delete') _delete(v);
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                  key: const Key('deleteProduct'), value: 'delete', child: Text(t['deleteProduct'])),
            ],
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
        if ((v.product.reference ?? '').isNotEmpty || (v.product.category ?? '').isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text([
              if ((v.product.reference ?? '').isNotEmpty) '${t['reference']}: ${v.product.reference}',
              if ((v.product.category ?? '').isNotEmpty) '${t['category']}: ${v.product.category}',
            ].join('  ·  '), style: const TextStyle(color: Brand.muted)),
          ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (v.barcodes.isEmpty)
            FilledButton.tonalIcon(
              key: const Key('generateBarcode'),
              onPressed: () async {
                await ServicesScope.of(context).catalog.generateBarcode(v.product.id);
                _load();
              },
              icon: const Icon(Icons.qr_code_2),
              label: Text(t['generateBarcode']),
            ),
          if (v.barcodes.isNotEmpty)
            OutlinedButton.icon(
              key: const Key('printLabel'),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => LabelPage(items: [
                        for (final c in v.barcodes)
                          LabelItem(
                              code: c,
                              name: name,
                              priceCentimes: v.tierPrices[PriceTier.retail]),
                      ]))),
              icon: const Icon(Icons.print_outlined),
              label: Text(t['printLabels']),
            ),
          OutlinedButton.icon(
            key: const Key('addImage'),
            onPressed: () => _addImage(v),
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: Text(t['addImage']),
          ),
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
        const SizedBox(height: 12),
        _images(v),
        if (moves.isNotEmpty) ...[
          const SizedBox(height: 12),
          ExpansionTile(
            key: const Key('movements'),
            tilePadding: EdgeInsets.zero,
            title: Text('${t['stockMovements']} (${moves.length})',
                style: const TextStyle(fontWeight: FontWeight.w700)),
            children: [
              for (final m in moves)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(m.qty >= 0 ? Icons.south_west : Icons.north_east,
                      color: m.qty >= 0 ? Brand.primary : Brand.danger),
                  title: Text(t['mv_${m.kind}']),
                  subtitle: Text(
                      '${fmtDate(m.at)} ${m.at.hour.toString().padLeft(2, '0')}:${m.at.minute.toString().padLeft(2, '0')}'),
                  trailing: Text(m.qty > 0 ? '+${m.qty}' : '${m.qty}',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
            ],
          ),
        ],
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

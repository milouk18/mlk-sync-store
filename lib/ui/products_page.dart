import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/i18n.dart';
import '../data/repo.dart';
import 'widgets.dart';

class ProductsPage extends StatefulWidget {
  const ProductsPage({super.key});

  @override
  State<ProductsPage> createState() => _ProductsPageState();
}

class _ProductsPageState extends State<ProductsPage> {
  List<Product> list = [];
  String q = '';
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await Repo.products(q);
    if (!mounted) return;
    setState(() {
      list = l;
      loading = false;
    });
  }

  Future<void> _open([Product? p]) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ProductEditor(productId: p?.id),
    ));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        PageHeader(title: tr('products'), actions: [
          FilledButton.icon(
            onPressed: () => _open(),
            icon: const Icon(Icons.add),
            label: Text(tr('add')),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: TextField(
            decoration: InputDecoration(
                hintText: tr('search'), prefixIcon: const Icon(Icons.search)),
            onChanged: (v) {
              q = v;
              _load();
            },
          ),
        ),
        Expanded(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : list.isEmpty
                  ? const EmptyView(icon: Icons.inventory_2_outlined)
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 16),
                      itemCount: list.length,
                      itemBuilder: (_, i) {
                        final p = list[i];
                        final cheapest = p.cheapestSupplier == null
                            ? ''
                            : '\n${tr('cheapest_supplier')}: ${p.cheapestSupplier} (${money(p.minCost ?? 0)})';
                        return Card(
                          margin: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 4),
                          child: ListTile(
                            isThreeLine: true,
                            onTap: () => _open(p),
                            leading: CircleAvatar(
                              backgroundColor: p.isLow
                                  ? Colors.orange
                                  : cs.primaryContainer,
                              foregroundColor:
                                  p.isLow ? Colors.white : cs.onPrimaryContainer,
                              child: Text(numText(p.stock),
                                  style: const TextStyle(fontSize: 12)),
                            ),
                            title: Text(p.name,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600)),
                            subtitle: Text(
                              '${tr('price_retail')}: ${money(p.priceRetail)}$cheapest\n'
                              '${tr('last_purchase')}: ${fmtDate(p.lastPurchaseAt)}  •  ${tr('last_sale')}: ${fmtDate(p.lastSaleAt)}',
                            ),
                            trailing: p.isLow
                                ? const Icon(Icons.warning_amber,
                                    color: Colors.orange)
                                : null,
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}

class ProductEditor extends StatefulWidget {
  final int? productId;
  const ProductEditor({super.key, this.productId});

  @override
  State<ProductEditor> createState() => _ProductEditorState();
}

class _ProductEditorState extends State<ProductEditor> {
  final _form = GlobalKey<FormState>();
  Product product = Product();
  List<SupplierPrice> prices = [];
  bool loading = true;

  final name = TextEditingController();
  final barcode = TextEditingController();
  final category = TextEditingController();
  final unit = TextEditingController();
  final stock = TextEditingController(text: '0');
  final minStock = TextEditingController(text: '0');
  final retail = TextEditingController(text: '0');
  final semi = TextEditingController(text: '0');
  final wholesale = TextEditingController(text: '0');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.productId != null || product.id != null) {
      final p = await Repo.product(product.id ?? widget.productId!);
      if (p != null) {
        product = p;
        prices = await Repo.supplierPrices(p.id!);
        name.text = p.name;
        barcode.text = p.barcode;
        category.text = p.category;
        unit.text = p.unit;
        stock.text = numText(p.stock);
        minStock.text = numText(p.minStock);
        retail.text = numText(p.priceRetail);
        semi.text = numText(p.priceSemi);
        wholesale.text = numText(p.priceWholesale);
      }
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    product
      ..name = name.text.trim()
      ..barcode = barcode.text.trim()
      ..category = category.text.trim()
      ..unit = unit.text.trim()
      ..stock = parseNum(stock.text)
      ..minStock = parseNum(minStock.text)
      ..priceRetail = parseNum(retail.text)
      ..priceSemi = parseNum(semi.text)
      ..priceWholesale = parseNum(wholesale.text);
    await Repo.saveProduct(product);
    await _load();
    if (mounted) toast(context, tr('saved'));
  }

  double? get _maxCost =>
      prices.isEmpty ? null : prices.map((e) => e.cost).reduce((a, b) => a > b ? a : b);

  void _suggest() {
    final base = _maxCost;
    if (base == null) return;
    final s = AppScope.of(context);
    double r(double m) => (base * (1 + m / 100)).roundToDouble();
    setState(() {
      retail.text = numText(r(s.marginRetail));
      semi.text = numText(r(s.marginSemi));
      wholesale.text = numText(r(s.marginWholesale));
    });
  }

  String _marginOf(TextEditingController c) {
    final base = _maxCost;
    if (base == null || base <= 0) return '';
    final m = (parseNum(c.text) - base) / base * 100;
    return '${tr('margin')}: ${m.toStringAsFixed(1)}%';
  }

  Future<void> _addSupplierPrice() async {
    final sups = await Repo.suppliers();
    if (!mounted) return;
    if (sups.isEmpty) {
      toast(context, tr('no_suppliers'));
      return;
    }
    final res = await showDialog<(int, double)>(
      context: context,
      builder: (_) => _SupplierPriceDialog(suppliers: sups),
    );
    if (res == null) return;
    await Repo.setSupplierPrice(product.id!, res.$1, res.$2);
    _load();
  }

  Future<void> _purchase() async {
    final sups = await Repo.suppliers();
    if (!mounted) return;
    final res = await showDialog<(int?, double, double)>(
      context: context,
      builder: (_) => _PurchaseDialog(suppliers: sups, prices: prices),
    );
    if (res == null) return;
    await Repo.purchase(product.id!, res.$1, res.$2, res.$3);
    await _load();
    if (mounted) toast(context, tr('purchase_saved'));
  }

  Widget _num(TextEditingController c, String label, {String? helper}) =>
      SizedBox(
        width: 200,
        child: TextFormField(
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: label, helperText: helper),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final saved = product.id != null;
    final maxCost = _maxCost;
    return Scaffold(
      appBar: AppBar(
        title: Text(saved ? product.name : tr('new_product')),
        actions: [
          if (saved)
            IconButton(
              tooltip: tr('delete'),
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                if (await confirmDelete(context)) {
                  await Repo.deleteProduct(product.id!);
                  if (context.mounted) Navigator.pop(context);
                }
              },
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.save),
              label: Text(tr('save')),
            ),
          ),
        ],
      ),
      body: AppBackground(
        child: loading
            ? const Center(child: CircularProgressIndicator())
            : Form(
                key: _form,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Wrap(spacing: 12, runSpacing: 12, children: [
                      SizedBox(
                        width: 412,
                        child: TextFormField(
                          controller: name,
                          decoration: InputDecoration(labelText: tr('name')),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? tr('required')
                              : null,
                        ),
                      ),
                      SizedBox(
                        width: 200,
                        child: TextFormField(
                          controller: barcode,
                          decoration: InputDecoration(
                              labelText: tr('barcode'),
                              prefixIcon: const Icon(Icons.qr_code)),
                        ),
                      ),
                      SizedBox(
                        width: 200,
                        child: TextFormField(
                            controller: category,
                            decoration:
                                InputDecoration(labelText: tr('category'))),
                      ),
                      SizedBox(
                        width: 200,
                        child: TextFormField(
                            controller: unit,
                            decoration: InputDecoration(labelText: tr('unit'))),
                      ),
                      _num(stock, tr('stock')),
                      _num(minStock, tr('min_stock')),
                    ]),
                    const SizedBox(height: 20),
                    Wrap(spacing: 12, runSpacing: 12, children: [
                      _num(retail, tr('price_retail'), helper: _marginOf(retail)),
                      _num(semi, tr('price_semi'), helper: _marginOf(semi)),
                      _num(wholesale, tr('price_wholesale'),
                          helper: _marginOf(wholesale)),
                    ]),
                    if (maxCost != null) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: OutlinedButton.icon(
                          onPressed: _suggest,
                          icon: const Icon(Icons.auto_awesome),
                          label: Text(
                              '${tr('suggest_prices')} (${money(maxCost)})'),
                        ),
                      ),
                    ],
                    if (saved) ...[
                      const SizedBox(height: 16),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Wrap(
                            spacing: 24,
                            runSpacing: 8,
                            children: [
                              Text('${tr('last_purchase')}: ${fmtDate(product.lastPurchaseAt)}'),
                              Text('${tr('last_sale')}: ${fmtDate(product.lastSaleAt)}'),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Row(children: [
                      Expanded(
                        child: Text(tr('supplier_prices'),
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold)),
                      ),
                      if (saved) ...[
                        TextButton.icon(
                          onPressed: _purchase,
                          icon: const Icon(Icons.add_shopping_cart),
                          label: Text(tr('purchase')),
                        ),
                        TextButton.icon(
                          onPressed: _addSupplierPrice,
                          icon: const Icon(Icons.add),
                          label: Text(tr('add_supplier_price')),
                        ),
                      ],
                    ]),
                    if (!saved)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(tr('save_first'),
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.outline)),
                      ),
                    for (final sp in prices)
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.local_shipping_outlined),
                          title: Text(sp.supplierName),
                          subtitle: Text(money(sp.cost)),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (sp == prices.first)
                                Chip(
                                  label: Text(tr('cheapest')),
                                  backgroundColor:
                                      Colors.green.withValues(alpha: 0.2),
                                ),
                              if (prices.length > 1 && sp == prices.last)
                                Chip(
                                  label: Text(tr('highest')),
                                  backgroundColor:
                                      Colors.red.withValues(alpha: 0.15),
                                ),
                              IconButton(
                                icon: const Icon(Icons.close),
                                onPressed: () async {
                                  await Repo.removeSupplierPrice(sp.id);
                                  _load();
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _SupplierPriceDialog extends StatefulWidget {
  final List<Supplier> suppliers;
  const _SupplierPriceDialog({required this.suppliers});

  @override
  State<_SupplierPriceDialog> createState() => _SupplierPriceDialogState();
}

class _SupplierPriceDialogState extends State<_SupplierPriceDialog> {
  late int supplierId = widget.suppliers.first.id!;
  final cost = TextEditingController();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('add_supplier_price')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButton<int>(
            isExpanded: true,
            value: supplierId,
            items: [
              for (final s in widget.suppliers)
                DropdownMenuItem(value: s.id, child: Text(s.name)),
            ],
            onChanged: (v) => setState(() => supplierId = v ?? supplierId),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: cost,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: tr('cost')),
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(tr('cancel'))),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, (supplierId, parseNum(cost.text))),
          child: Text(tr('save')),
        ),
      ],
    );
  }
}

class _PurchaseDialog extends StatefulWidget {
  final List<Supplier> suppliers;
  final List<SupplierPrice> prices;
  const _PurchaseDialog({required this.suppliers, required this.prices});

  @override
  State<_PurchaseDialog> createState() => _PurchaseDialogState();
}

class _PurchaseDialogState extends State<_PurchaseDialog> {
  int? supplierId;
  final qty = TextEditingController(text: '1');
  final cost = TextEditingController();

  @override
  void initState() {
    super.initState();
    // اقتراح أرخص مورد تلقائياً
    if (widget.prices.isNotEmpty) {
      supplierId = widget.prices.first.supplierId;
      cost.text = numText(widget.prices.first.cost);
    } else if (widget.suppliers.isNotEmpty) {
      supplierId = widget.suppliers.first.id;
    }
  }

  void _onSupplier(int? id) {
    setState(() {
      supplierId = id;
      for (final p in widget.prices) {
        if (p.supplierId == id) cost.text = numText(p.cost);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('purchase')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.prices.isNotEmpty)
            ListTile(
              dense: true,
              leading: const Icon(Icons.recommend, color: Colors.green),
              title: Text(
                  '${tr('cheapest_supplier')}: ${widget.prices.first.supplierName}'),
              subtitle: Text(money(widget.prices.first.cost)),
            ),
          if (widget.suppliers.isNotEmpty)
            DropdownButton<int>(
              isExpanded: true,
              value: supplierId,
              hint: Text(tr('choose_supplier')),
              items: [
                for (final s in widget.suppliers)
                  DropdownMenuItem(value: s.id, child: Text(s.name)),
              ],
              onChanged: _onSupplier,
            ),
          const SizedBox(height: 12),
          TextField(
            controller: qty,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: tr('qty')),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: cost,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: tr('cost')),
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(tr('cancel'))),
        FilledButton(
          onPressed: () {
            final q = parseNum(qty.text);
            if (q <= 0) return;
            Navigator.pop(context, (supplierId, q, parseNum(cost.text)));
          },
          child: Text(tr('save')),
        ),
      ],
    );
  }
}

import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../domain/barcode.dart';
import '../../domain/digits.dart';
import '../../domain/money.dart';
import '../../domain/pricing.dart';
import '../../services/catalog_service.dart';
import '../../services/purchase_service.dart';
import '../common.dart';
import '../scan/barcode_scan_page.dart';
import '../services_scope.dart';
import '../theme.dart';

class _PLine {
  _PLine(this.view, int? cost)
      : cost = TextEditingController(
            text: cost == null ? '' : dzdInput(cost));
  final ProductView view;
  final qty = TextEditingController(text: '1');
  final TextEditingController cost;
  DateTime? expiresOn;

  int get q => parseQty(qty.text) ?? 0;
  int? get c => parseDzd(cost.text);
}

/// Purchase invoice: shows the cheapest supplier for each product and the
/// expected profit before saving.
class PurchasePage extends StatefulWidget {
  const PurchasePage({super.key});

  @override
  State<PurchasePage> createState() => _PurchasePageState();
}

class _PurchasePageState extends State<PurchasePage> {
  List<Supplier> suppliers = [];
  String? supplierId;
  final lines = <_PLine>[];
  final scan = TextEditingController();
  bool busy = false;

  @override
  void initState() {
    super.initState();
    _loadSuppliers();
  }

  Future<void> _loadSuppliers() async {
    final s = await ServicesScope.of(context).catalog.suppliers();
    if (mounted) setState(() => suppliers = s);
  }

  int? _defaultCost(ProductView v) {
    for (final p in v.supplierPrices) {
      if (p.supplierId == supplierId) return p.unitCostCentimes;
    }
    return v.best?.unitCostCentimes ?? v.product.lastPurchaseCostCentimes;
  }

  void _add(ProductView v) {
    if (lines.any((l) => l.view.product.id == v.product.id)) return;
    setState(() => lines.add(_PLine(v, _defaultCost(v))));
  }

  Future<void> _onScan(String text) async {
    final q = text.trim();
    if (q.isEmpty) return;
    final catalog = ServicesScope.of(context).catalog;
    var v = await catalog.findByBarcode(q);
    if (v == null) {
      final found = await catalog.searchProducts(q, limit: 2);
      if (found.length == 1) v = found.first;
    }
    if (!mounted) return;
    if (v == null) {
      context.toast('${context.t['notFound']}: ${normalizeBarcode(q)}');
    } else {
      _add(v);
    }
    scan.clear();
  }

  Future<void> _pickExpiry(_PLine l) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: l.expiresOn ?? now.add(const Duration(days: 30)),
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 10),
    );
    if (d != null) setState(() => l.expiresOn = d);
  }

  Future<void> _save() async {
    final t = context.t;
    if (busy) return; // a second tap while saving: one invoice only
    if (supplierId == null) return context.toast(t['chooseSupplier']);
    if (lines.isEmpty) return context.toast(t['addLine']);
    for (final l in lines) {
      if (l.q <= 0 || l.c == null) return context.toast(t['required']);
      if (l.view.product.tracksExpiry && l.expiresOn == null) {
        return context.toast(
            '${t['needExpiry']}: ${l.view.nameFor(context.lang)}');
      }
    }
    setState(() => busy = true);
    try {
      await ServicesScope.of(context).purchases.recordPurchase(
            supplierId: supplierId!,
            lines: [
              for (final l in lines)
                PurchaseLineInput(l.view.product.id, l.q, l.c!,
                    expiresOn: l.expiresOn),
            ],
          );
      if (!mounted) return;
      context.toast(t['purchaseSaved']);
      setState(() => lines.clear());
    } on MissingExpiryException {
      if (mounted) context.toast(t['needExpiry']);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    var total = 0;
    var profit = 0;
    var pricedCost = 0;
    for (final l in lines) {
      final c = l.c ?? 0;
      total += c * l.q;
      final retail = l.view.tierPrices[PriceTier.retail];
      if (retail != null) {
        profit += (retail - c) * l.q;
        pricedCost += c * l.q;
      }
    }

    return Column(children: [
      Expanded(
        child: ListView(padding: const EdgeInsets.all(14), children: [
          DropdownButtonHideUnderline(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                  color: Brand.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Brand.border)),
              child: DropdownButton<String>(
                isExpanded: true,
                value: supplierId,
                hint: Text(suppliers.isEmpty
                    ? t['noSuppliers']
                    : t['chooseSupplier']),
                items: [
                  for (final s in suppliers)
                    DropdownMenuItem(value: s.id, child: Text(s.name)),
                ],
                onChanged: (v) => setState(() => supplierId = v),
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: scan,
            decoration: InputDecoration(
              hintText: t['scanHint'],
              prefixIcon: const Icon(Icons.add_shopping_cart),
              suffixIcon: cameraScanAvailable ? ScanBarcodeButton(onCode: _onScan) : null,
            ),
            onSubmitted: _onScan,
          ),
          const SizedBox(height: 12),
          for (final l in lines) _lineCard(l),
        ]),
      ),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        decoration: BoxDecoration(
          color: Brand.surface,
          border: Border(top: BorderSide(color: Brand.border)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
                child: Text(t['total'],
                    style: TextStyle(color: Brand.muted))),
            Text(context.dzd(total),
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 4),
          Row(children: [
            Expanded(
                child: Text(t['expectedProfit'],
                    style: TextStyle(color: Brand.muted))),
            Text(
              pricedCost == 0
                  ? '—'
                  : '${context.dzd(profit)} • ${(profit * 100 / pricedCost).toStringAsFixed(0)}%',
              style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: profit < 0 ? Brand.danger : Brand.primary),
            ),
          ]),
          const SizedBox(height: 10),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: busy ? null : _save,
            child: Text(t['savePurchase'],
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
        ]),
      ),
    ]);
  }

  Widget _lineCard(_PLine l) {
    final t = context.t;
    final v = l.view;
    final best = v.best;
    final cost = l.c;
    final retail = v.tierPrices[PriceTier.retail];
    final saving = best != null && cost != null && best.unitCostCentimes < cost
        ? (cost - best.unitCostCentimes) * l.q
        : 0;
    final below = retail != null && cost != null && retail < cost;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: below ? const Color(0xFFFDF1F0) : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(v.nameFor(context.lang),
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 16)),
            ),
            IconButton(
              tooltip: t['cancel'],
              icon: const Icon(Icons.close),
              onPressed: () => setState(() => lines.remove(l)),
            ),
          ]),
          if (best != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '${t['bestPrice']}: ${best.supplierName} ${context.dzd(best.unitCostCentimes)}'
                '${saving > 0 ? ' (−${context.dzd(saving)})' : ''}',
                style: const TextStyle(color: Color(0xFF0B4F39), fontSize: 13),
              ),
            ),
          Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SizedBox(
              width: 110,
              child: TextField(
                controller: l.qty,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: t['qty']),
                onChanged: (_) => setState(() {}),
              ),
            ),
            SizedBox(
              width: 140,
              child: TextField(
                controller: l.cost,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: t['cost']),
                onChanged: (_) => setState(() {}),
              ),
            ),
            if (v.product.tracksExpiry)
              OutlinedButton.icon(
                onPressed: () => _pickExpiry(l),
                icon: const Icon(Icons.event),
                label: Text(l.expiresOn == null
                    ? t['expiresOn']
                    : fmtDate(l.expiresOn)),
              ),
          ]),
          const SizedBox(height: 8),
          if (below)
            Text('${t['belowCostWarn']} (${context.dzd(retail)})',
                style: const TextStyle(color: Brand.danger, fontSize: 13))
          else if (retail != null && cost != null && cost > 0)
            Text(
              '${t['profit']}: ${context.dzd(retail - cost)} • '
              '${((retail - cost) * 100 / cost).toStringAsFixed(0)}% • '
              '${context.dzd((retail - cost) * l.q)}',
              style: TextStyle(color: Brand.primary, fontSize: 13),
            ),
        ]),
      ),
    );
  }
}

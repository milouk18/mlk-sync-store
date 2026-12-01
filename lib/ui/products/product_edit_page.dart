import 'package:flutter/material.dart';

import '../../domain/money.dart';
import '../../domain/pricing.dart';
import '../../services/catalog_service.dart';
import '../common.dart';
import '../scan/barcode_scan_page.dart';
import '../services_scope.dart';

/// Create a product, or edit [view] when given. Pops with the product id.
///
/// On a phone linked to the shop computer, an existing product's prices and
/// settings are managed on the computer: only its names and barcode are
/// editable here (they reach the computer by themselves).
class ProductEditPage extends StatefulWidget {
  const ProductEditPage({super.key, this.view, this.initialBarcode});
  final ProductView? view;

  /// Code read by the scanner for a new product (kept as text).
  final String? initialBarcode;

  @override
  State<ProductEditPage> createState() => _ProductEditPageState();
}

class _ProductEditPageState extends State<ProductEditPage> {
  final _form = GlobalKey<FormState>();
  late final p = widget.view?.product;
  late final nameAr = TextEditingController(text: p?.nameAr ?? '');
  late final nameFr = TextEditingController(text: p?.nameFr ?? '');
  late final barcode = TextEditingController(
      text: widget.view?.barcodes.isNotEmpty == true
          ? widget.view!.barcodes.first
          : widget.initialBarcode ?? '');
  late final unit = TextEditingController(text: p?.unit ?? 'piece');
  late final minStock = TextEditingController(text: '${p?.minStock ?? 0}');
  late final margin = TextEditingController(
      text: (p?.marginPercent ?? 20).toStringAsFixed(0));
  late bool tracksExpiry = p?.tracksExpiry ?? false;
  late final prices = {
    for (final tier in PriceTier.values)
      tier: TextEditingController(
          text: widget.view?.tierPrices[tier] == null
              ? ''
              : (widget.view!.tierPrices[tier]! / 100).toStringAsFixed(0)),
  };
  bool saving = false;

  /// Linked phone editing an existing product: names and barcode only.
  bool get _namesOnly =>
      p != null && ServicesScope.of(context).catalogLocked;

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => saving = true);
    final t = context.t;
    final services = ServicesScope.of(context);
    final keep = _namesOnly;
    final input = ProductInput(
      id: p?.id,
      nameAr: nameAr.text.trim(),
      nameFr: nameFr.text.trim().isEmpty ? null : nameFr.text.trim(),
      unit: keep ? p!.unit : (unit.text.trim().isEmpty ? 'piece' : unit.text.trim()),
      minStock: keep ? p!.minStock : int.tryParse(minStock.text.trim()) ?? 0,
      marginPercent: keep
          ? p!.marginPercent
          : double.tryParse(margin.text.trim().replaceAll(',', '.')) ?? 20,
      tracksExpiry: keep ? p!.tracksExpiry : tracksExpiry,
      barcodes: [
        ...?widget.view?.barcodes.skip(1),
        if (barcode.text.trim().isNotEmpty) barcode.text.trim(),
      ],
      tierPrices: keep
          ? widget.view!.tierPrices
          : {
              for (final e in prices.entries)
                if (parseDzd(e.value.text) != null) e.key: parseDzd(e.value.text)!,
            },
    );
    try {
      final String id;
      if (p == null) {
        id = await services.inventory.createProduct(input);
      } else {
        await services.inventory.updateProduct(input);
        id = p!.id;
      }
      services.changed();
      if (mounted) {
        if (services.catalogLocked) context.toast(t['savedPendingSync']);
        Navigator.pop(context, id);
      }
    } on DuplicateBarcodeException {
      if (mounted) {
        setState(() => saving = false);
        context.toast(t['duplicateBarcode']);
      }
    }
  }

  Future<void> _scanBarcode() async {
    final code = await scanOneCode(context);
    if (code != null && mounted) setState(() => barcode.text = code);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    Widget field(TextEditingController c, String label,
            {bool required = false, TextInputType? type, double width = 260}) =>
        SizedBox(
          width: width,
          child: TextFormField(
            controller: c,
            keyboardType: type,
            decoration: InputDecoration(labelText: label),
            validator: required
                ? (v) => (v == null || v.trim().isEmpty) ? t['required'] : null
                : null,
          ),
        );
    const money = TextInputType.numberWithOptions(decimal: true);
    final names = _namesOnly;

    return Scaffold(
      appBar: AppBar(
        title: Text(p == null ? t['addProduct'] : t['edit']),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: FilledButton(
                onPressed: saving ? null : _save, child: Text(t['save'])),
          ),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Wrap(spacing: 12, runSpacing: 12, children: [
            field(nameAr, t['name'], required: true, width: 400),
            field(nameFr, t['nameFr'], width: 400),
            Row(mainAxisSize: MainAxisSize.min, children: [
              field(barcode, t['barcode']),
              if (cameraScanAvailable)
                IconButton(
                  tooltip: t['scanCamera'],
                  icon: const Icon(Icons.qr_code_scanner),
                  onPressed: _scanBarcode,
                ),
            ]),
            if (!names)
              field(unit, t['unit'], width: 160),
            if (!names)
              field(minStock, t['minStock'], type: TextInputType.number, width: 160),
            if (!names) field(margin, t['margin'], type: money, width: 160),
          ]),
          if (names)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(t['catalogOnComputer'], style: const TextStyle(color: Colors.black54)),
            ),
          if (!names) ...[
            const SizedBox(height: 20),
            Wrap(spacing: 12, runSpacing: 12, children: [
              for (final tier in PriceTier.values)
                field(prices[tier]!, tierLabel(t, tier), type: money, width: 200),
            ]),
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(t['tracksExpiry']),
              value: tracksExpiry,
              onChanged: (v) => setState(() => tracksExpiry = v),
            ),
          ],
        ]),
      ),
    );
  }
}

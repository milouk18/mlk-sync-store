import 'package:flutter/material.dart';

import '../../domain/barcode.dart';
import '../../domain/digits.dart';
import '../../domain/money.dart';
import '../../domain/pricing.dart';
import '../../services/catalog_service.dart';
import '../common.dart';
import '../scan/barcode_scan_page.dart';
import '../services_scope.dart';

/// Create a product, or edit [view] when given. Pops with the product id
/// once saved. [initialBarcode]: a code just scanned that is not in the
/// catalog yet.
class ProductEditPage extends StatefulWidget {
  const ProductEditPage({super.key, this.view, this.initialBarcode});
  final ProductView? view;
  final String? initialBarcode;

  @override
  State<ProductEditPage> createState() => _ProductEditPageState();
}

class _ProductEditPageState extends State<ProductEditPage> {
  final _form = GlobalKey<FormState>();
  late final p = widget.view?.product;
  late final nameAr = TextEditingController(text: p?.nameAr ?? '');
  late final nameFr = TextEditingController(text: p?.nameFr ?? '');
  late final reference = TextEditingController(text: p?.reference ?? '');
  late final category = TextEditingController(text: p?.category ?? '');

  /// Codes typed or scanned (generated internal codes are kept by the
  /// service and shown read-only).
  late final barcodes = <TextEditingController>[
    for (final c in widget.view?.barcodes ?? const <String>[])
      if (!isInternalCode(c)) TextEditingController(text: c),
    if (widget.initialBarcode != null) TextEditingController(text: widget.initialBarcode),
  ];
  late final generated = [
    for (final c in widget.view?.barcodes ?? const <String>[])
      if (isInternalCode(c)) c,
  ];
  late final unit = TextEditingController(text: p?.unit ?? 'piece');
  late final minStock = TextEditingController(text: '${p?.minStock ?? 0}');
  late final margin = TextEditingController(
      text: _percentText(p?.marginPercent ?? 20));
  late bool tracksExpiry = p?.tracksExpiry ?? false;
  late final prices = {
    for (final tier in PriceTier.values)
      tier: TextEditingController(
          text: widget.view?.tierPrices[tier] == null
              ? ''
              : dzdInput(widget.view!.tierPrices[tier]!)),
  };
  List<String> categories = const [];
  bool saving = false;

  @override
  void initState() {
    super.initState();
    if (barcodes.isEmpty) barcodes.add(TextEditingController());
    ServicesScope.of(context).catalog.categories().then((c) {
      if (mounted) setState(() => categories = c);
    });
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final t = context.t;
    final catalog = ServicesScope.of(context).catalog;
    // Same name already in the catalog: add it again only if wanted.
    final same = await catalog.sameName(nameAr.text, exceptId: p?.id);
    if (same.isNotEmpty && mounted) {
      final go = await confirmDialog(context,
          title: t['duplicateName'], body: '${t['duplicateNameBody']}: ${same.first.nameAr}', ok: t['saveAnyway']);
      if (!go) return;
    }
    if (!mounted) return;
    setState(() => saving = true);
    try {
      final id = await catalog.saveProduct(ProductInput(
            id: p?.id,
            nameAr: nameAr.text.trim(),
            nameFr: nameFr.text.trim().isEmpty ? null : nameFr.text.trim(),
            unit: unit.text.trim().isEmpty ? 'piece' : unit.text.trim(),
            minStock: parseQty(minStock.text) ?? 0,
            marginPercent: _parsePercent(margin.text) ?? 20,
            tracksExpiry: tracksExpiry,
            reference: reference.text,
            category: category.text,
            barcodes: [
              ...generated,
              for (final c in barcodes)
                if (normalizeBarcode(c.text).isNotEmpty) normalizeBarcode(c.text),
            ],
            tierPrices: {
              for (final e in prices.entries)
                if (parseDzd(e.value.text) != null) e.key: parseDzd(e.value.text)!,
            },
          ));
      if (mounted) Navigator.pop(context, id);
    } on DuplicateBarcodeException catch (e) {
      if (mounted) {
        setState(() => saving = false);
        context.toast('${t['duplicateBarcode']}: ${e.code}');
      }
    } catch (e) {
      if (mounted) {
        setState(() => saving = false);
        context.toast('${t['saveFailed']}: $e');
      }
    }
  }

  Widget _barcodeField(int i) {
    final t = context.t;
    final c = barcodes[i];
    return SizedBox(
      width: 320,
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: c,
        builder: (context, v, _) {
          final check = checkBarcode(v.text);
          return TextFormField(
            key: Key('barcodeField-$i'),
            controller: c,
            decoration: InputDecoration(
              labelText: '${t['barcode']} ${barcodes.length > 1 ? i + 1 : ''}',
              helperText: v.text.trim().isEmpty
                  ? null
                  : check == BarcodeCheck.valid
                      ? t['barcodeValid']
                      : check == BarcodeCheck.badChecksum
                          ? t['barcodeBadChecksum']
                          : null,
              helperStyle: TextStyle(
                  color: check == BarcodeCheck.badChecksum ? Colors.red.shade700 : Colors.green.shade700),
              suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                if (cameraScanAvailable)
                  ScanBarcodeButton(onCode: (code) => c.text = code),
                IconButton(
                  tooltip: t['remove'],
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() {
                    if (barcodes.length > 1) {
                      barcodes.removeAt(i);
                    } else {
                      c.clear();
                    }
                  }),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    Widget field(TextEditingController c, String label,
            {bool required = false, TextInputType? type, double width = 260, Key? key}) =>
        SizedBox(
          width: width,
          child: TextFormField(
            key: key,
            controller: c,
            keyboardType: type,
            decoration: InputDecoration(labelText: label),
            validator: required
                ? (v) => (v == null || v.trim().isEmpty) ? t['required'] : null
                : null,
          ),
        );
    const money = TextInputType.numberWithOptions(decimal: true);

    return Scaffold(
      appBar: AppBar(
        title: Text(p == null ? t['addProduct'] : t['edit']),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: FilledButton(
                key: const Key('saveProduct'),
                onPressed: saving ? null : _save,
                child: Text(t['save'])),
          ),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Wrap(spacing: 12, runSpacing: 12, children: [
            field(nameAr, t['name'], required: true, width: 400, key: const Key('nameAr')),
            field(nameFr, t['nameFr'], width: 400),
            field(reference, t['reference'], width: 200, key: const Key('reference')),
            SizedBox(
              width: 240,
              child: Autocomplete<String>(
                initialValue: TextEditingValue(text: category.text),
                optionsBuilder: (v) => categories
                    .where((c) => c.toLowerCase().contains(v.text.toLowerCase())),
                onSelected: (v) => category.text = v,
                fieldViewBuilder: (context, ctrl, focus, onSubmit) {
                  ctrl.addListener(() => category.text = ctrl.text);
                  return TextFormField(
                    key: const Key('category'),
                    controller: ctrl,
                    focusNode: focus,
                    decoration: InputDecoration(labelText: t['category']),
                  );
                },
              ),
            ),
            field(unit, t['unit'], width: 160),
            field(minStock, t['minStock'], type: TextInputType.number, width: 160),
            field(margin, t['margin'], type: money, width: 160),
          ]),
          const SizedBox(height: 20),
          Text(t['barcodes'], style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(spacing: 12, runSpacing: 12, children: [
            for (var i = 0; i < barcodes.length; i++) _barcodeField(i),
          ]),
          for (final g in generated)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('${t['internalCode']}: $g'),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const Key('addBarcode'),
              onPressed: () => setState(() => barcodes.add(TextEditingController())),
              icon: const Icon(Icons.add),
              label: Text(t['addBarcode']),
            ),
          ),
          const SizedBox(height: 12),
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
        ]),
      ),
    );
  }
}

/// 20 → «20», 12.5 → «12.5» (a margin with decimals is kept as typed).
String _percentText(double v) => v == v.roundToDouble()
    ? v.toStringAsFixed(0)
    : v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');

/// A margin typed by the user («20», «12,5», «١٢٫٥»); null when it is not
/// a number from 0 to 1000.
double? _parsePercent(String raw) {
  final v = double.tryParse(
      normalizeDigits(raw).replaceAll(RegExp(r'\s|%'), '').replaceAll(',', '.'));
  return v == null || !v.isFinite || v < 0 || v > 1000 ? null : v;
}

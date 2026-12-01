import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/database.dart';
import '../../domain/money.dart';
import '../../domain/payment.dart';
import '../../domain/pricing.dart';
import '../../services/catalog_service.dart';
import '../../services/sale_service.dart';
import '../../sync/sync_client.dart';
import '../../domain/barcode.dart';
import '../common.dart';
import '../scan/barcode_scan_page.dart';
import '../scan/scan_flow.dart';
import '../services_scope.dart';
import '../theme.dart';

class _Line {
  _Line(this.view);
  final ProductView view;
  int qty = 1;
}

/// The checkout screen, built for speed with a barcode scanner and keys:
/// F2 barcode, +/− qty, Delete remove line, F8 payment method, F9 confirm,
/// Esc clear.
class SalePage extends StatefulWidget {
  const SalePage({super.key});

  @override
  State<SalePage> createState() => _SalePageState();
}

class _SalePageState extends State<SalePage> {
  final scan = TextEditingController();
  final scanFocus = FocusNode(debugLabel: 'barcode');
  final cardRef = TextEditingController();
  final cashPart = TextEditingController();
  final lines = <_Line>[];
  int selected = -1;
  PriceTier tier = PriceTier.retail;
  PaymentMethod method = PaymentMethod.cash;
  List<Customer> customers = [];
  String? customerId;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    _loadCustomers();
  }

  @override
  void dispose() {
    scan.dispose();
    scanFocus.dispose();
    cardRef.dispose();
    cashPart.dispose();
    super.dispose();
  }

  Future<void> _loadCustomers() async {
    final c = await ServicesScope.of(context).sales.customers();
    if (mounted) setState(() => customers = c);
  }

  int priceOf(ProductView v) =>
      v.tierPrices[tier] ?? v.tierPrices[PriceTier.retail] ?? 0;

  bool belowCost(ProductView v) {
    final c = v.actualCostCentimes;
    return c != null && isBelowCost(sellCentimes: priceOf(v), costCentimes: c);
  }

  int get total => lines.fold(0, (a, l) => a + l.qty * priceOf(l.view));

  void _focusScan() => scanFocus.requestFocus();

  /// Text from the field (USB reader or typing): an exact barcode first
  /// (as text, leading zeros kept), else a name search.
  Future<void> _onScan(String text) async {
    final q = text.trim();
    if (q.isEmpty) return;
    final catalog = ServicesScope.of(context).catalog;
    final r = await lookupCode(catalog, q);
    ProductView? view;
    if (r is ScanFound) {
      view = r.view;
    } else if (r is ScanArchived) {
      if (mounted) context.toast(context.t['archivedProduct']);
    } else {
      final found = await catalog.searchProducts(q, limit: 2);
      if (found.length == 1) {
        view = found.first;
      } else if (mounted && _looksLikeBarcode(q)) {
        view = await offerNewProduct(context, cleanScannedCode(q));
      } else if (mounted) {
        context.toast(context.t['notFound']);
      }
    }
    if (!mounted) return;
    if (view != null) _add(view);
    scan.clear();
    _focusScan();
  }

  static bool _looksLikeBarcode(String s) => RegExp(r'^\d{6,}$').hasMatch(cleanScannedCode(s));

  /// Camera: stays open, adds one unit per new reading.
  Future<void> _scanWithCamera() async {
    final t = context.t;
    final catalog = ServicesScope.of(context).catalog;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => BarcodeScanPage(
        title: t['navSale'],
        onCode: (code) async {
          final r = await lookupCode(catalog, code);
          if (!mounted) return null;
          switch (r) {
            case ScanFound(:final view):
              _add(view);
              return '${t['added']}: ${view.nameFor(context.lang)}';
            case ScanArchived(:final view):
              return '${t['archivedProduct']}: ${view.nameFor(context.lang)}';
            case ScanUnknown(:final code):
              final v = await offerNewProduct(context, code);
              if (v == null || !mounted) return '${t['unknownCode']}: $code';
              _add(v);
              return '${t['added']}: ${v.nameFor(context.lang)}';
          }
        },
      ),
    ));
    _focusScan();
  }

  void _add(ProductView v) {
    setState(() {
      final i = lines.indexWhere((l) => l.view.product.id == v.product.id);
      if (i >= 0) {
        lines[i].qty++;
        selected = i;
      } else {
        lines.add(_Line(v));
        selected = lines.length - 1;
      }
    });
  }

  void _changeQty(int delta) {
    if (selected < 0 || selected >= lines.length) return;
    setState(() {
      lines[selected].qty += delta;
      if (lines[selected].qty <= 0) _removeAt(selected);
    });
  }

  void _removeAt(int i) {
    lines.removeAt(i);
    selected = lines.isEmpty ? -1 : (i >= lines.length ? lines.length - 1 : i);
  }

  void _removeSelected() {
    if (selected < 0) return;
    setState(() => _removeAt(selected));
  }

  void _cycleMethod() => setState(() => method =
      PaymentMethod.values[(method.index + 1) % PaymentMethod.values.length]);

  void _clear() {
    setState(() {
      lines.clear();
      selected = -1;
      cardRef.clear();
      cashPart.clear();
      method = PaymentMethod.cash;
      customerId = null;
    });
    scan.clear();
    _focusScan();
  }

  Payment? _payment() {
    final t = context.t;
    switch (method) {
      case PaymentMethod.cash:
        return Payment.cash(total);
      case PaymentMethod.card:
        return Payment.card(total,
            reference: cardRef.text.trim().isEmpty ? null : cardRef.text.trim());
      case PaymentMethod.debt:
        if (customerId == null) {
          context.toast(t['needCustomer']);
          return null;
        }
        return Payment.debt(total, customerId: customerId!);
      case PaymentMethod.mixed:
        final cash = parseDzd(cashPart.text) ?? 0;
        return Payment(
          method: PaymentMethod.mixed,
          cashCentimes: cash,
          cardCentimes: total - cash,
          cardReference:
              cardRef.text.trim().isEmpty ? null : cardRef.text.trim(),
        );
    }
  }

  Future<void> _confirm() async {
    final t = context.t;
    if (busy) return;
    if (lines.isEmpty) {
      context.toast(t['emptyCart']);
      _focusScan();
      return;
    }
    final payment = _payment();
    if (payment == null) return;

    var allowBelowCost = false;
    if (lines.any((l) => belowCost(l.view))) {
      allowBelowCost = await confirmDialog(context,
          title: t['belowCostTitle'],
          body: t['belowCostBody'],
          ok: t['sellAnyway']);
      if (!allowBelowCost || !mounted) return _focusScan();
    }

    setState(() => busy = true);
    final sales = ServicesScope.of(context).sales;
    final input = [
      for (final l in lines)
        SaleLineInput(l.view.product.id, l.qty, priceOf(l.view)),
    ];
    SaleResult? result;
    try {
      result = await sales.recordSale(
          lines: input, payment: payment, allowBelowCost: allowBelowCost);
    } on ExpiredBatchException {
      if (mounted &&
          await confirmDialog(context,
              title: t['expiredTitle'],
              body: t['expiredBody'],
              ok: t['sellAnyway'])) {
        result = await sales.recordSale(
            lines: input,
            payment: payment,
            allowBelowCost: allowBelowCost,
            allowExpired: true);
      }
    } on PaymentMismatchException {
      if (mounted) context.toast(t['paymentMismatch']);
    } on ArgumentError {
      if (mounted) context.toast(t['paymentMismatch']);
    }
    if (!mounted) return;
    setState(() => busy = false);
    if (result != null) {
      final client = ServicesScope.of(context).client;
      final linked = client?.status.value.linked ?? false;
      context.toast(result.negativeStockProductIds.isNotEmpty
          ? t['negativeStock']
          : linked
              ? t['saleSavedPending']
              : t['saleSaved']);
      _clear();
      if (client != null && linked) unawaited(_announceSync(client, result.saleId));
    } else {
      _focusScan();
    }
  }

  /// Tells the seller once the computer confirmed this sale.
  Future<void> _announceSync(SyncClient client, String saleId) async {
    await client.syncNow();
    if (await client.store.isSynced(saleId) && mounted) context.toast(context.t['saleSavedSynced']);
  }

  Future<void> _newCustomer() async {
    final t = context.t;
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(t['newCustomer']),
        content: TextField(
            controller: c,
            autofocus: true,
            decoration: InputDecoration(labelText: t['customer'])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
          FilledButton(
              onPressed: () => Navigator.pop(d, true), child: Text(t['save'])),
        ],
      ),
    );
    if (ok != true || c.text.trim().isEmpty || !mounted) return;
    final id =
        await ServicesScope.of(context).sales.addCustomer(name: c.text.trim());
    await _loadCustomers();
    setState(() => customerId = id);
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f2): _focusScan,
        const SingleActivator(LogicalKeyboardKey.f8): _cycleMethod,
        const SingleActivator(LogicalKeyboardKey.f9): _confirm,
        const SingleActivator(LogicalKeyboardKey.escape): _clear,
        const SingleActivator(LogicalKeyboardKey.delete): _removeSelected,
        const SingleActivator(LogicalKeyboardKey.numpadAdd): () => _changeQty(1),
        const SingleActivator(LogicalKeyboardKey.numpadSubtract): () =>
            _changeQty(-1),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => setState(() {
              if (selected < lines.length - 1) selected++;
            }),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => setState(() {
              if (selected > 0) selected--;
            }),
      },
      child: LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 900;
        final cart = _cart();
        final pay = _paymentPanel(wide);
        if (wide) {
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: cart),
              const SizedBox(width: 20),
              SizedBox(width: 360, child: SingleChildScrollView(child: pay)),
            ]),
          );
        }
        return ListView(padding: const EdgeInsets.all(12), children: [
          SizedBox(height: 420, child: cart),
          const SizedBox(height: 12),
          pay,
        ]);
      }),
    );
  }

  Widget _cart() {
    final t = context.t;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        key: const Key('scan'),
        controller: scan,
        focusNode: scanFocus,
        autofocus: true,
        textInputAction: TextInputAction.done,
        style: const TextStyle(fontSize: 17),
        decoration: InputDecoration(
          hintText: t['scanHint'],
          prefixIcon: const Icon(Icons.qr_code_scanner),
          suffixIcon: cameraScanAvailable
              ? IconButton(
                  key: const Key('cameraScan'),
                  tooltip: t['scanCamera'],
                  icon: const Icon(Icons.photo_camera_outlined),
                  onPressed: _scanWithCamera,
                )
              : null,
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Brand.primary, width: 2),
          ),
        ),
        onSubmitted: _onScan,
      ),
      const SizedBox(height: 10),
      SegmentedButton<PriceTier>(
        segments: [
          for (final tr in PriceTier.values)
            ButtonSegment(value: tr, label: Text(tierLabel(t, tr))),
        ],
        selected: {tier},
        onSelectionChanged: (s) => setState(() => tier = s.first),
      ),
      const SizedBox(height: 10),
      Expanded(
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Brand.border),
          ),
          child: lines.isEmpty
              ? Center(
                  child: Text(t['emptyCart'],
                      style: const TextStyle(color: Brand.muted)))
              : ListView.builder(
                  itemCount: lines.length,
                  itemBuilder: (_, i) => _lineTile(i),
                ),
        ),
      ),
      const SizedBox(height: 6),
      Text(t['shortcuts'],
          style: const TextStyle(fontSize: 12, color: Brand.muted)),
    ]);
  }

  Widget _lineTile(int i) {
    final t = context.t;
    final l = lines[i];
    final price = priceOf(l.view);
    final below = belowCost(l.view);
    return Material(
      color: i == selected
          ? const Color(0xFFE7F3EE)
          : below
              ? const Color(0xFFFDF1F0)
              : Colors.transparent,
      child: ListTile(
        onTap: () => setState(() => selected = i),
        title: Text(l.view.nameFor(context.lang),
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(
          below
              ? '${t['belowCostWarn']} (${context.dzd(l.view.actualCostCentimes!)})'
              : '${l.qty} × ${context.dzd(price)}',
          style: TextStyle(color: below ? Brand.danger : Brand.muted),
        ),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            tooltip: '−',
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: () {
              selected = i;
              _changeQty(-1);
            },
          ),
          Text('${l.qty}',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          IconButton(
            tooltip: '+',
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () {
              selected = i;
              _changeQty(1);
            },
          ),
          SizedBox(
            width: 96,
            child: Text(context.dzd(l.qty * price),
                textAlign: TextAlign.end,
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        ]),
      ),
    );
  }

  Widget _paymentPanel(bool wide) {
    final t = context.t;
    final pieces = lines.fold<int>(0, (a, l) => a + l.qty);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
            color: Brand.ink, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t['total'], style: const TextStyle(color: Brand.sidebarText)),
          Text(context.dzd(total),
              key: const Key('total'),
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 36,
                  fontWeight: FontWeight.w700)),
          Text('${lines.length} • $pieces ${t['pieces']}',
              style: const TextStyle(color: Brand.sidebarText, fontSize: 13)),
        ]),
      ),
      const SizedBox(height: 12),
      Text('${t['paymentMethod']} (F8)',
          style: const TextStyle(fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final m in PaymentMethod.values)
          ChoiceChip(
            label: Text(t[m.name]),
            selected: method == m,
            onSelected: (_) => setState(() => method = m),
          ),
      ]),
      const SizedBox(height: 10),
      if (method == PaymentMethod.mixed) ...[
        TextField(
          controller: cashPart,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: t['cashPart']),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 6),
        Text(
            '${t['cardRest']}: ${context.dzd(total - (parseDzd(cashPart.text) ?? 0))}'),
        const SizedBox(height: 10),
      ],
      if (method == PaymentMethod.card || method == PaymentMethod.mixed)
        TextField(
          key: const Key('cardRef'),
          controller: cardRef,
          decoration: InputDecoration(labelText: t['cardRef']),
        ),
      if (method == PaymentMethod.debt)
        Row(children: [
          Expanded(
            child: DropdownButton<String>(
              isExpanded: true,
              value: customerId,
              hint: Text(t['customer']),
              items: [
                for (final c in customers)
                  DropdownMenuItem(value: c.id, child: Text(c.name)),
              ],
              onChanged: (v) => setState(() => customerId = v),
            ),
          ),
          IconButton(
            tooltip: t['newCustomer'],
            icon: const Icon(Icons.person_add_alt),
            onPressed: _newCustomer,
          ),
        ]),
      const SizedBox(height: 16),
      FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: Brand.accent,
          foregroundColor: Brand.ink,
          minimumSize: const Size.fromHeight(60),
        ),
        onPressed: busy ? null : _confirm,
        child: Text('${t['confirmSale']}  F9',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      ),
    ]);
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/database.dart';
import '../../domain/barcode.dart';
import '../../domain/modules.dart';
import '../../domain/money.dart';
import '../../domain/payment.dart';
import '../../domain/permissions.dart';
import '../../domain/pricing.dart';
import '../../l10n/app_localizations.dart';
import '../../services/catalog_service.dart';
import '../../services/sale_service.dart';
import '../../sync/sync_client.dart';
import '../cash/cash_page.dart';
import '../common.dart';
import '../customer_display.dart';
import '../customers/customers_page.dart';
import '../dashboard/dashboard_page.dart';
import '../design/design.dart';
import '../pos/pos_model.dart';
import '../prefs.dart';
import '../print/print_ui.dart';
import '../products/product_edit_page.dart';
import '../scan/barcode_scan_page.dart';
import '../scan/beep.dart';
import '../services_scope.dart';
import '../shortcuts/shortcuts.dart';
import '../theme.dart';
import 'invoices_page.dart';

/// Icon and color of each cashier action (same on its button and in the
/// shortcuts settings).
IconData posActionIcon(PosAction a) => switch (a) {
      PosAction.search || PosAction.findAlt => Icons.search,
      PosAction.newInvoice || PosAction.newInvoiceAlt => Icons.add_shopping_cart,
      PosAction.editQty => Icons.pin_outlined,
      PosAction.editPrice => Icons.sell_outlined,
      PosAction.chooseCustomer => Icons.person_search_outlined,
      PosAction.discount => Icons.percent,
      PosAction.holdInvoice => Icons.pause_circle_outline,
      PosAction.recallInvoice => Icons.restore_page_outlined,
      PosAction.debtSale => Icons.request_quote_outlined,
      PosAction.pay => Icons.payments_outlined,
      PosAction.fullScreen => Icons.fullscreen,
      PosAction.printInvoice || PosAction.printAlt => Icons.print_outlined,
      PosAction.focusBarcode => Icons.qr_code_scanner,
      PosAction.returnGoods => Icons.assignment_return_outlined,
      PosAction.cancelInvoice => Icons.delete_sweep_outlined,
      PosAction.deleteLine => Icons.remove_shopping_cart_outlined,
      PosAction.back => Icons.arrow_back,
      PosAction.qtyPlus => Icons.add,
      PosAction.qtyMinus => Icons.remove,
      PosAction.scanCamera => Icons.qr_code_scanner,
      PosAction.addProduct => Icons.add_box_outlined,
      PosAction.priceCheck => Icons.price_check,
      PosAction.cashSession => Icons.point_of_sale,
      PosAction.todaySales => Icons.today_outlined,
      PosAction.customerDisplay => Icons.connected_tv_outlined,
    };

ActionTone posActionTone(PosAction a) => switch (a) {
      PosAction.pay || PosAction.debtSale => ActionTone.confirm,
      PosAction.deleteLine || PosAction.cancelInvoice => ActionTone.danger,
      PosAction.holdInvoice || PosAction.recallInvoice => ActionTone.hold,
      _ => ActionTone.normal,
    };

/// The cashier screen. Works fully with the keyboard (USB barcode scanner,
/// F-keys, changeable in the settings) or with a touch screen (big
/// buttons, number pad). Several invoices can be open; invoices put on
/// hold survive closing the app.
class SalePage extends StatefulWidget {
  const SalePage({super.key});

  @override
  State<SalePage> createState() => _SalePageState();
}

class _SalePageState extends State<SalePage> {
  final scan = TextEditingController();
  final scanFocus = FocusNode(debugLabel: 'barcode');
  final paid = TextEditingController();
  final paidFocus = FocusNode(debugLabel: 'paid');
  final cardRef = TextEditingController();

  /// Field the number pad types into.
  late TextEditingController padTarget = paid;

  final tickets = <PosTicket>[PosTicket(1)];
  int active = 0;
  PaymentMethod method = PaymentMethod.cash;
  List<Customer> customers = [];
  bool busy = false;

  /// Last sale of this screen (F12 prints it again).
  String? lastSaleId;
  int? lastPaid;
  int lastChange = 0;
  int heldCount = 0;

  /// Products panel: «fav», «top» or a category name.
  String panel = 'fav';
  List<String> categories = const [];
  List<ProductView> panelProducts = const [];

  late UiPrefs ui;
  late HeldInvoices held;

  PosTicket get t => tickets[active];

  @override
  void initState() {
    super.initState();
    scanFocus.addListener(() {
      if (scanFocus.hasFocus) padTarget = scan;
    });
    paidFocus.addListener(() {
      if (paidFocus.hasFocus) padTarget = paid;
    });
  }

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final s = ServicesScope.of(context);
    ui = s.ui;
    held = HeldInvoices(s.db);
    unawaited(_start());
  }

  String _shopName = '';
  List<String> _promos = const [];

  /// What the customer display shows: only what the customer may see.
  DateTime? _thanksUntil;

  void _publishDisplay({bool thanks = false}) {
    if (!DisplayFeed.instance.active || !mounted) return;
    // «Thank you» stays a few seconds after a sale, until the next product.
    thanks = thanks || (t.isEmpty && _thanksUntil != null && DateTime.now().isBefore(_thanksUntil!));
    final lang = context.lang;
    DisplayFeed.instance.publish(DisplayState(
      lang: lang,
      shop: _shopName,
      thanks: thanks,
      promos: _promos,
      lines: thanks
          ? const []
          : [
              for (final l in t.lines)
                DisplayLine(l.view.nameFor(lang), l.qty, t.basePrice(l), l.discount, t.lineTotal(l)),
            ],
      totalCentimes: thanks ? (lastPaid ?? 0) - lastChange : t.total,
      paidCentimes: thanks ? lastPaid : _paidValue,
      changeCentimes: thanks ? lastChange : ((_paidValue ?? 0) > t.total ? _paidValue! - t.total : 0),
    ));
  }

  Future<void> _start() async {
    await ui.ensureLoaded();
    final db = ServicesScope.of(context).db;
    _shopName = await db.readSetting('shop.name') ?? await db.readSetting('link.shop') ?? '';
    try {
      final p = await db.readSetting('cd.promos');
      if (p != null) _promos = [for (final x in jsonDecode(p) as List) '$x'];
    } catch (_) {}
    await _loadCustomers();
    await _refreshHeld();
    await _loadCategories();
    await _loadPanel();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    scan.dispose();
    scanFocus.dispose();
    paid.dispose();
    paidFocus.dispose();
    cardRef.dispose();
    super.dispose();
  }

  Future<void> _loadCustomers() async {
    final c = await ServicesScope.of(context).sales.customers();
    if (mounted) setState(() => customers = c);
  }

  Future<void> _refreshHeld() async {
    final n = (await held.list()).length;
    if (mounted) setState(() => heldCount = n);
  }

  Future<void> _loadCategories() async {
    final c = await ServicesScope.of(context).catalog.categories();
    if (mounted) setState(() => categories = c);
  }

  Future<void> _loadPanel() async {
    final s = ServicesScope.of(context);
    List<ProductView> list;
    if (panel == 'fav') {
      list = await s.catalog.viewsOf(ui.favorites.value);
    } else if (panel == 'top') {
      final now = DateTime.now();
      final top = await s.cash.topProducts(now.subtract(const Duration(days: 30)), now.add(const Duration(days: 1)),
          limit: 16);
      list = await s.catalog.viewsOf([for (final p in top) if (p.$3 > 0) p.$1]);
    } else {
      list = await s.catalog.byCategory(panel);
    }
    if (mounted) setState(() => panelProducts = list);
  }

  // ── helpers ─────────────────────────────────────────────────────────

  bool belowCost(PosLine l) {
    final c = l.view.actualCostCentimes;
    return c != null && isBelowCost(sellCentimes: t.unitPrice(l), costCentimes: c);
  }

  void _focusScan() {
    if (mounted) scanFocus.requestFocus();
  }

  String? _keyLabel(PosAction a) => ui.shortcuts.of(a)?.label;

  /// Every button and every shortcut goes through this, so a shortcut can
  /// never do what its button may not (and the services check again).
  bool _allowed(PosAction a) {
    final services = ServicesScope.of(context);
    // Optional modules turned off by the owner hide their buttons; the
    // services refuse the same operations.
    final module = switch (a) {
      PosAction.customerDisplay => MlkModule.customerDisplay,
      PosAction.debtSale => MlkModule.creditSales,
      _ => null,
    };
    if (module != null && !services.modules.isActive(module)) return false;
    return _permOf(a).every(services.db.access.can);
  }

  static List<Perm> _permOf(PosAction a) => switch (a) {
        PosAction.editPrice => const [Perm.sell, Perm.editPrices],
        PosAction.discount => const [Perm.sell, Perm.discount],
        PosAction.debtSale => const [Perm.sell, Perm.debtSale],
        PosAction.returnGoods => const [Perm.returns],
        PosAction.cashSession => const [Perm.openDrawer],
        PosAction.todaySales => const [Perm.viewReports],
        PosAction.addProduct => const [Perm.manageProducts],
        PosAction.back || PosAction.fullScreen => const [],
        _ => const [Perm.sell],
      };

  bool _can(Perm p) => ServicesScope.of(context).db.access.can(p);

  String? _customerName(String? id) {
    if (id == null) return null;
    for (final c in customers) {
      if (c.id == id) return c.name;
    }
    return null;
  }

  // ── keyboard ────────────────────────────────────────────────────────

  bool get _typingInField {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText || ctx.findAncestorStateOfType<EditableTextState>() != null;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final action = ui.shortcuts.actionFor(e);
    if (action == null) return KeyEventResult.ignored;
    final combo = ui.shortcuts.of(action)!;
    // Typing in a field: only F-keys, Ctrl and Alt shortcuts act (Delete,
    // + and − keep editing the text). The empty barcode field is the
    // exception: there + / − / Delete act on the invoice.
    if (!combo.safeWhileTyping && _typingInField) {
      final inEmptyScan = scanFocus.hasPrimaryFocus && scan.text.isEmpty;
      if (!inEmptyScan) return KeyEventResult.ignored;
    }
    if (e is KeyRepeatEvent && !const {PosAction.qtyPlus, PosAction.qtyMinus}.contains(action)) {
      return KeyEventResult.handled; // a held key does not pay twice
    }
    unawaited(run(action));
    return KeyEventResult.handled;
  }

  // ── actions ─────────────────────────────────────────────────────────

  Future<void> run(PosAction a) async {
    if (!_allowed(a)) return;
    switch (a) {
      case PosAction.search:
      case PosAction.findAlt:
        await _searchDialog();
      case PosAction.focusBarcode:
        scan.selection = TextSelection(baseOffset: 0, extentOffset: scan.text.length);
        _focusScan();
      case PosAction.newInvoice:
      case PosAction.newInvoiceAlt:
        _newTicket();
      case PosAction.editQty:
        await _editLine(focusPrice: false);
      case PosAction.editPrice:
        await _editLine(focusPrice: true);
      case PosAction.chooseCustomer:
        await _chooseCustomer();
      case PosAction.discount:
        await _discount();
      case PosAction.holdInvoice:
        await _hold();
      case PosAction.recallInvoice:
        await _recall();
      case PosAction.debtSale:
        setState(() => method = PaymentMethod.debt);
        await _pay();
      case PosAction.pay:
        await _pay();
      case PosAction.fullScreen:
        ui.fullScreen.value = !ui.fullScreen.value;
      case PosAction.printInvoice:
      case PosAction.printAlt:
        await _print();
      case PosAction.returnGoods:
        await _open(context.t['navInvoices'], const InvoicesPage());
      case PosAction.cancelInvoice:
        await _cancelTicket();
      case PosAction.deleteLine:
        _removeSelected();
      case PosAction.back:
        if (ui.fullScreen.value) {
          ui.fullScreen.value = false;
        } else if (scan.text.isNotEmpty) {
          scan.clear();
        }
        _focusScan();
      case PosAction.qtyPlus:
        _changeQty(1);
      case PosAction.qtyMinus:
        _changeQty(-1);
      case PosAction.scanCamera:
        if (cameraScanAvailable) {
          await _scanWithCamera();
        } else {
          _focusScan();
        }
      case PosAction.addProduct:
        await _addNewProduct();
      case PosAction.priceCheck:
        await _priceCheck();
      case PosAction.cashSession:
        await _open(context.t['navCash'], const CashPage());
      case PosAction.todaySales:
        await _open(context.t['navDashboard'], const DashboardPage());
      case PosAction.customerDisplay:
        if (!await DisplayFeed.instance.open() && mounted) {
          context.toast(context.t['cdOnlyWindows']);
        } else {
          _publishDisplay();
        }
    }
  }

  Future<void> _open(String title, Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (c) => Scaffold(appBar: AppBar(title: Text(title)), body: page)));
    await _loadCustomers();
    _focusScan();
  }

  void _newTicket() {
    if (t.isEmpty) return _focusScan();
    final n = tickets.map((x) => x.number).fold(0, (a, b) => a > b ? a : b) + 1;
    setState(() {
      tickets.add(PosTicket(n));
      active = tickets.length - 1;
      _resetPayment();
    });
    _focusScan();
  }

  void _resetPayment() {
    method = PaymentMethod.cash;
    paid.clear();
    cardRef.clear();
  }

  /// Empties the current invoice; closes its tab when others are open.
  void _closeCurrent() {
    setState(() {
      if (tickets.length > 1) {
        tickets.removeAt(active);
        active = active.clamp(0, tickets.length - 1);
      } else {
        t.clear();
      }
      _resetPayment();
    });
  }

  Future<void> _cancelTicket() async {
    final tx = context.t;
    if (!t.isEmpty &&
        !await confirmDialog(context, title: tx['posCancelTitle'], body: tx['posCancelBody'], ok: tx['a_cancelInvoice'])) {
      return _focusScan();
    }
    if (t.heldId != null) {
      await held.remove(t.heldId!);
      await _refreshHeld();
    }
    _closeCurrent();
    _focusScan();
  }

  void _add(ProductView v) {
    setState(() => t.add(v));
  }

  void _changeQty(int delta) {
    final l = t.current;
    if (l == null) return;
    setState(() {
      l.qty += delta;
      if (l.qty <= 0) t.removeAt(t.selected);
    });
  }

  void _removeSelected() {
    if (t.current == null) return;
    setState(() => t.removeAt(t.selected));
  }

  /// Finds the product of a scanned/typed code.
  Future<({ProductView? view, bool archived, List<ProductView> many})> _lookup(String text) async {
    final catalog = ServicesScope.of(context).catalog;
    var view = await catalog.findByBarcode(text);
    var many = const <ProductView>[];
    if (view == null) {
      final found = await catalog.searchProducts(text.trim(), limit: 30);
      if (found.length == 1) {
        view = found.first;
      } else {
        many = found.where((v) => !v.product.archived).toList();
      }
    }
    if (view != null && view.product.archived) return (view: null, archived: true, many: many);
    return (view: view, archived: false, many: many);
  }

  Future<void> _onScan(String text) async {
    final q = text.trim();
    if (q.isEmpty) return;
    final r = await _lookup(q);
    if (!mounted) return;
    scan.clear();
    unawaited(scanFeedback(found: r.view != null, enabled: ui.beep.value));
    if (r.archived) {
      context.toast(context.t['productArchived']);
    } else if (r.view != null) {
      _add(r.view!);
    } else if (r.many.isNotEmpty) {
      await _searchDialog(initial: q);
      return;
    } else {
      final code = normalizeBarcode(q);
      if (RegExp(r'^[0-9A-Za-z\-]{4,}$').hasMatch(code) && RegExp(r'\d').hasMatch(code)) {
        await _offerNewProduct(code);
        return;
      }
      context.toast('${context.t['notFound']}: $code');
    }
    _focusScan();
  }

  Future<void> _offerNewProduct(String code) async {
    final tx = context.t;
    final add = await confirmDialog(context,
        title: '${tx['notFound']}: $code', body: tx['addProductWithCode'], ok: tx['addProduct']);
    if (!add || !mounted) return _focusScan();
    await _addNewProduct(code: code);
  }

  Future<void> _addNewProduct({String? code}) async {
    final id = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => ProductEditPage(initialBarcode: code)));
    if (id != null && mounted) {
      final v = await ServicesScope.of(context).catalog.productView(id);
      if (mounted) _add(v);
      await _loadCategories();
    }
    _focusScan();
  }

  Future<void> _scanWithCamera() async {
    final tx = context.t;
    final unknown = await Navigator.of(context).push<String>(MaterialPageRoute(
        builder: (_) => BarcodeScanPage(onCode: (code) async {
              final r = await _lookup(code);
              if (!mounted) return const ScanOutcome('');
              if (r.archived) return ScanOutcome(tx['productArchived']);
              if (r.view == null) return ScanOutcome('${tx['notFound']}: $code', close: true);
              _add(r.view!);
              return ScanOutcome('${tx['addedToCart']}: ${r.view!.nameFor(context.lang)}');
            })));
    if (unknown != null && mounted) await _offerNewProduct(unknown);
  }

  /// Quantity and price of the selected line.
  Future<void> _editLine({required bool focusPrice, int? index}) async {
    final tx = context.t;
    if (index != null) setState(() => t.selected = index);
    final l = t.current;
    if (l == null) {
      context.toast(tx['posSelectLine']);
      return;
    }
    final qty = TextEditingController(text: '${l.qty}');
    final price = TextEditingController(text: dzdInput(t.basePrice(l)));
    qty.selection = TextSelection(baseOffset: 0, extentOffset: qty.text.length);
    price.selection = TextSelection(baseOffset: 0, extentOffset: price.text.length);
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(l.view.nameFor(context.lang)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            key: const Key('lineQty'),
            controller: qty,
            autofocus: !focusPrice,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: tx['quantity']),
            onSubmitted: (_) => Navigator.pop(d, true),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('linePrice'),
            controller: price,
            // Price changes need the «change prices» permission.
            enabled: _can(Perm.editPrices),
            autofocus: focusPrice,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: tx['price']),
            onSubmitted: (_) => Navigator.pop(d, true),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tx['cancel'])),
          FilledButton(key: const Key('lineSave'), onPressed: () => Navigator.pop(d, true), child: Text(tx['save'])),
        ],
      ),
    );
    if (ok == true && mounted) {
      final q = int.tryParse(normalizeBarcode(qty.text));
      final p = parseDzd(price.text);
      if (q == null || q <= 0 || p == null) {
        context.toast(tx['invalidNumber']);
      } else {
        setState(() {
          l.qty = q;
          l.price = p == t.priceOf(l.view) ? null : p;
          if (l.discount > t.basePrice(l)) l.discount = 0;
        });
      }
    }
    _focusScan();
  }

  Future<void> _discount() async {
    final tx = context.t;
    final l = t.current;
    if (l == null) {
      context.toast(tx['posSelectLine']);
      return;
    }
    final base = t.basePrice(l);
    final value = TextEditingController(text: l.discount == 0 ? '' : dzdInput(l.discount));
    var percent = false;
    final result = await showDialog<int>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) {
          int? compute() {
            final v = parseDzd(value.text);
            if (v == null) return value.text.trim().isEmpty ? 0 : null;
            return percent ? (base * v / 10000).round() : v; // v is ×100
          }

          return AlertDialog(
            title: Text('${tx['posDiscount']} — ${l.view.nameFor(context.lang)}'),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: false, label: Text(tx['posDiscountAmount'])),
                  ButtonSegment(value: true, label: Text(tx['posDiscountPercent'])),
                ],
                selected: {percent},
                onSelectionChanged: (s) => set(() => percent = s.first),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('discountValue'),
                controller: value,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: percent ? '%' : tx['posDiscountAmount']),
                onChanged: (_) => set(() {}),
                onSubmitted: (_) => Navigator.pop(d, compute()),
              ),
              const SizedBox(height: 8),
              Text('${tx['posUnitPrice']}: ${context.dzd(base)} → '
                  '${context.dzd((base - (compute() ?? 0)).clamp(0, base))}'),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(d), child: Text(tx['cancel'])),
              FilledButton(
                  key: const Key('discountSave'), onPressed: () => Navigator.pop(d, compute()), child: Text(tx['save'])),
            ],
          );
        },
      ),
    );
    if (result != null && mounted) {
      if (result < 0 || result > base) {
        context.toast(tx['posDiscountTooBig']);
      } else {
        setState(() => l.discount = result);
      }
    }
    _focusScan();
  }

  Future<String?> _pickCustomer() async {
    final id = await showDialog<String>(
      context: context,
      builder: (d) => _CustomerPicker(customers: customers),
    );
    if (id == '+new' && mounted) {
      final created = await showAddCustomerDialog(context);
      await _loadCustomers();
      return created;
    }
    return id;
  }

  Future<void> _chooseCustomer() async {
    final id = await _pickCustomer();
    if (!mounted) return;
    if (id != null) setState(() => t.customerId = id == '' ? null : id);
    _focusScan();
  }

  Future<void> _hold() async {
    final tx = context.t;
    if (t.isEmpty) {
      context.toast(tx['emptyCart']);
      return _focusScan();
    }
    await held.hold(t);
    _closeCurrent();
    await _refreshHeld();
    if (!mounted) return;
    final k = _keyLabel(PosAction.recallInvoice);
    context.toast('${tx['posHeldSaved']} ${k ?? tx['a_recallInvoice']}');
    _focusScan();
  }

  Future<void> _recall() async {
    final open = {for (final x in tickets) if (x.heldId != null) x.heldId};
    final list = [for (final h in await held.list()) if (!open.contains(h.id)) h];
    if (!mounted) return;
    final h = await showDialog<HeldInvoice>(
      context: context,
      builder: (d) => _HeldPicker(list: list, customerName: _customerName),
    );
    if (h == null || !mounted) return _focusScan();
    final catalog = ServicesScope.of(context).catalog;
    final n = tickets.map((x) => x.number).fold(0, (a, b) => a > b ? a : b) + 1;
    final ticket = await held.restore(h, t.isEmpty ? t.number : n, catalog);
    if (!mounted) return;
    setState(() {
      if (t.isEmpty) {
        tickets[active] = ticket;
      } else {
        tickets.add(ticket);
        active = tickets.length - 1;
      }
      _resetPayment();
    });
    _focusScan();
  }

  Future<void> _print() async {
    final tx = context.t;
    final id = lastSaleId;
    if (id == null) {
      context.toast(tx['posNothingToPrint']);
      return;
    }
    await printSaleInvoice(context, id, paidCentimes: lastPaid, changeCentimes: lastChange);
    _focusScan();
  }

  Future<void> _priceCheck() async {
    await showDialog<void>(context: context, builder: (d) => const _ProductPicker(priceCheck: true));
    _focusScan();
  }

  Future<void> _searchDialog({String initial = ''}) async {
    final v = await showDialog<ProductView>(
        context: context, builder: (d) => _ProductPicker(initial: initial));
    if (v != null && mounted) _add(v);
    _focusScan();
  }

  // ── payment ─────────────────────────────────────────────────────────

  int? get _paidValue => parseDzd(paid.text);

  Payment? _payment() {
    final tx = context.t;
    final total = t.total;
    final given = _paidValue;
    String? ref() => cardRef.text.trim().isEmpty ? null : cardRef.text.trim();
    switch (method) {
      case PaymentMethod.cash:
        if (given == null || given >= total) return Payment.cash(total);
        // Partial payment: the rest is the customer's debt.
        if (t.customerId == null) {
          context.toast(tx['posChooseFirst']);
          return null;
        }
        return Payment(
            method: given == 0 ? PaymentMethod.debt : PaymentMethod.mixed,
            cashCentimes: given,
            debtCentimes: total - given,
            customerId: t.customerId);
      case PaymentMethod.card:
        return Payment.card(total, reference: ref());
      case PaymentMethod.debt:
        if (t.customerId == null) {
          context.toast(tx['needCustomer']);
          return null;
        }
        final down = (given ?? 0).clamp(0, total);
        return Payment(
            method: down == 0 ? PaymentMethod.debt : PaymentMethod.mixed,
            cashCentimes: down,
            debtCentimes: total - down,
            customerId: t.customerId);
      case PaymentMethod.mixed:
        final cash = (given ?? 0).clamp(0, total);
        return Payment(
            method: PaymentMethod.mixed, cashCentimes: cash, cardCentimes: total - cash, cardReference: ref());
    }
  }

  Future<void> _pay() async {
    final tx = context.t;
    // Set before anything else: a second F10 / tap while this one runs
    // never records the invoice twice.
    if (busy) return;
    busy = true;
    try {
      await _payInner(tx);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _payInner(AppLocalizations tx) async {
    if (t.isEmpty) {
      context.toast(tx['emptyCart']);
      return _focusScan();
    }
    final needsCustomer = method == PaymentMethod.debt ||
        (method == PaymentMethod.cash && (_paidValue ?? t.total) < t.total);
    if (needsCustomer && t.customerId == null) {
      final id = await _pickCustomer();
      if (!mounted) return;
      if (id == null || id.isEmpty) {
        context.toast(tx['needCustomer']);
        return _focusScan();
      }
      setState(() => t.customerId = id);
    }
    final payment = _payment();
    if (payment == null) return _focusScan();

    var allowBelowCost = false;
    if (t.lines.any(belowCost)) {
      if (!_can(Perm.sellBelowCost)) {
        context.toast('${tx['belowCostWarn']} — ${tx['permDenied']}');
        return _focusScan();
      }
      allowBelowCost =
          await confirmDialog(context, title: tx['belowCostTitle'], body: tx['belowCostBody'], ok: tx['sellAnyway']);
      if (!allowBelowCost || !mounted) return _focusScan();
    }
    setState(() {});
    final sales = ServicesScope.of(context).sales;
    final input = [for (final l in t.lines) SaleLineInput(l.productId, l.qty, t.unitPrice(l))];
    final given = _paidValue;
    SaleResult? result;
    try {
      result = await sales.recordSale(lines: input, payment: payment, allowBelowCost: allowBelowCost);
    } on ExpiredBatchException {
      if (mounted &&
          await confirmDialog(context, title: tx['expiredTitle'], body: tx['expiredBody'], ok: tx['sellAnyway'])) {
        result = await sales.recordSale(
            lines: input, payment: payment, allowBelowCost: allowBelowCost, allowExpired: true);
      }
    } on PaymentMismatchException {
      if (mounted) context.toast(tx['paymentMismatch']);
    } on PermissionDenied {
      if (mounted) context.toast(tx['permDenied']);
    } on NegativeStockException {
      if (mounted) context.toast(tx['negativeStockDenied']);
    } on DebtLimitException catch (e) {
      if (mounted) {
        context.toast('${tx['debtLimitExceeded']}: ${context.dzd(e.balanceCentimes)} / ${context.dzd(e.limitCentimes)}');
      }
    } on ArgumentError {
      if (mounted) context.toast(tx['paymentMismatch']);
    }
    if (!mounted) return;
    if (result == null) return _focusScan();
    final total = t.total;
    lastSaleId = result.saleId;
    lastPaid = given ?? payment.cashCentimes;
    lastChange = given != null && given > total ? given - total : 0;
    if (t.heldId != null) {
      await held.remove(t.heldId!);
      await _refreshHeld();
    }
    if (!mounted) return;
    final client = ServicesScope.of(context).client;
    final linked = client?.status.value.linked ?? false;
    context.toast(result.negativeStockProductIds.isNotEmpty
        ? tx['negativeStock']
        : linked
            ? tx['saleSavedPending']
            : tx['saleSaved']);
    _closeCurrent();
    if (DisplayFeed.instance.active) {
      _thanksUntil = DateTime.now().add(const Duration(seconds: 6));
      _publishDisplay(thanks: true);
      // Back to «welcome» / the next customer's products after a while.
      Timer(const Duration(seconds: 6), () {
        if (mounted) _publishDisplay();
      });
    }
    if (panel == 'top') unawaited(_loadPanel());
    if (client != null && linked) unawaited(_announceSync(client, result.saleId));
    _focusScan();
  }

  Future<void> _announceSync(SyncClient client, String saleId) async {
    await client.syncNow();
    if (await client.store.isSynced(saleId) && mounted) context.toast(context.t['saleSavedSynced']);
  }

  // ── screen ──────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (DisplayFeed.instance.active) WidgetsBinding.instance.addPostFrameCallback((_) => _publishDisplay());
    return Focus(
      debugLabel: 'cashier',
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: ListenableBuilder(
        listenable: Listenable.merge([ui.pos, ui.shortcuts, ui.favorites]),
        builder: (context, _) => LayoutBuilder(builder: (context, c) {
          final layout = ui.pos.value;
          if (c.maxWidth < 760) return _narrow(layout, c);
          return _wide(layout, c);
        }),
      ),
    );
  }

  Widget _wide(PosLayout layout, BoxConstraints c) {
    final payWidth = c.maxWidth >= 1250 ? 380.0 : 320.0;
    final left = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _ticketTabs(),
      const SizedBox(height: Gap.s),
      _searchRow(),
      if (layout.showProductsPanel && c.maxHeight >= 640) ...[
        const SizedBox(height: Gap.s),
        SizedBox(height: c.maxHeight >= 900 ? 168 : 128, child: _productsPanel(layout)),
      ],
      const SizedBox(height: Gap.s),
      Expanded(child: _cartTable()),
    ]);
    final right = SizedBox(width: payWidth, child: _payPanel(layout, compact: c.maxHeight < 700));
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: layout.cartAtStart
          ? [Expanded(child: left), const SizedBox(width: Gap.m), right]
          : [right, const SizedBox(width: Gap.m), Expanded(child: left)],
    );
    return Padding(
      padding: const EdgeInsets.all(Gap.m),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: row),
        const SizedBox(height: Gap.s),
        _actionGrid(layout, c.maxWidth - 2 * Gap.m, maxRows: c.maxHeight < 700 ? 1 : 2),
      ]),
    );
  }

  Widget _narrow(PosLayout layout, BoxConstraints c) {
    return ListView(padding: const EdgeInsets.all(Gap.s), children: [
      _ticketTabs(),
      const SizedBox(height: Gap.s),
      _searchRow(),
      if (layout.showProductsPanel) ...[
        const SizedBox(height: Gap.s),
        SizedBox(height: 128, child: _productsPanel(layout)),
      ],
      const SizedBox(height: Gap.s),
      if (t.isEmpty)
        Panel(child: SizedBox(height: 80, child: Center(child: Text(context.t['emptyCart'], style: TextStyle(color: Brand.muted)))))
      else
        for (var i = 0; i < t.lines.length; i++) _lineCard(i),
      const SizedBox(height: Gap.s),
      _payPanel(layout, compact: true, scroll: false),
      const SizedBox(height: Gap.s),
      _actionGrid(layout, c.maxWidth - 2 * Gap.s),
    ]);
  }

  Widget _ticketTabs() {
    final tx = context.t;
    return SizedBox(
      height: 40,
      child: Row(children: [
        Expanded(
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (var i = 0; i < tickets.length; i++)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: ChoiceChip(
                  key: Key('ticket-$i'),
                  avatar: Icon(tickets[i].heldId != null ? Icons.restore_page_outlined : Icons.receipt_outlined, size: 18),
                  label: Text('${tx['posTicket']} ${tickets[i].number}'
                      '${tickets[i].isEmpty ? '' : ' · ${context.dzd(tickets[i].total)}'}'),
                  selected: i == active,
                  onSelected: (_) {
                    setState(() {
                      active = i;
                      _resetPayment();
                    });
                    _focusScan();
                  },
                ),
              ),
          ]),
        ),
        if (heldCount > 0)
          TextButton.icon(
            key: const Key('heldBadge'),
            onPressed: () => run(PosAction.recallInvoice),
            icon: Icon(Icons.pause_circle_outline, color: ActionTone.hold.color),
            label: Text('${tx['posHeld']}: $heldCount'),
          ),
      ]),
    );
  }

  Widget _searchRow() {
    final tx = context.t;
    final field = CallbackShortcuts(
          // Some USB scanners end the code with Tab instead of Enter.
          bindings: {
            const SingleActivator(LogicalKeyboardKey.tab): () {
              if (scan.text.trim().isNotEmpty) _onScan(scan.text);
            },
          },
          child: TextField(
            key: const Key('scan'),
            controller: scan,
            focusNode: scanFocus,
            autofocus: true,
            textInputAction: TextInputAction.done,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            decoration: InputDecoration(
              hintText: tx['scanHint'],
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
              prefixIcon: const Icon(Icons.qr_code_scanner, size: 28),
              suffixIcon: cameraScanAvailable
                  ? IconButton(
                      key: const Key('cameraScan'),
                      tooltip: tx['scanWithCamera'],
                      icon: const Icon(Icons.photo_camera_outlined),
                      onPressed: _scanWithCamera)
                  : null,
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Brand.primary, width: 2.5),
              ),
            ),
            onSubmitted: _onScan,
          ),
        );
    final tiers = SegmentedButton<PriceTier>(
      showSelectedIcon: false,
      segments: [for (final tr in PriceTier.values) ButtonSegment(value: tr, label: Text(tierLabel(tx, tr)))],
      selected: {t.tier},
      onSelectionChanged: (s) => setState(() => t.tier = s.first),
    );
    return LayoutBuilder(builder: (context, c) {
      // Narrow: the price tiers go under the search field.
      // (760: the English tier names need more room than the Arabic ones.)
      if (c.maxWidth < 760) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          field,
          const SizedBox(height: Gap.s),
          tiers,
        ]);
      }
      return Row(children: [Expanded(child: field), const SizedBox(width: Gap.s), tiers]);
    });
  }

  Widget _productsPanel(PosLayout layout) {
    final tx = context.t;
    Widget chip(String id, String label, IconData? icon) => Padding(
          padding: const EdgeInsetsDirectional.only(end: 6),
          child: ChoiceChip(
            key: Key('panel-$id'),
            avatar: icon == null ? null : Icon(icon, size: 18),
            label: Text(label),
            selected: panel == id,
            onSelected: (_) {
              setState(() => panel = id);
              _loadPanel();
            },
          ),
        );
    return Panel(
      padding: const EdgeInsets.all(Gap.s),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: 36,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            chip('fav', tx['posFavorites'], Icons.star_outline),
            chip('top', tx['posTopSellers'], Icons.local_fire_department_outlined),
            for (final c in categories) chip(c, c, Icons.category_outlined),
          ]),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: panelProducts.isEmpty
              ? Center(child: Text(tx['posNoResults'], style: TextStyle(color: Brand.muted)))
              : ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: panelProducts.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (_, i) => _productTile(panelProducts[i], layout.showImages),
                ),
        ),
      ]),
    );
  }

  Widget _productTile(ProductView v, bool images) {
    final img = images ? v.mainImage : null;
    return AspectRatio(
      aspectRatio: 1,
      child: Material(
        color: Brand.ground,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: Brand.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('product-${v.product.id}'),
          onTap: () {
            _add(v);
            _focusScan();
          },
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Column(children: [
              Expanded(
                child: img != null && File(img.localPath).existsSync()
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.file(File(img.localPath),
                            fit: BoxFit.cover, cacheWidth: 160, errorBuilder: (_, __, ___) => _initial(v)))
                    : _initial(v),
              ),
              Text(v.nameFor(context.lang),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
              Text(context.dzd(t.priceOf(v)), style: TextStyle(color: Brand.primary, fontSize: 12, fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _initial(ProductView v) =>
      Center(child: Icon(Icons.inventory_2_outlined, size: 30, color: Brand.primary.withValues(alpha: 0.7)));

  Widget _cartTable() {
    final tx = context.t;
    const head = TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5);
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Brand.ground,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            border: Border(bottom: BorderSide(color: Brand.border)),
          ),
          child: Row(children: [
            const SizedBox(width: 28, child: Text('#', style: head)),
            Expanded(flex: 5, child: Text(tx['posProduct'], style: head)),
            Expanded(flex: 3, child: Text(tx['quantity'], style: head, textAlign: TextAlign.center)),
            Expanded(flex: 3, child: Text(tx['posUnitPrice'], style: head, textAlign: TextAlign.end)),
            Expanded(flex: 2, child: Text(tx['posDiscount'], style: head, textAlign: TextAlign.end)),
            Expanded(flex: 3, child: Text(tx['posLineTotal'], style: head, textAlign: TextAlign.end)),
            Expanded(flex: 2, child: Text(tx['posAvailable'], style: head, textAlign: TextAlign.end)),
            const SizedBox(width: 80),
          ]),
        ),
        Expanded(
          child: t.isEmpty
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.shopping_cart_outlined, size: 48, color: Brand.border),
                    const SizedBox(height: 8),
                    Text(tx['emptyCart'], style: TextStyle(color: Brand.muted)),
                  ]),
                )
              : ListView.builder(itemCount: t.lines.length, itemBuilder: (_, i) => _tableRow(i)),
        ),
      ]),
    );
  }

  Widget _tableRow(int i) {
    final tx = context.t;
    final l = t.lines[i];
    final below = belowCost(l);
    final selected = i == t.selected;
    final fav = ui.favorites.value.contains(l.productId);
    const numStyle = TextStyle(fontFeatures: [FontFeature.tabularFigures()], fontWeight: FontWeight.w600);
    return Material(
      color: selected ? Brand.primary.withValues(alpha: 0.12) : (below ? Brand.danger.withValues(alpha: 0.06) : Colors.transparent),
      child: InkWell(
        // No double tap here: it would delay every tap on the row's
        // buttons while waiting for a second one.
        onTap: () => setState(() => t.selected = i),
        onLongPress: () => _editLine(focusPrice: false, index: i),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: Brand.border),
              left: selected ? BorderSide(color: Brand.primary, width: 4) : BorderSide.none,
            ),
          ),
          child: Row(children: [
            SizedBox(width: 28, child: Text('${i + 1}', style: TextStyle(color: Brand.muted))),
            Expanded(
              flex: 5,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.view.nameFor(context.lang),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text('${l.qty} × ${context.dzd(t.unitPrice(l))}', style: TextStyle(color: Brand.muted, fontSize: 12)),
                if (below)
                  Text('${tx['belowCostWarn']} (${context.dzd(l.view.actualCostCentimes!)})',
                      style: TextStyle(color: Brand.danger, fontSize: 12)),
              ]),
            ),
            Expanded(
              flex: 3,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  _tinyButton(Icons.remove, '−', () {
                    t.selected = i;
                    _changeQty(-1);
                  }),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text('${l.qty}', style: numStyle.copyWith(fontSize: 16)),
                  ),
                  _tinyButton(Icons.add, '+', () {
                    t.selected = i;
                    _changeQty(1);
                  }),
                ]),
              ),
            ),
            Expanded(flex: 3, child: Text(context.dzd(t.basePrice(l)), style: numStyle, textAlign: TextAlign.end)),
            Expanded(
                flex: 2,
                child: Text(l.discount == 0 ? '—' : '−${context.dzd(l.discount)}',
                    style: numStyle.copyWith(color: l.discount == 0 ? Brand.muted : ActionTone.hold.color),
                    textAlign: TextAlign.end)),
            Expanded(
                flex: 3,
                child: Text(context.dzd(t.lineTotal(l)), style: numStyle.copyWith(fontWeight: FontWeight.w800), textAlign: TextAlign.end)),
            Expanded(
                flex: 2,
                child: Text('${l.view.stock}',
                    style: numStyle.copyWith(color: l.view.stock < l.qty ? Brand.danger : Brand.muted), textAlign: TextAlign.end)),
            IconButton(
              key: Key('editLine-$i'),
              tooltip: tx['editLine'],
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.edit_outlined, size: 20),
              onPressed: () => _editLine(focusPrice: false, index: i),
            ),
            SizedBox(
              width: 40,
              child: PopupMenuButton<String>(
                key: Key('lineMenu-$i'),
                tooltip: tx['editLine'],
                icon: const Icon(Icons.more_vert, size: 20),
                onSelected: (v) {
                  t.selected = i;
                  switch (v) {
                    case 'edit':
                      _editLine(focusPrice: false, index: i);
                    case 'discount':
                      _discount();
                    case 'fav':
                      ui.toggleFavorite(l.productId).then((_) {
                        if (panel == 'fav') _loadPanel();
                      });
                    case 'remove':
                      setState(() => t.removeAt(i));
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'edit', child: ListTile(leading: const Icon(Icons.edit_outlined), title: Text(tx['editLine']))),
                  PopupMenuItem(value: 'discount', child: ListTile(leading: const Icon(Icons.percent), title: Text(tx['posDiscount']))),
                  PopupMenuItem(
                      value: 'fav',
                      child: ListTile(
                          leading: Icon(fav ? Icons.star : Icons.star_outline),
                          title: Text(fav ? tx['posFavRemove'] : tx['posFavAdd']))),
                  PopupMenuItem(
                      value: 'remove',
                      child: ListTile(
                          leading: Icon(Icons.delete_outline, color: Brand.danger), title: Text(tx['a_deleteLine']))),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _tinyButton(IconData icon, String tip, VoidCallback onTap) => Tooltip(
        message: tip,
        child: InkResponse(
          onTap: onTap,
          radius: 16,
          child: Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Brand.border)),
            child: Icon(icon, size: 16),
          ),
        ),
      );

  Widget _miniButton(IconData icon, String tip, VoidCallback onTap) => IconButton(
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        icon: Icon(icon, size: 18),
        onPressed: onTap,
      );

  /// Phone: one card per line.
  Widget _lineCard(int i) {
    final l = t.lines[i];
    final below = belowCost(l);
    final selected = i == t.selected;
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      color: selected ? Brand.primary.withValues(alpha: 0.10) : null,
      child: ListTile(
        onTap: () => setState(() => t.selected = i),
        onLongPress: () => _editLine(focusPrice: false, index: i),
        title: Text(l.view.nameFor(context.lang), style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(
          below
              ? '${context.t['belowCostWarn']} (${context.dzd(l.view.actualCostCentimes!)})'
              : '${l.qty} × ${context.dzd(t.unitPrice(l))}${l.discount > 0 ? '  (−${context.dzd(l.discount)})' : ''}',
          style: TextStyle(color: below ? Brand.danger : Brand.muted),
        ),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          _miniButton(Icons.remove_circle_outline, '−', () {
            t.selected = i;
            _changeQty(-1);
          }),
          Text('${l.qty}', style: const TextStyle(fontWeight: FontWeight.w800)),
          _miniButton(Icons.add_circle_outline, '+', () {
            t.selected = i;
            _changeQty(1);
          }),
          IconButton(
              key: Key('editLine-$i'),
              tooltip: context.t['editLine'],
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _editLine(focusPrice: false, index: i)),
        ]),
      ),
    );
  }

  Widget _payPanel(PosLayout layout, {required bool compact, bool scroll = true}) {
    final tx = context.t;
    final total = t.total;
    final given = _paidValue;
    final change = given != null && given > total ? given - total : 0;
    final rest = given != null && given < total ? total - given : 0;
    final customer = _customerName(t.customerId);
    final body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.all(Gap.l),
        decoration: BoxDecoration(color: Brand.ink, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          BigAmount(label: tx['total'], text: context.dzd(total), size: compact ? 40 : 52, amountKey: const Key('total')),
          Text('${t.lines.length} ${tx['posItems']} • ${t.pieces} ${tx['pieces']}'
              '${t.discountTotal > 0 ? ' • ${tx['posDiscount']} −${context.dzd(t.discountTotal)}' : ''}',
              style: const TextStyle(color: Brand.sidebarText, fontSize: 13)),
          if (change > 0 || rest > 0) ...[
            const Divider(color: Brand.sidebarText, height: 18),
            BigAmount(
              label: change > 0 ? tx['posChange'] : tx['posRemaining'],
              text: context.dzd(change > 0 ? change : rest),
              size: 30,
              color: change > 0 ? const Color(0xFF7BE0A0) : Brand.accent,
              amountKey: const Key('changeAmount'),
            ),
          ],
        ]),
      ),
      const SizedBox(height: Gap.s),
      TextField(
        key: const Key('paid'),
        controller: paid,
        focusNode: paidFocus,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        decoration: InputDecoration(labelText: tx['posPaid'], prefixIcon: const Icon(Icons.payments_outlined)),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => run(PosAction.pay),
      ),
      const SizedBox(height: Gap.s),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final m in PaymentMethod.values)
          ChoiceChip(
            key: Key('method-${m.name}'),
            label: Text(tx[m.name]),
            selected: method == m,
            onSelected: (_) => setState(() => method = m),
          ),
      ]),
      if (method == PaymentMethod.card || method == PaymentMethod.mixed) ...[
        const SizedBox(height: Gap.s),
        TextField(key: const Key('cardRef'), controller: cardRef, decoration: InputDecoration(labelText: tx['cardRef'])),
      ],
      const SizedBox(height: Gap.s),
      OutlinedButton.icon(
        key: const Key('customerButton'),
        onPressed: () => run(PosAction.chooseCustomer),
        icon: const Icon(Icons.person_outline),
        label: Text('${tx['customer']}: ${customer ?? tx['posWalkIn']}', overflow: TextOverflow.ellipsis),
      ),
      if (method == PaymentMethod.debt || rest > 0)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(tx['posPartialDebt'], style: TextStyle(color: Brand.muted, fontSize: 12)),
        ),
      if (layout.showNumpad) ...[
        const SizedBox(height: Gap.s),
        NumPad(controller: padTarget, onEnter: () {
          if (identical(padTarget, scan)) {
            _onScan(scan.text);
          } else {
            run(PosAction.pay);
          }
          setState(() {});
        }),
      ],
      const SizedBox(height: Gap.m),
      SizedBox(
        height: 64,
        child: FilledButton.icon(
          key: const Key('payButton'),
          style: FilledButton.styleFrom(
            backgroundColor: ActionTone.confirm.color,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: busy ? null : () => run(PosAction.pay),
          icon: const Icon(Icons.check_circle, size: 28),
          label: Text('${tx['a_pay']}  ${_keyLabel(PosAction.pay) ?? ''}',
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
        ),
      ),
    ]);
    return scroll ? SingleChildScrollView(child: body) : body;
  }

  Widget _actionGrid(PosLayout layout, double width, {int? maxRows}) {
    final tx = context.t;
    // Actions the signed-in user may not do are not shown at all.
    final actions = [for (final a in layout.visible) if (_allowed(a)) a];
    double? extent;
    if (layout.columns > 0) {
      extent = ((width - (layout.columns - 1) * 6) / layout.columns).clamp(64.0, 160.0);
    }
    final ext = extent ?? layout.tileSize.extent;
    final tiles = [
      for (final a in actions)
        ActionTile(
          key: Key('action-${a.name}'),
          icon: posActionIcon(a),
          label: tx['a_${a.name}'],
          shortcut: _keyLabel(a),
          tone: posActionTone(a),
          size: layout.tileSize,
          extent: extent,
          badge: a == PosAction.recallInvoice ? heldCount : null,
          selected: a == PosAction.fullScreen && ui.fullScreen.value,
          onPressed: _allowed(a) && !(busy && (a == PosAction.pay || a == PosAction.debtSale)) ? () => run(a) : null,
        ),
    ];
    final wrap = Wrap(spacing: 6, runSpacing: 6, children: tiles);
    if (maxRows == null) return wrap;
    // Wide screens: the grid keeps at most [maxRows] rows and scrolls.
    return SizedBox(
      height: ext * maxRows + 6 * (maxRows - 1),
      child: SingleChildScrollView(child: wrap),
    );
  }
}

/// Searchable list of customers; returns the id, '' for «walk-in», or
/// '+new' to create one.
class _CustomerPicker extends StatefulWidget {
  const _CustomerPicker({required this.customers});
  final List<Customer> customers;

  @override
  State<_CustomerPicker> createState() => _CustomerPickerState();
}

class _CustomerPickerState extends State<_CustomerPicker> {
  final q = TextEditingController();
  int hi = 0;

  List<Customer> get shown {
    final s = q.text.trim().toLowerCase();
    return [
      for (final c in widget.customers)
        if (s.isEmpty || c.name.toLowerCase().contains(s) || (c.phone ?? '').contains(s)) c
    ];
  }

  @override
  Widget build(BuildContext context) {
    final tx = context.t;
    final list = shown;
    if (hi >= list.length) hi = list.isEmpty ? 0 : list.length - 1;
    return AlertDialog(
      title: Text(tx['posPickCustomer']),
      content: SizedBox(
        width: 420,
        height: 380,
        child: Column(children: [
          Focus(
            onKeyEvent: (_, e) {
              if (e is! KeyDownEvent) return KeyEventResult.ignored;
              if (e.logicalKey == LogicalKeyboardKey.arrowDown) {
                setState(() => hi = (hi + 1).clamp(0, list.isEmpty ? 0 : list.length - 1));
                return KeyEventResult.handled;
              }
              if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
                setState(() => hi = (hi - 1).clamp(0, list.isEmpty ? 0 : list.length - 1));
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: TextField(
              key: const Key('customerSearch'),
              controller: q,
              autofocus: true,
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tx['searchCustomer']),
              onChanged: (_) => setState(() => hi = 0),
              onSubmitted: (_) {
                if (list.isNotEmpty) Navigator.pop(context, list[hi].id);
              },
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: list.isEmpty
                ? Center(child: Text(tx['posNoResults']))
                : ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) => ListTile(
                      key: Key('pickCustomer-$i'),
                      selected: i == hi,
                      leading: const Icon(Icons.person_outline),
                      title: Text(list[i].name),
                      subtitle: list[i].phone == null ? null : Text(list[i].phone!),
                      onTap: () => Navigator.pop(context, list[i].id),
                    ),
                  ),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, ''), child: Text(tx['posWalkIn'])),
        TextButton.icon(
            key: const Key('pickNewCustomer'),
            onPressed: () => Navigator.pop(context, '+new'),
            icon: const Icon(Icons.person_add_alt),
            label: Text(tx['newCustomer'])),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tx['cancel'])),
      ],
    );
  }
}

/// Invoices on hold, newest first.
class _HeldPicker extends StatelessWidget {
  const _HeldPicker({required this.list, required this.customerName});
  final List<HeldInvoice> list;
  final String? Function(String?) customerName;

  @override
  Widget build(BuildContext context) {
    final tx = context.t;
    final sorted = [...list]..sort((a, b) => b.at.compareTo(a.at));
    String two(int v) => v.toString().padLeft(2, '0');
    return AlertDialog(
      title: Text(tx['posHeld']),
      content: SizedBox(
        width: 440,
        height: 360,
        child: sorted.isEmpty
            ? Center(child: Text(tx['posNoHeld']))
            : ListView.builder(
                itemCount: sorted.length,
                itemBuilder: (_, i) {
                  final h = sorted[i];
                  return ListTile(
                    key: Key('held-$i'),
                    autofocus: i == 0,
                    leading: Icon(Icons.pause_circle_outline, color: ActionTone.hold.color),
                    title: Text(context.dzd(h.totalCentimes), style: const TextStyle(fontWeight: FontWeight.w800)),
                    subtitle: Text('${tx['posHeldAt']} ${two(h.at.hour)}:${two(h.at.minute)} • '
                        '${h.lines.length} ${tx['posItems']}'
                        '${customerName(h.customerId) == null ? '' : ' • ${customerName(h.customerId)}'}'),
                    onTap: () => Navigator.pop(context, h),
                  );
                },
              ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tx['cancel']))],
    );
  }
}

/// Product search by name, reference or barcode with live results
/// (↑ ↓ Enter). In [priceCheck] mode it only shows prices and stock.
class _ProductPicker extends StatefulWidget {
  const _ProductPicker({this.initial = '', this.priceCheck = false});
  final String initial;
  final bool priceCheck;

  @override
  State<_ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends State<_ProductPicker> {
  late final q = TextEditingController(text: widget.initial);
  List<ProductView> results = const [];
  int hi = 0;
  int _query = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_query == 0) _search();
  }

  Future<void> _search() async {
    final n = ++_query;
    final catalog = ServicesScope.of(context).catalog;
    final text = q.text.trim();
    final byCode = text.isEmpty ? null : await catalog.findByBarcode(text);
    final found = await catalog.searchProducts(text, limit: 40);
    if (!mounted || n != _query) return;
    setState(() {
      results = [
        if (byCode != null && !byCode.product.archived) byCode,
        for (final v in found)
          if (v.product.id != byCode?.product.id) v,
      ];
      hi = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tx = context.t;
    return AlertDialog(
      title: Text(widget.priceCheck ? tx['posPriceCheckTitle'] : tx['posSearchTitle']),
      content: SizedBox(
        width: 520,
        height: 420,
        child: Column(children: [
          Focus(
            onKeyEvent: (_, e) {
              if (e is! KeyDownEvent) return KeyEventResult.ignored;
              if (e.logicalKey == LogicalKeyboardKey.arrowDown) {
                setState(() => hi = (hi + 1).clamp(0, results.isEmpty ? 0 : results.length - 1));
                return KeyEventResult.handled;
              }
              if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
                setState(() => hi = (hi - 1).clamp(0, results.isEmpty ? 0 : results.length - 1));
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: TextField(
              key: const Key('productSearch'),
              controller: q,
              autofocus: true,
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tx['scanHint']),
              onChanged: (_) => _search(),
              onSubmitted: (_) {
                if (!widget.priceCheck && results.isNotEmpty) Navigator.pop(context, results[hi]);
              },
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: results.isEmpty
                ? Center(child: Text(tx['posNoResults']))
                : ListView.builder(
                    itemCount: results.length,
                    itemBuilder: (_, i) {
                      final v = results[i];
                      final prices = [
                        for (final tier in PriceTier.values)
                          if (v.tierPrices[tier] != null) '${tierLabel(tx, tier)} ${context.dzd(v.tierPrices[tier]!)}'
                      ].join(' • ');
                      return ListTile(
                        key: Key('pick-$i'),
                        selected: i == hi,
                        leading: CircleAvatar(
                            backgroundColor: Brand.primary.withValues(alpha: 0.12),
                            child: Icon(Icons.inventory_2_outlined, color: Brand.primary)),
                        title: Text(v.nameFor(context.lang), style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text('$prices\n${tx['stock']}: ${v.stock}'),
                        isThreeLine: true,
                        onTap: widget.priceCheck ? null : () => Navigator.pop(context, v),
                      );
                    },
                  ),
          ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tx[widget.priceCheck ? 'ok' : 'cancel']))],
    );
  }
}

import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../domain/money.dart';
import '../../domain/permissions.dart';
import '../../services/customer_service.dart';
import '../common.dart';
import '../print/print_ui.dart';
import '../services_scope.dart';
import '../theme.dart';

/// Customers with what each owes; add a customer (duplicates are caught).
class CustomersPage extends StatefulWidget {
  const CustomersPage({super.key});

  @override
  State<CustomersPage> createState() => _CustomersPageState();
}

class _CustomersPageState extends State<CustomersPage> {
  final search = TextEditingController();
  bool debtorsOnly = false;
  List<CustomerBalance>? rows;
  int total = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (rows == null) _load();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final c = ServicesScope.of(context).customers;
    final r = await c.list(query: search.text, debtorsOnly: debtorsOnly);
    final tot = await c.totalDebts();
    if (mounted) setState(() {
      rows = r;
      total = tot;
    });
  }

  Future<void> _add() async {
    final id = await showAddCustomerDialog(context);
    if (id != null) _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('addCustomer'),
        onPressed: _add,
        icon: const Icon(Icons.person_add_alt),
        label: Text(t['addCustomer']),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
          if (!openedOnTop(context)) ...[
            Text(t['customers'],
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
          ],
          Card(
            child: ListTile(
              leading: const Icon(Icons.account_balance_wallet_outlined),
              title: Text(t['totalDebts']),
              trailing: Text(context.dzd(total),
                  key: const Key('totalDebts'),
                  style: const TextStyle(fontWeight: FontWeight.w700, color: Brand.danger)),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('customerSearch'),
            controller: search,
            decoration: InputDecoration(
                hintText: t['searchCustomer'], prefixIcon: const Icon(Icons.search)),
            onChanged: (_) => _load(),
          ),
          SwitchListTile(
            key: const Key('debtorsOnly'),
            contentPadding: EdgeInsets.zero,
            title: Text(t['debtorsOnly']),
            value: debtorsOnly,
            onChanged: (v) {
              debtorsOnly = v;
              _load();
            },
          ),
          if (rows == null)
            const Center(child: CircularProgressIndicator())
          else if (rows!.isEmpty)
            Padding(
                padding: const EdgeInsets.all(24),
                child: Text(t['noLines'], textAlign: TextAlign.center))
          else
            for (final r in rows!)
              Card(
                child: ListTile(
                  key: Key('customer-${r.customer.id}'),
                  leading: CircleAvatar(
                      child: Text(r.customer.name.isEmpty ? '?' : r.customer.name.characters.first)),
                  title: Text(r.customer.name),
                  subtitle: r.customer.phone == null ? null : Text(r.customer.phone!),
                  trailing: Text(
                    r.balanceCentimes > 0 ? context.dzd(r.balanceCentimes) : t['noDebt'],
                    style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: r.balanceCentimes > 0 ? Brand.danger : null),
                  ),
                  onTap: () async {
                    await Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => CustomerDetailPage(customer: r.customer)));
                    _load();
                  },
                ),
              ),
        ]),
      ),
    );
  }
}

/// Asks name and phone; warns about a customer with the same name or
/// phone. Returns the id (new, or the existing one if chosen).
Future<String?> showAddCustomerDialog(BuildContext context) async {
  final t = context.t;
  final svc = ServicesScope.of(context).customers;
  final name = TextEditingController(), phone = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(t['addCustomer']),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
            key: const Key('customerName'),
            controller: name,
            autofocus: true,
            decoration: InputDecoration(labelText: t['customerName'])),
        TextField(
            key: const Key('customerPhone'),
            controller: phone,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(labelText: t['customerPhone'])),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
        FilledButton(
            key: const Key('saveCustomer'),
            onPressed: () => Navigator.pop(d, true),
            child: Text(t['save'])),
      ],
    ),
  );
  if (ok != true || name.text.trim().isEmpty) return null;
  final dup = await svc.findDuplicate(name.text, phone.text);
  if (dup != null) {
    if (!context.mounted) return null;
    final choice = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(t['duplicateCustomer']),
        content: Text('${t['duplicateCustomerBody']} ${dup.name}${dup.phone == null ? '' : ' — ${dup.phone}'}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text(t['cancel'])),
          TextButton(
              key: const Key('saveCustomerAnyway'),
              onPressed: () => Navigator.pop(d, 'new'),
              child: Text(t['saveAnyway'])),
          FilledButton(
              key: const Key('useExistingCustomer'),
              onPressed: () => Navigator.pop(d, 'existing'),
              child: Text(t['useExisting'])),
        ],
      ),
    );
    if (choice == 'existing') return dup.id;
    if (choice != 'new') return null;
    return svc.addCustomer(name: name.text, phone: phone.text, allowDuplicate: true);
  }
  return svc.addCustomer(name: name.text, phone: phone.text);
}

/// One customer: balance, statement, payment, print or share.
class CustomerDetailPage extends StatefulWidget {
  const CustomerDetailPage({super.key, required this.customer});
  final Customer customer;

  @override
  State<CustomerDetailPage> createState() => _CustomerDetailPageState();
}

class _CustomerDetailPageState extends State<CustomerDetailPage> {
  int balance = 0;
  List<StatementLine>? lines;
  late int? limit = widget.customer.debtLimitCentimes;

  Future<void> _setLimit() async {
    final t = context.t;
    final c = TextEditingController(text: limit == null ? '' : dzdInput(limit!));
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(t['debtLimit']),
        content: TextField(
          key: const Key('debtLimitValue'),
          controller: c,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: t['debtLimit'], helperText: t['debtLimitHint']),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
          FilledButton(key: const Key('debtLimitSave'), onPressed: () => Navigator.pop(d, true), child: Text(t['save'])),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final v = c.text.trim().isEmpty ? null : parseDzd(c.text);
    if (c.text.trim().isNotEmpty && v == null) return context.toast(t['invalidNumber']);
    try {
      await ServicesScope.of(context).customers.setDebtLimit(widget.customer.id, v);
      if (mounted) setState(() => limit = v);
    } on PermissionDenied {
      if (mounted) context.toast(t['permDenied']);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (lines == null) _load();
  }

  Future<void> _load() async {
    final c = ServicesScope.of(context).customers;
    final b = await c.balanceOf(widget.customer.id);
    final l = await c.statement(widget.customer.id);
    if (mounted) setState(() {
      balance = b;
      lines = l;
    });
  }

  Future<void> _pay() async {
    final t = context.t;
    final amount = TextEditingController(), note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(t['addPayment']),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('${t['owes']}: ${context.dzd(balance)}'),
          TextField(
              key: const Key('paymentAmount'),
              controller: amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: t['amount'])),
          TextField(controller: note, decoration: InputDecoration(labelText: t['note'])),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
                key: const Key('payAll'),
                onPressed: () => amount.text = dzdInput(balance),
                child: Text(t['payAll'])),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
          FilledButton(
              key: const Key('savePayment'),
              onPressed: () => Navigator.pop(d, true),
              child: Text(t['save'])),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final v = parseDzd(amount.text);
    if (v == null || v <= 0) {
      context.toast(t['invalidNumber']);
      return;
    }
    try {
      await ServicesScope.of(context)
          .customers
          .recordPayment(widget.customer.id, v, note: note.text.trim().isEmpty ? null : note.text.trim());
      if (mounted) context.toast(t['paymentSaved']);
    } on InvalidPaymentException {
      if (mounted) context.toast(t['paymentTooLarge']);
    }
    _load();
  }

  Future<void> _print({required bool share, required bool a4}) async {
    final db = ServicesScope.of(context).db;
    final lang = context.lang;
    final shop = await db.readSetting('shop.name') ?? await db.readSetting('link.shop') ?? '';
    final ps = await printService();
    final bytes = await ps.statementPdf(
      shopName: shop,
      customerName: widget.customer.name,
      customerPhone: widget.customer.phone,
      lines: [
        for (final l in lines ?? const <StatementLine>[])
          (
            at: l.at,
            kind: l.kind,
            amountCentimes: l.amountCentimes,
            balanceCentimes: l.balanceCentimes,
            reference: l.reference
          )
      ],
      balanceCentimes: balance,
      printedAt: DateTime.now(),
      a4: a4,
      lang: lang,
    );
    if (!mounted) return;
    final file = 'releve-${widget.customer.name.replaceAll(RegExp(r'\s+'), '_')}.pdf';
    if (share) {
      await sharePdf(context, bytes, file);
    } else {
      await printPdf(context, bytes, file);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final linked = ServicesScope.of(context).client?.status.value.linked ?? false;
    return Scaffold(
      appBar: AppBar(title: Text(widget.customer.name), actions: [
        PopupMenuButton<String>(
          key: const Key('statementMenu'),
          icon: const Icon(Icons.print_outlined),
          tooltip: t['printStatement'],
          onSelected: (v) => _print(share: v.startsWith('share'), a4: v.endsWith('a4')),
          itemBuilder: (_) => [
            PopupMenuItem(value: 'print-a4', child: Text('${t['print']} — ${t['paperA4']}')),
            PopupMenuItem(value: 'print-80', child: Text('${t['print']} — ${t['paper80']}')),
            PopupMenuItem(value: 'share-a4', child: Text('${t['shareOrSave']} — ${t['paperA4']}')),
          ],
        ),
      ]),
      floatingActionButton: balance > 0
          ? FloatingActionButton.extended(
              key: const Key('addPayment'),
              onPressed: _pay,
              icon: const Icon(Icons.payments_outlined),
              label: Text(t['addPayment']))
          : null,
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
        Card(
          child: ListTile(
            title: Text(t['owes']),
            subtitle: widget.customer.phone == null ? null : Text(widget.customer.phone!),
            trailing: Text(context.dzd(balance),
                key: const Key('customerBalance'),
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: balance > 0 ? Brand.danger : null)),
          ),
        ),
        Card(
          child: ListTile(
            key: const Key('debtLimitTile'),
            leading: const Icon(Icons.speed_outlined),
            title: Text(t['debtLimit']),
            subtitle: Text(limit == null ? t['debtLimitHint'] : context.dzd(limit!)),
            trailing: const Icon(Icons.edit_outlined),
            onTap: _setLimit,
          ),
        ),
        if (linked)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(t['phoneHistoryNote'], style: Theme.of(context).textTheme.bodySmall),
          ),
        const SizedBox(height: 8),
        Text(t['statement'], style: const TextStyle(fontWeight: FontWeight.w700)),
        if (lines == null)
          const Center(child: CircularProgressIndicator())
        else if (lines!.isEmpty)
          Padding(padding: const EdgeInsets.all(16), child: Text(t['noLines']))
        else
          for (final l in lines!.reversed)
            ListTile(
              dense: true,
              leading: Icon(l.kind == 'sale' ? Icons.receipt_long_outlined : Icons.payments_outlined,
                  color: l.amountCentimes > 0 ? Brand.danger : Brand.primary),
              title: Text('${t['st_${l.kind}']}${l.reference == null ? '' : ' — ${l.reference}'}'),
              subtitle: Text(fmtDate(l.at)),
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text((l.amountCentimes > 0 ? '+' : '') + context.dzd(l.amountCentimes)),
                  Text('${t['balance']}: ${context.dzd(l.balanceCentimes)}',
                      style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
      ]),
    );
  }
}

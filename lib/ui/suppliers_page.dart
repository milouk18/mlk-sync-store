import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../data/repo.dart';
import 'widgets.dart';

class SuppliersPage extends StatefulWidget {
  const SuppliersPage({super.key});

  @override
  State<SuppliersPage> createState() => _SuppliersPageState();
}

class _SuppliersPageState extends State<SuppliersPage> {
  List<Supplier> list = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await Repo.suppliers();
    if (!mounted) return;
    setState(() {
      list = l;
      loading = false;
    });
  }

  Future<void> _edit([Supplier? s]) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => SupplierDialog(supplier: s ?? Supplier()),
    );
    if (ok == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        PageHeader(title: tr('suppliers'), actions: [
          FilledButton.icon(
            onPressed: () => _edit(),
            icon: const Icon(Icons.add),
            label: Text(tr('add')),
          ),
        ]),
        Expanded(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : list.isEmpty
                  ? const EmptyView(icon: Icons.local_shipping_outlined)
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (_, i) {
                        final s = list[i];
                        final contacts = [
                          if (s.phone.isNotEmpty) '📞 ${s.phone}',
                          if (s.whatsapp.isNotEmpty) 'WhatsApp ${s.whatsapp}',
                          if (s.viber.isNotEmpty) 'Viber ${s.viber}',
                          if (s.email.isNotEmpty) s.email,
                        ].join('  •  ');
                        return Card(
                          margin: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 4),
                          child: ListTile(
                            leading: CircleAvatar(
                                child: Text(s.name.isEmpty
                                    ? '?'
                                    : s.name.substring(0, 1))),
                            title: Text(s.name),
                            subtitle: contacts.isEmpty ? null : Text(contacts),
                            onTap: () => _edit(s),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                if (await confirmDelete(context)) {
                                  await Repo.deleteSupplier(s.id!);
                                  _load();
                                }
                              },
                            ),
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}

class SupplierDialog extends StatefulWidget {
  final Supplier supplier;
  const SupplierDialog({super.key, required this.supplier});

  @override
  State<SupplierDialog> createState() => _SupplierDialogState();
}

class _SupplierDialogState extends State<SupplierDialog> {
  final _form = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.supplier.name);
  late final phone = TextEditingController(text: widget.supplier.phone);
  late final whatsapp = TextEditingController(text: widget.supplier.whatsapp);
  late final viber = TextEditingController(text: widget.supplier.viber);
  late final email = TextEditingController(text: widget.supplier.email);
  late final address = TextEditingController(text: widget.supplier.address);

  Widget _field(TextEditingController c, String label, IconData icon,
      {bool required = false, TextInputType? type}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextFormField(
        controller: c,
        keyboardType: type,
        decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon)),
        validator: required
            ? (v) => (v == null || v.trim().isEmpty) ? tr('required') : null
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.supplier.id == null ? tr('new_supplier') : tr('edit')),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _field(name, tr('name'), Icons.store, required: true),
                _field(phone, tr('phone'), Icons.phone, type: TextInputType.phone),
                _field(whatsapp, tr('whatsapp'), Icons.chat, type: TextInputType.phone),
                _field(viber, tr('viber'), Icons.forum, type: TextInputType.phone),
                _field(email, tr('email'), Icons.email, type: TextInputType.emailAddress),
                _field(address, tr('address'), Icons.place),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('cancel'))),
        FilledButton(
          onPressed: () async {
            if (!_form.currentState!.validate()) return;
            final s = widget.supplier
              ..name = name.text.trim()
              ..phone = phone.text.trim()
              ..whatsapp = whatsapp.text.trim()
              ..viber = viber.text.trim()
              ..email = email.text.trim()
              ..address = address.text.trim();
            await Repo.saveSupplier(s);
            if (context.mounted) Navigator.pop(context, true);
          },
          child: Text(tr('save')),
        ),
      ],
    );
  }
}

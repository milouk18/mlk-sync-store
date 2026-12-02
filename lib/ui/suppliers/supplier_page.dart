import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../common.dart';
import '../services_scope.dart';
import '../theme.dart';

class SupplierPage extends StatefulWidget {
  const SupplierPage({super.key});

  @override
  State<SupplierPage> createState() => _SupplierPageState();
}

class _SupplierPageState extends State<SupplierPage> {
  List<Supplier> items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await ServicesScope.of(context).catalog.suppliers();
    if (mounted) setState(() => items = r);
  }

  Future<void> _add() async {
    final t = context.t;
    final c = {
      for (final k in ['name', 'phone', 'whatsapp', 'viber', 'email'])
        k: TextEditingController(),
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(t['addSupplier']),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final e in c.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextField(
                  controller: e.value,
                  autofocus: e.key == 'name',
                  keyboardType: e.key == 'email'
                      ? TextInputType.emailAddress
                      : e.key == 'name'
                          ? TextInputType.text
                          : TextInputType.phone,
                  decoration: InputDecoration(
                      labelText: e.key == 'name' ? t['supplier'] : t[e.key]),
                ),
              ),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
          FilledButton(
              onPressed: () => Navigator.pop(d, true), child: Text(t['save'])),
        ],
      ),
    );
    String? v(String k) => c[k]!.text.trim().isEmpty ? null : c[k]!.text.trim();
    if (ok != true || v('name') == null || !mounted) return;
    final catalog = ServicesScope.of(context).catalog;
    final dup = await catalog.findDuplicateSupplier(v('name')!, phone: v('phone') ?? v('whatsapp'));
    if (dup != null) {
      if (!mounted) return;
      final again = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(t['duplicateSupplier']),
          content: Text('${t['duplicateSupplierBody']} ${dup.name}'
              '${dup.phone == null ? '' : ' — ${dup.phone}'}'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
            FilledButton(
                key: const Key('saveSupplierAnyway'),
                onPressed: () => Navigator.pop(d, true),
                child: Text(t['saveAnyway'])),
          ],
        ),
      );
      if (again != true || !mounted) return;
    }
    await catalog.addSupplier(
          name: v('name')!,
          phone: v('phone'),
          whatsapp: v('whatsapp'),
          viber: v('viber'),
          email: v('email'),
        );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: ServicesScope.of(context).catalogLocked
          ? null
          : FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: Text(t['addSupplier']),
      ),
      body: items.isEmpty
          ? Center(
              child: Text(t['noSuppliers'],
                  style: TextStyle(color: Brand.muted)))
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final s = items[i];
                final contacts = [
                  if (s.phone != null) s.phone!,
                  if (s.whatsapp != null) '${t['whatsapp']} ${s.whatsapp}',
                  if (s.viber != null) '${t['viber']} ${s.viber}',
                  if (s.email != null) s.email!,
                ].join(' • ');
                return Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    leading: CircleAvatar(
                        child: Text(s.name.isEmpty ? '?' : s.name.substring(0, 1))),
                    title: Text(s.name,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: contacts.isEmpty ? null : Text(contacts),
                  ),
                );
              },
            ),
    );
  }
}

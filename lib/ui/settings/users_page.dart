import 'dart:convert';

import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../domain/permissions.dart';
import '../../services/auth_service.dart';
import '../common.dart';
import '../design/design.dart';
import '../login/login_page.dart';
import '../services_scope.dart';
import '../theme.dart';

/// Settings → Users and permissions (owner / users with «manage users»).
class UsersPage extends StatefulWidget {
  const UsersPage({super.key});

  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  List<AppUser> users = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  Future<void> _load() async {
    final u = await ServicesScope.of(context).auth.users(includeInactive: true);
    if (mounted) setState(() => users = u);
  }

  String _ruleText(AccountRuleException e) =>
      e.message == 'lastOwner' ? context.t['usersLastOwner'] : context.t['usersCodeRule'];

  Future<void> _add() async {
    final t = context.t;
    final auth = ServicesScope.of(context).auth;
    final first = users.where((u) => u.active).isEmpty;
    final name = TextEditingController();
    final code = TextEditingController();
    final code2 = TextEditingController();
    var role = first ? Role.owner : Role.cashier;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text(first ? t['usersFirstOwner'] : t['usersAdd']),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (first) Text(t['usersFirstHint'], style: TextStyle(color: Brand.muted)),
              TextField(key: const Key('userName'), controller: name, decoration: InputDecoration(labelText: t['name'])),
              const SizedBox(height: 8),
              DropdownButtonFormField<Role>(
                key: const Key('userRole'),
                value: role,
                decoration: InputDecoration(labelText: t['usersRole']),
                items: [
                  for (final r in first ? [Role.owner] : Role.values)
                    DropdownMenuItem(value: r, child: Text(t['role_${r.name}'])),
                ],
                onChanged: (r) => set(() => role = r ?? role),
              ),
              const SizedBox(height: 8),
              TextField(
                  key: const Key('userCode'),
                  controller: code,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: t['loginCode'], helperText: t['usersCodeRule'])),
              TextField(
                  key: const Key('userCode2'),
                  controller: code2,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: t['usersCodeAgain'])),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
            FilledButton(key: const Key('userSave'), onPressed: () => Navigator.pop(d, true), child: Text(t['save'])),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    if (name.text.trim().isEmpty) return context.toast(t['required']);
    if (code.text != code2.text) return context.toast(t['usersCodeMismatch']);
    try {
      await auth.createUser(name: name.text, role: role, code: code.text.trim());
      if (mounted) context.toast(t['saved']);
    } on AccountRuleException catch (e) {
      if (mounted) context.toast(_ruleText(e));
    } on PermissionDenied {
      if (mounted) context.toast(t['permDenied']);
    }
    await _load();
  }

  Future<void> _edit(AppUser u) async {
    final t = context.t;
    final auth = ServicesScope.of(context).auth;
    var role = auth.roleOf(u);
    var perms = auth.permsOf(u);
    var active = u.active;
    final code = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text(u.name),
          content: SizedBox(
            width: 520,
            height: 560,
            child: ListView(children: [
              DropdownButtonFormField<Role>(
                value: role,
                decoration: InputDecoration(labelText: t['usersRole']),
                items: [for (final r in Role.values) DropdownMenuItem(value: r, child: Text(t['role_${r.name}']))],
                onChanged: (r) => set(() {
                  role = r ?? role;
                  perms = defaultPerms(role);
                }),
              ),
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(t['usersActive']),
                  value: active,
                  onChanged: (v) => set(() => active = v)),
              TextField(
                  key: const Key('userNewCode'),
                  controller: code,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: t['usersNewCode'], helperText: t['usersNewCodeHint'])),
              const SizedBox(height: 12),
              Text(t['usersPerms'], style: const TextStyle(fontWeight: FontWeight.w700)),
              for (final p in Perm.values)
                CheckboxListTile(
                  key: Key('perm-${p.name}'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(t['p_${p.name}']),
                  value: role == Role.owner || perms.contains(p),
                  onChanged: role == Role.owner
                      ? null
                      : (v) => set(() => perms = v == true ? ({...perms, p}) : ({...perms}..remove(p))),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
            FilledButton(key: const Key('userUpdate'), onPressed: () => Navigator.pop(d, true), child: Text(t['save'])),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await auth.updateUser(u.id, role: role, perms: perms, active: active);
      if (code.text.trim().isNotEmpty) await auth.setCode(u.id, code.text.trim());
      if (mounted) context.toast(t['saved']);
    } on AccountRuleException catch (e) {
      if (mounted) context.toast(_ruleText(e));
    } on PermissionDenied {
      if (mounted) context.toast(t['permDenied']);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final auth = ServicesScope.of(context).auth;
    return Scaffold(
      appBar: AppBar(title: Text(t['usersTitle'])),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('addUser'),
        onPressed: _add,
        icon: const Icon(Icons.person_add_alt),
        label: Text(users.isEmpty ? t['usersFirstOwner'] : t['usersAdd']),
      ),
      body: ListView(padding: const EdgeInsets.all(Gap.l), children: [
        Text(users.isEmpty ? t['usersNoneHint'] : t['usersHint'], style: TextStyle(color: Brand.muted)),
        const SizedBox(height: Gap.m),
        for (final u in users)
          Card(
            child: ListTile(
              key: Key('user-${u.name}'),
              leading: Icon(roleIcon(auth.roleOf(u)), color: u.active ? Brand.primary : Brand.muted),
              title: Text(u.name, style: TextStyle(decoration: u.active ? null : TextDecoration.lineThrough)),
              subtitle: Text('${t['role_${auth.roleOf(u).name}']} • ${auth.permsOf(u).length} ${t['usersPermsCount']}'),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () => _edit(u),
            ),
          ),
        const SizedBox(height: Gap.l),
        OutlinedButton.icon(
          key: const Key('openAudit'),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AuditPage())),
          icon: const Icon(Icons.receipt_long_outlined),
          label: Text(t['auditTitle']),
        ),
        const SizedBox(height: 80),
      ]),
    );
  }
}

/// Settings → Users → Audit log: who did what, when, where, before/after.
class AuditPage extends StatelessWidget {
  const AuditPage({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final db = ServicesScope.of(context).db;
    String two(int v) => v.toString().padLeft(2, '0');
    String fmt(String? j) {
      if (j == null) return '—';
      try {
        final v = jsonDecode(j);
        if (v is Map) return v.entries.map((e) => '${e.key}: ${e.value}').join(', ');
        return '$v';
      } catch (_) {
        return j;
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(t['auditTitle'])),
      body: FutureBuilder<List<AuditEntry>>(
        future: () async {
          db.access.require(Perm.manageUsers);
          return db.auditTrail();
        }(),
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text(t['permDenied']));
          final list = snap.data;
          if (list == null) return const Center(child: CircularProgressIndicator());
          if (list.isEmpty) return Center(child: Text(t['noLines']));
          return ListView.separated(
            padding: const EdgeInsets.all(Gap.m),
            itemCount: list.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final a = list[i];
              final at = a.at;
              return ListTile(
                dense: true,
                leading: const Icon(Icons.history_edu_outlined),
                title: Text('${t['audit_${a.action}']} — ${a.userName ?? t['auditNobody']}'),
                subtitle: Text(
                  '${two(at.day)}/${two(at.month)}/${at.year} ${two(at.hour)}:${two(at.minute)}'
                  '${a.device == null ? '' : ' • ${a.device}'}'
                  '${a.before == null ? '' : '\n${t['auditBefore']}: ${fmt(a.before)}'}'
                  '${a.after == null ? '' : '\n${t['auditAfter']}: ${fmt(a.after)}'}',
                ),
              );
            },
          );
        },
      ),
    );
  }
}

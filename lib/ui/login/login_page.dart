import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../domain/permissions.dart';
import '../../services/auth_service.dart';
import '../common.dart';
import '../design/design.dart';
import '../services_scope.dart';
import '../shell.dart';
import '../theme.dart';

/// Shows the sign-in screen while accounts exist and nobody is signed in;
/// otherwise the app, built again for each user (his own menus).
class AuthGate extends StatelessWidget {
  const AuthGate({super.key, required this.child});
  final WidgetBuilder child;

  @override
  Widget build(BuildContext context) {
    final auth = ServicesScope.of(context).auth;
    return AnimatedBuilder(
      animation: Listenable.merge([auth.required, auth.current]),
      builder: (context, _) {
        if (auth.required.value && auth.current.value == null) return const LoginPage();
        return KeyedSubtree(key: ValueKey(auth.current.value?.id ?? 'open'), child: child(context));
      },
    );
  }
}

IconData roleIcon(Role r) => switch (r) {
      Role.owner => Icons.workspace_premium_outlined,
      Role.manager => Icons.manage_accounts_outlined,
      Role.cashier => Icons.point_of_sale,
      Role.stock => Icons.inventory_2_outlined,
      Role.accountant => Icons.calculate_outlined,
    };

/// Who is working: tap your name, type your code.
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  List<AppUser> users = const [];
  AppUser? chosen;
  final code = TextEditingController();
  final focus = FocusNode();
  String? error;
  bool busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(_load());
  }

  Future<void> _load() async {
    final u = await ServicesScope.of(context).auth.users();
    if (!mounted) return;
    setState(() {
      users = u;
      if (u.length == 1) chosen = u.first;
    });
  }

  Future<void> _signIn() async {
    final t = context.t;
    final u = chosen;
    if (u == null || busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ServicesScope.of(context).auth.signIn(u.id, code.text.trim());
    } on SignInException catch (e) {
      if (!mounted) return;
      setState(() => error = switch (e.error) {
            SignInError.wrongCode => t['loginWrong'],
            SignInError.tooManyTries => '${t['loginLocked']} ${e.waitSeconds} ${t['seconds']}',
            SignInError.inactive => t['loginInactive'],
          });
      code.clear();
      focus.requestFocus();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final auth = ServicesScope.of(context).auth;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(Gap.xl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const MlkLogo(size: 64),
              const SizedBox(height: Gap.m),
              // Name and slogan on one line (the sign-in screen must keep its
              // height on 1366×768 with the number pad open).
              Text.rich(
                TextSpan(children: [
                  TextSpan(text: t.appTitle, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                  TextSpan(text: '  ${t['appSlogan']}', style: TextStyle(fontSize: 14, color: Brand.muted)),
                ]),
                key: const Key('appSlogan'),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: Gap.xl),
              Text(t['loginWho'], style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: Gap.m),
              Wrap(spacing: Gap.m, runSpacing: Gap.m, alignment: WrapAlignment.center, children: [
                for (final u in users)
                  ActionTile(
                    key: Key('loginUser-${u.name}'),
                    icon: roleIcon(auth.roleOf(u)),
                    label: u.name,
                    shortcut: t['role_${auth.roleOf(u).name}'],
                    tone: chosen?.id == u.id ? ActionTone.confirm : ActionTone.neutral,
                    selected: chosen?.id == u.id,
                    onPressed: () {
                      setState(() {
                        chosen = u;
                        error = null;
                      });
                      code.clear();
                      focus.requestFocus();
                    },
                  ),
              ]),
              if (chosen != null) ...[
                const SizedBox(height: Gap.xl),
                SizedBox(
                  width: 320,
                  child: TextField(
                    key: const Key('loginCode'),
                    controller: code,
                    focusNode: focus,
                    autofocus: true,
                    obscureText: true,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 26, letterSpacing: 8),
                    decoration: InputDecoration(labelText: '${t['loginCode']} — ${chosen!.name}', errorText: error),
                    onSubmitted: (_) => _signIn(),
                  ),
                ),
                const SizedBox(height: Gap.m),
                SizedBox(width: 320, child: NumPad(controller: code, decimal: false, onEnter: _signIn)),
                const SizedBox(height: Gap.m),
                SizedBox(
                  width: 320,
                  height: 56,
                  child: FilledButton.icon(
                    key: const Key('loginGo'),
                    style: FilledButton.styleFrom(backgroundColor: ActionTone.confirm.color),
                    onPressed: busy ? null : _signIn,
                    icon: const Icon(Icons.login),
                    label: Text(t['loginGo'], style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  ),
                ),
              ],
              const SizedBox(height: Gap.l),
              Text(t['loginForgot'], textAlign: TextAlign.center, style: TextStyle(color: Brand.muted)),
            ]),
          ),
        ),
      ),
    );
  }
}

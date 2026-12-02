import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:pointycastle/export.dart';

import '../data/database.dart';
import '../domain/permissions.dart';

/// Every sensitive change leaves a line: user, action, date, device,
/// values before and after.
extension AuditLog on AppDatabase {
  Future<void> audit(String action,
      {String? entity, String? entityId, Object? before, Object? after}) async {
    String? enc(Object? v) => v == null ? null : jsonEncode(v);
    await into(auditEntries).insert(AuditEntriesCompanion.insert(
      action: action,
      userId: Value(access.userId),
      userName: Value(access.userName),
      device: Value(await _deviceLabel(this)),
      entity: Value(entity),
      entityId: Value(entityId),
      before: Value(enc(before)),
      after: Value(enc(after)),
    ));
  }

  Future<List<AuditEntry>> auditTrail({int limit = 300, String? userId, String? action}) =>
      (select(auditEntries)
            ..where((a) =>
                (userId == null ? const Constant(true) : a.userId.equals(userId)) &
                (action == null ? const Constant(true) : a.action.equals(action)))
            ..orderBy([(a) => OrderingTerm.desc(a.at)])
            ..limit(limit))
          .get();
}

String? _device;
Future<String> _deviceLabel(AppDatabase db) async {
  if (_device != null) return _device!;
  var host = '';
  try {
    host = Platform.localHostname;
  } catch (_) {}
  final id = await db.readSetting('device_id') ?? '';
  return _device = [if (host.isNotEmpty) host, if (id.length >= 6) id.substring(0, 6)].join(' · ');
}

/// Why a sign-in failed.
enum SignInError { wrongCode, tooManyTries, inactive }

class SignInException implements Exception {
  const SignInException(this.error, {this.waitSeconds = 0});
  final SignInError error;
  final int waitSeconds;
}

/// A code shorter than 4 characters, or the last owner removed.
class AccountRuleException implements Exception {
  const AccountRuleException(this.message);
  final String message;
}

/// User accounts, signing in and out, and the permissions of the session.
///
/// No account: everything is open (as before accounts existed). As soon as
/// the owner creates the first account (always an owner), signing in is
/// required and each service checks the permissions of the signed-in user.
class AuthService {
  AuthService(this.db);
  final AppDatabase db;

  /// The signed-in user (null: nobody, or no accounts yet).
  final current = ValueNotifier<AppUser?>(null);

  /// True once accounts exist: the app shows the sign-in screen.
  final required = ValueNotifier<bool>(false);

  final _fails = <String, ({int count, DateTime until})>{};
  static const maxTries = 5;
  static const lockSeconds = 60;
  static const iterations = 60000;

  /// Reads whether accounts exist (at start, and after a restore).
  Future<void> load() async {
    final any = await hasUsers();
    required.value = any;
    if (!any) {
      db.access = const OpenAccess();
      current.value = null;
    } else if (current.value == null) {
      db.access = const LockedAccess();
    }
  }

  Future<bool> hasUsers() async =>
      (await (db.select(db.appUsers)..where((u) => u.active.equals(true))).get()).isNotEmpty;

  Future<List<AppUser>> users({bool includeInactive = false}) => (db.select(db.appUsers)
        ..where((u) => includeInactive ? const Constant(true) : u.active.equals(true))
        ..orderBy([(u) => OrderingTerm.asc(u.name)]))
      .get();

  Set<Perm> permsOf(AppUser u) => decodePerms(u.perms);
  Role roleOf(AppUser u) => Role.values.firstWhere((r) => r.name == u.role, orElse: () => Role.cashier);

  // ── codes ───────────────────────────────────────────────────────────

  static Uint8List _derive(String code, Uint8List salt, int iter) {
    final d = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))..init(Pbkdf2Parameters(salt, iter, 32));
    return d.process(Uint8List.fromList(utf8.encode(code)));
  }

  /// `pbkdf2-sha256$iter$salt$hash`; never the code itself.
  static String hashSecret(String code, {int iter = iterations}) {
    final r = Random.secure();
    final salt = Uint8List.fromList(List.generate(16, (_) => r.nextInt(256)));
    return 'pbkdf2-sha256\$$iter\$${base64Encode(salt)}\$${base64Encode(_derive(code, salt, iter))}';
  }

  static bool checkCode(String code, String stored) {
    final p = stored.split('\$');
    if (p.length != 4 || p[0] != 'pbkdf2-sha256') return false;
    final iter = int.tryParse(p[1]) ?? 0;
    if (iter < 1000) return false;
    final got = _derive(code, base64Decode(p[2]), iter);
    final want = base64Decode(p[3]);
    if (got.length != want.length) return false;
    var diff = 0;
    for (var i = 0; i < got.length; i++) {
      diff |= got[i] ^ want[i];
    }
    return diff == 0;
  }

  static void _checkRule(String code) {
    if (code.trim().length < 4) throw const AccountRuleException('code');
  }

  // ── accounts ────────────────────────────────────────────────────────

  /// Creates an account. The first one is always the owner and signs in.
  Future<String> createUser({required String name, required Role role, required String code, Set<Perm>? perms}) async {
    _checkRule(code);
    final first = !await hasUsers();
    if (!first) db.access.require(Perm.manageUsers);
    final r = first ? Role.owner : role;
    final p = first ? defaultPerms(Role.owner) : (perms ?? defaultPerms(r));
    final id = newId();
    final hash = await compute(_hashIsolate, code);
    await db.into(db.appUsers).insert(AppUsersCompanion.insert(
        id: Value(id), name: name.trim(), role: r.name, pinHash: hash, perms: encodePerms(p)));
    if (first) {
      final u = await (db.select(db.appUsers)..where((x) => x.id.equals(id))).getSingle();
      _signIn(u);
      required.value = true;
    }
    await db.audit('user.create', entity: 'user', entityId: id, after: {'name': name, 'role': r.name, 'perms': encodePerms(p)});
    return id;
  }

  Future<void> updateUser(String id, {String? name, Role? role, Set<Perm>? perms, bool? active}) async {
    db.access.require(Perm.manageUsers);
    final before = await (db.select(db.appUsers)..where((u) => u.id.equals(id))).getSingle();
    final newRole = role ?? roleOf(before);
    final newActive = active ?? before.active;
    // There is always an active owner with every permission.
    if (roleOf(before) == Role.owner && (newRole != Role.owner || !newActive)) {
      final owners = (await users()).where((u) => roleOf(u) == Role.owner).length;
      if (owners <= 1) throw const AccountRuleException('lastOwner');
    }
    final newPerms = newRole == Role.owner ? defaultPerms(Role.owner) : (perms ?? permsOf(before));
    await (db.update(db.appUsers)..where((u) => u.id.equals(id))).write(AppUsersCompanion(
      name: name == null ? const Value.absent() : Value(name.trim()),
      role: Value(newRole.name),
      perms: Value(encodePerms(newPerms)),
      active: Value(newActive),
    ));
    await db.audit('user.update', entity: 'user', entityId: id, before: {
      'name': before.name,
      'role': before.role,
      'perms': before.perms,
      'active': before.active,
    }, after: {
      'name': name ?? before.name,
      'role': newRole.name,
      'perms': encodePerms(newPerms),
      'active': newActive,
    });
    // The signed-in user's own rights change at once.
    if (current.value?.id == id) {
      final u = await (db.select(db.appUsers)..where((x) => x.id.equals(id))).getSingle();
      if (u.active) {
        _signIn(u);
      } else {
        signOut();
      }
    }
  }

  /// A user changes his own code (or the owner/manager resets another's).
  Future<void> setCode(String id, String code) async {
    _checkRule(code);
    if (current.value?.id != id) db.access.require(Perm.manageUsers);
    await (db.update(db.appUsers)..where((u) => u.id.equals(id)))
        .write(AppUsersCompanion(pinHash: Value(await compute(_hashIsolate, code))));
    await db.audit('user.code', entity: 'user', entityId: id);
  }

  // ── session ─────────────────────────────────────────────────────────

  Future<AppUser> signIn(String userId, String code, {DateTime? now}) async {
    final t = now ?? DateTime.now();
    final f = _fails[userId];
    if (f != null && f.count >= maxTries && t.isBefore(f.until)) {
      throw SignInException(SignInError.tooManyTries, waitSeconds: f.until.difference(t).inSeconds + 1);
    }
    final u = await (db.select(db.appUsers)..where((x) => x.id.equals(userId))).getSingleOrNull();
    if (u == null || !u.active) throw const SignInException(SignInError.inactive);
    final ok = await compute(_checkIsolate, (code, u.pinHash));
    if (!ok) {
      final n = (f == null || !t.isBefore(f.until)) ? 1 : f.count + 1;
      _fails[userId] = (count: n, until: t.add(const Duration(seconds: lockSeconds)));
      final prev = db.access;
      db.access = UserAccess(u.id, u.name, const {});
      await db.audit('login.failed', entity: 'user', entityId: u.id);
      db.access = prev;
      if (n >= maxTries) throw const SignInException(SignInError.tooManyTries, waitSeconds: lockSeconds);
      throw const SignInException(SignInError.wrongCode);
    }
    _fails.remove(userId);
    _signIn(u);
    await db.audit('login', entity: 'user', entityId: u.id);
    return u;
  }

  void _signIn(AppUser u) {
    db.access = UserAccess(u.id, u.name, permsOf(u), role: roleOf(u));
    current.value = u;
  }

  void signOut() {
    current.value = null;
    db.access = required.value ? const LockedAccess() : const OpenAccess();
  }
}

String _hashIsolate(String code) => AuthService.hashSecret(code);
bool _checkIsolate((String, String) a) => AuthService.checkCode(a.$1, a.$2);

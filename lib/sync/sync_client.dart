import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../data/database.dart';
import '../domain/periods.dart';
import '../services/inventory_service.dart';
import 'protocol.dart';
import 'sync_store.dart';

enum LinkState {
  /// Not paired with any computer.
  unlinked,

  /// Paired; trying to reach the computer.
  connecting,

  /// The computer answered (checked with a real request).
  connected,

  /// Paired, but the computer can't be reached right now.
  offline,

  /// The computer no longer accepts this phone.
  unpaired,
}

@immutable
class SyncStatus {
  const SyncStatus({
    required this.state,
    this.pending = 0,
    this.problem,
    this.lastSyncAt,
    this.shopName = '',
    this.rejectedReason,
    this.conflicts = 0,
  });

  final LinkState state;

  /// Phone changes the computer could not apply because the same field was
  /// changed there too: the owner must choose.
  final int conflicts;

  /// Sales saved on this phone and not yet confirmed by the computer.
  final int pending;
  final SyncProblem? problem;
  final DateTime? lastSyncAt;
  final String shopName;
  final String? rejectedReason;

  bool get linked => state != LinkState.unlinked;

  /// Everything confirmed by the computer.
  bool get allSynced => state == LinkState.connected && pending == 0;
}

/// Result of «مزامنة فترة».
class PeriodSyncResult {
  const PeriodSyncResult({
    required this.selected,
    required this.confirmed,
    required this.leftInPeriod,
    required this.leftTotal,
    this.problem,
  });

  /// Sales and changes of the period (with what they needed) sent.
  final int selected;

  /// Of those, confirmed by the computer.
  final int confirmed;

  /// Still waiting inside the period / in total after the run.
  final int leftInPeriod, leftTotal;

  /// Why the computer could not be reached, if so.
  final SyncProblem? problem;
}

/// What the phone saw when it probed an address typed by hand.
class HubProbe {
  const HubProbe(this.host, this.port, this.fingerprint, this.shopName);
  final String host;
  final int port;
  final String fingerprint;
  final String shopName;
}

/// Runs [body] so that no network error can escape as an uncaught error.
///
/// dart:io's HttpClient can report a connection reset twice: once to the
/// awaited future and once more to the zone. The second copy is dropped;
/// a raw network error that reaches us first becomes «hubUnreachable».
Future<T> guardNetwork<T>(Future<T> Function() body) {
  final done = Completer<T>();
  void fail(Object e, StackTrace st) {
    if (done.isCompleted) return; // stray duplicate after the call ended
    done.completeError(
        e is SocketException || e is HttpException || e is HandshakeException || e is TimeoutException
            ? SyncFailure(SyncProblem.hubUnreachable, '$e')
            : e,
        st);
  }

  runZonedGuarded(() async {
    try {
      final r = await body();
      if (!done.isCompleted) done.complete(r);
    } catch (e, st) {
      fail(e, st);
    }
  }, fail);
  return done.future;
}

/// HTTPS calls to the shop computer. The certificate must match the
/// fingerprint saved when pairing — otherwise nothing is sent.
class HubApi {
  HubApi({
    required this.hosts,
    required this.port,
    required this.fingerprint,
    this.token,
    this.timeout = const Duration(seconds: 8),
  });

  final List<String> hosts;
  final int port;
  final String fingerprint;
  final String? token;
  final Duration timeout;

  /// The host that answered last time is tried first.
  String? workingHost;

  Future<({int status, Map<String, dynamic>? body})> call(String method, String path,
          {Object? body, Map<String, String>? query}) =>
      guardNetwork(() => _call(method, path, body: body, query: query));

  Future<({int status, Map<String, dynamic>? body})> _call(String method, String path,
      {Object? body, Map<String, String>? query}) async {
    final order = [if (workingHost != null) workingHost!, ...hosts.where((h) => h != workingHost)];
    SyncFailure? last;
    for (final host in order) {
      var mismatch = false;
      final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
        ..connectionTimeout = const Duration(seconds: 4)
        ..badCertificateCallback = (cert, h, p) {
          final ok = fingerprintOfDer(cert.der) == fingerprint;
          if (!ok) mismatch = true;
          return ok;
        };
      try {
        final uri = Uri(scheme: 'https', host: host, port: port, path: path, queryParameters: query);
        final req = await client.openUrl(method, uri).timeout(timeout);
        req.headers.set(protocolHeader, '$syncProtocol');
        if (token != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        if (body != null) {
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(body));
        }
        final res = await req.close().timeout(timeout);
        final cert = res.certificate;
        if (cert == null || fingerprintOfDer(cert.der) != fingerprint) {
          throw SyncFailure(SyncProblem.wrongHub);
        }
        final text = await utf8.decodeStream(res).timeout(timeout);
        workingHost = host;
        Map<String, dynamic>? json;
        if (text.isNotEmpty) {
          try {
            json = (jsonDecode(text) as Map).cast<String, dynamic>();
          } catch (_) {}
        }
        return (status: res.statusCode, body: json);
      } on SyncFailure {
        rethrow;
      } on HandshakeException catch (e) {
        last = mismatch
            ? SyncFailure(SyncProblem.wrongHub)
            : SyncFailure(SyncProblem.hubUnreachable, '$e');
        if (mismatch) throw last;
      } on SocketException catch (e) {
        last = SyncFailure(SyncProblem.hubUnreachable, '$e');
      } on TimeoutException catch (e) {
        last = SyncFailure(SyncProblem.hubUnreachable, '$e');
      } on HttpException catch (e) {
        // Connection cut in the middle (for example after the computer saved).
        last = SyncFailure(SyncProblem.hubUnreachable, '$e');
      } finally {
        client.close(force: true);
      }
    }
    if (last?.problem == SyncProblem.hubUnreachable && !await hasLocalNetwork()) {
      throw SyncFailure(SyncProblem.noNetwork);
    }
    throw last ?? SyncFailure(SyncProblem.hubUnreachable);
  }

  /// Turns the computer's answer into a [SyncFailure] when it refused.
  static Map<String, dynamic> ok(({int status, Map<String, dynamic>? body}) r) {
    if (r.status >= 200 && r.status < 300) return r.body ?? const {};
    final err = r.body?['error'];
    throw SyncFailure(switch ((r.status, err)) {
      (401, _) => SyncProblem.unpaired,
      (426, _) => SyncProblem.protocolMismatch,
      (403, 'bad_code') => SyncProblem.badCode,
      (403, 'expired_code') => SyncProblem.codeExpired,
      (403, 'too_many_attempts') => SyncProblem.tooManyAttempts,
      _ => SyncProblem.serverError,
    }, '${r.status} $err');
  }

  /// Connects to an address typed by hand without trusting it yet, to show
  /// the owner the certificate fingerprint to compare with the computer.
  static Future<HubProbe> probe(String host, int port) =>
      guardNetwork(() => _probe(host, port));

  static Future<HubProbe> _probe(String host, int port) async {
    String? fp;
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = const Duration(seconds: 4)
      ..badCertificateCallback = (cert, h, p) {
        fp = fingerprintOfDer(cert.der);
        return true;
      };
    try {
      final req = await client
          .getUrl(Uri(scheme: 'https', host: host, port: port, path: '/v1/info'))
          .timeout(const Duration(seconds: 8));
      final res = await req.close().timeout(const Duration(seconds: 8));
      final text = await utf8.decodeStream(res);
      final body = (jsonDecode(text) as Map).cast<String, dynamic>();
      if (body['app'] != 'mlk-sync-store') throw SyncFailure(SyncProblem.wrongHub);
      if (body['protocol'] != syncProtocol) throw SyncFailure(SyncProblem.protocolMismatch);
      fp ??= res.certificate == null ? null : fingerprintOfDer(res.certificate!.der);
      if (fp == null) throw SyncFailure(SyncProblem.wrongHub);
      return HubProbe(host, port, fp!, '${body['shopName'] ?? ''}');
    } on SyncFailure {
      rethrow;
    } on FormatException {
      throw SyncFailure(SyncProblem.wrongHub);
    } catch (e) {
      if (!await hasLocalNetwork()) throw SyncFailure(SyncProblem.noNetwork);
      throw SyncFailure(SyncProblem.hubUnreachable, '$e');
    } finally {
      client.close(force: true);
    }
  }
}

/// Runs on the phone: pairs with the shop computer, sends the sales saved
/// on the phone, and copies products, prices and stock from the computer.
class SyncClient {
  SyncClient(
    this.db, {
    this.interval = const Duration(seconds: 8),
    this.useDiscovery = true,
    String? deviceName,
  }) : _deviceName = deviceName;

  final AppDatabase db;
  final Duration interval;
  final bool useDiscovery;
  final String? _deviceName;
  late final SyncStore store = SyncStore(db);

  final status = ValueNotifier<SyncStatus>(const SyncStatus(state: LinkState.unlinked));

  Timer? _timer;
  Future<SyncStatus>? _running;
  bool _again = false;
  HubApi? _api;

  Future<void> start() async {
    await refresh();
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) => _background());
    _background();
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }

  /// A round nobody waits for (timer, after a sale): an error there (the
  /// app closing its database mid-round) must never crash the app; the next
  /// round retries.
  void _background() => unawaited(syncNow().then<void>((_) {}, onError: (Object e) {
        debugPrint('background sync: $e');
      }));

  /// Sync soon (after a sale).
  void kick() => _background();

  /// Reloads the status from the database (link + pending count).
  Future<void> refresh() async {
    final link = await LinkSettings.load(db);
    final pending = await store.pendingCount();
    final cur = status.value;
    status.value = SyncStatus(
      state: link == null
          ? LinkState.unlinked
          : (cur.state == LinkState.unlinked ? LinkState.connecting : cur.state),
      pending: pending,
      problem: link == null ? null : cur.problem,
      lastSyncAt: cur.lastSyncAt,
      shopName: link?.shopName ?? '',
      rejectedReason: await store.pendingError(),
      conflicts: (await store.conflicts()).length,
    );
  }

  /// Pairs with the computer shown in [info], then checks the link with a
  /// real request: only then is the phone "connected".
  Future<SyncStatus> pair(PairingInfo info) async {
    final api = HubApi(hosts: info.hosts, port: info.port, fingerprint: info.fingerprint);
    final deviceId = await store.deviceId();
    final res = HubApi.ok(await api.call('POST', '/v1/pair', body: {
      'code': info.code,
      'deviceId': deviceId,
      'deviceName': _deviceName ?? 'Android ${deviceId.substring(0, 4).toUpperCase()}',
    }));
    final previousHub = await db.readSetting(LinkKeys.hubId);
    final hosts = [if (api.workingHost != null) api.workingHost!, ...info.hosts.where((h) => h != api.workingHost)];
    await LinkSettings(
      hosts: hosts,
      port: info.port,
      fingerprint: info.fingerprint,
      token: '${res['token']}',
      hubId: '${res['hubId']}',
      shopName: '${res['shopName'] ?? info.shopName}',
    ).save(db);
    if (previousHub != res['hubId']) await db.writeSetting(LinkKeys.rev, '');
    _api = null;
    status.value = SyncStatus(state: LinkState.connecting, pending: await store.pendingCount());
    return syncNow();
  }

  /// Forgets the computer on this phone. Unsent sales stay on the phone and
  /// are sent if it is linked again to the same computer.
  Future<void> unlink() async {
    await LinkSettings.clear(db);
    _api = null;
    status.value = SyncStatus(state: LinkState.unlinked, pending: await store.pendingCount());
  }

  /// One full round: check the link, send queued sales, copy the catalog.
  /// Calls made while a round runs are merged into one more round.
  Future<SyncStatus> syncNow() {
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = () async {
      try {
        do {
          _again = false;
          await _round();
        } while (_again);
      } finally {
        _running = null;
      }
      return status.value;
    }();
  }

  Future<void> _round() async {
    final link = await LinkSettings.load(db);
    if (link == null) {
      status.value = SyncStatus(state: LinkState.unlinked, pending: await store.pendingCount());
      return;
    }
    final api = _api ??= HubApi(
        hosts: link.hosts, port: link.port, fingerprint: link.fingerprint, token: link.token);
    try {
      try {
        HubApi.ok(await api.call('GET', '/v1/ping'));
      } on SyncFailure catch (e) {
        if (e.problem != SyncProblem.hubUnreachable || !await _rediscover(link)) rethrow;
        HubApi.ok(await _api!.call('GET', '/v1/ping'));
      }
      final a = _api!;
      final only = _only;
      if (only == null) {
        // Phone → computer: changes first (a new product before its sales).
        while (true) {
          final ops = await store.pendingOps(limit: 50);
          if (ops.isEmpty || !await _sendOps(a, ops)) break;
        }
        while (true) {
          final batch = await store.pendingSalePayloads();
          if (batch.isEmpty || !await _sendSales(a, batch)) break;
        }
      } else {
        // «مزامنة فترة»: only what was chosen, the rest keeps waiting.
        if (only.ops.isNotEmpty) await _sendOps(a, only.ops);
        if (only.saleIds.isNotEmpty) {
          await _sendSales(a, await store.salePayloads(only.saleIds));
        }
      }
      // Computer → phone: products, prices, stock (only when changed).
      final since = await db.readSetting(LinkKeys.rev);
      final snap = await a.call('GET', '/v1/snapshot',
          query: {if (since != null && since.isNotEmpty) 'since': since});
      if (snap.status != 304) {
        final body = HubApi.ok(snap);
        await store.applySnapshot(body);
        await db.writeSetting(LinkKeys.rev, '${body['rev']}');
      }
      final reason = await store.pendingError();
      status.value = SyncStatus(
        state: LinkState.connected,
        pending: await store.pendingCount(),
        lastSyncAt: DateTime.now(),
        shopName: link.shopName,
        problem: reason == null ? null : SyncProblem.saleRejected,
        rejectedReason: reason,
        conflicts: (await store.conflicts()).length,
      );
    } catch (err) {
      // Anything else (a stray I/O error, a bad answer) must not stop the
      // phone from retrying on the next round.
      final e = err is SyncFailure ? err : SyncFailure(SyncProblem.serverError, '$err');
      if (err is! SyncFailure) debugPrint('sync round: $err');
      status.value = SyncStatus(
        state: e.problem == SyncProblem.unpaired ? LinkState.unpaired : LinkState.offline,
        pending: await store.pendingCount(),
        problem: e.problem,
        lastSyncAt: status.value.lastSyncAt,
        shopName: link.shopName,
        rejectedReason: await store.pendingError(),
        conflicts: (await store.conflicts()).length,
      );
    }
  }

  /// Sends phone changes; true when all were answered «saved/duplicate».
  Future<bool> _sendOps(HubApi a, List<SyncOp> ops) async {
    final res = HubApi.ok(
        await a.call('POST', '/v1/ops', body: {'ops': [for (final o in ops) store.opToWire(o)]}));
    var allOk = true;
    final results = res['results'] as List? ?? const [];
    for (final r in results) {
      final m = (r as Map).cast<String, dynamic>();
      await store.recordOpResult(m);
      if (m['status'] != 'saved' && m['status'] != 'duplicate') allOk = false;
    }
    return allOk && results.isNotEmpty;
  }

  /// Sends sales; true when all were confirmed.
  Future<bool> _sendSales(HubApi a, List<Map<String, dynamic>> batch) async {
    final res = HubApi.ok(await a.call('POST', '/v1/sales', body: {'sales': batch}));
    final acked = <String>[];
    var rejected = 0;
    for (final r in (res['results'] as List? ?? const [])) {
      final m = (r as Map).cast<String, dynamic>();
      if (m['status'] == 'saved' || m['status'] == 'duplicate') {
        acked.add('${m['saleId']}');
      } else {
        rejected++;
        await store.markRejected('${m['saleId']}', '${m['error'] ?? 'rejected'}');
      }
    }
    await store.markSynced(acked);
    return rejected == 0 && acked.isNotEmpty;
  }

  ({List<SyncOp> ops, List<String> saleIds})? _only;

  /// «مزامنة فترة»: sends now the sales and changes made in [period]
  /// (Algiers time) with what they need first; the others stay in the
  /// normal queue. Running it again changes nothing on the computer.
  Future<PeriodSyncResult> syncPeriod(Period period) async {
    while (_running != null) {
      await _running;
    }
    final pick = await store.selectionForPeriod(period);
    final selected = pick.ops.length + pick.saleIds.length;
    _only = pick;
    try {
      await syncNow();
    } finally {
      _only = null;
    }
    var confirmed = 0;
    for (final o in pick.ops) {
      final row = await (db.select(db.syncOps)..where((x) => x.id.equals(o.id))).getSingle();
      if (row.state == 'synced') confirmed++;
    }
    for (final id in pick.saleIds) {
      if (await store.isSynced(id)) confirmed++;
    }
    final s = status.value;
    return PeriodSyncResult(
      selected: selected,
      confirmed: confirmed,
      leftInPeriod: await store.pendingInPeriod(period),
      leftTotal: await store.pendingCount(),
      problem: s.state == LinkState.connected ? null : s.problem,
    );
  }

  /// Period stock report from the computer (it has the full history).
  Future<List<StockReportRow>> remoteStockReport(Period period) async {
    final link = await LinkSettings.load(db);
    if (link == null) throw SyncFailure(SyncProblem.hubUnreachable);
    final api = _api ??= HubApi(
        hosts: link.hosts, port: link.port, fingerprint: link.fingerprint, token: link.token);
    String day(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final body = HubApi.ok(await api.call('GET', '/v1/stock-report',
        query: {'from': day(period.firstDay), 'to': day(period.lastDay)}));
    return [
      for (final r in body['rows'] as List? ?? const [])
        StockReportRow.fromJson((r as Map).cast<String, dynamic>()),
    ];
  }

  /// The computer may have a new address (router gave it another one):
  /// ask on the local network. True when found at a new address.
  Future<bool> _rediscover(LinkSettings link) async {
    if (!useDiscovery || link.hubId.isEmpty) return false;
    RawDatagramSocket? s;
    try {
      s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0)..broadcastEnabled = true;
      final found = Completer<(String, int)?>();
      s.listen((e) {
        if (e != RawSocketEvent.read) return;
        final d = s!.receive();
        if (d == null) return;
        final m = RegExp(r'^MLKSYNC!(.+):(\d+)$').firstMatch(utf8.decode(d.data, allowMalformed: true));
        if (m != null && m.group(1) == link.hubId && !found.isCompleted) {
          found.complete((d.address.address, int.parse(m.group(2)!)));
        }
      });
      s.send(utf8.encode('MLKSYNC?${link.hubId}'), InternetAddress('255.255.255.255'), discoveryPort);
      final r = await found.future.timeout(const Duration(seconds: 2), onTimeout: () => null);
      if (r == null) return false;
      final updated = LinkSettings(
        hosts: [r.$1, ...link.hosts.where((h) => h != r.$1)],
        port: r.$2,
        fingerprint: link.fingerprint,
        token: link.token,
        hubId: link.hubId,
        shopName: link.shopName,
      );
      await updated.save(db);
      _api = HubApi(hosts: updated.hosts, port: updated.port, fingerprint: link.fingerprint, token: link.token);
      return true;
    } catch (_) {
      return false;
    } finally {
      s?.close();
    }
  }
}

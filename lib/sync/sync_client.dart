import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../data/database.dart';
import '../domain/period.dart';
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
  });

  final LinkState state;

  /// Sales and product/stock changes saved on this phone and not yet
  /// confirmed by the computer.
  final int pending;
  final SyncProblem? problem;
  final DateTime? lastSyncAt;
  final String shopName;
  final String? rejectedReason;

  bool get linked => state != LinkState.unlinked;

  /// Everything confirmed by the computer.
  bool get allSynced => state == LinkState.connected && pending == 0;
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
    this.clock = DateTime.now,
  });

  /// The phone's clock (sent with each request).
  final DateTime Function() clock;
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
        req.headers.set(clockHeader, '${clock().millisecondsSinceEpoch}');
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
    this.clock = DateTime.now,
  }) : _deviceName = deviceName;

  /// This phone's clock (tests move it to check a wrong phone time).
  final DateTime Function() clock;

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
    _timer = Timer.periodic(interval, (_) => unawaited(syncNow()));
    unawaited(syncNow());
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }

  /// Waits until the round in progress (if any) is over.
  Future<void> idle() async {
    final r = _running;
    if (r != null) await r;
  }

  /// Sync soon (after a sale).
  void kick() => unawaited(syncNow());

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
    );
  }

  /// Pairs with the computer shown in [info], then checks the link with a
  /// real request: only then is the phone "connected".
  Future<SyncStatus> pair(PairingInfo info) async {
    final api = HubApi(
        hosts: info.hosts, port: info.port, fingerprint: info.fingerprint, clock: clock);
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
    await store.ensureBarcodeBlock(assigned: (res['barcodeBlock'] as num?)?.toInt());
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
          try {
            await _round();
          } catch (e) {
            // Never an uncaught error from a background round (for example
            // the database closed while a round was finishing).
            debugPrint('sync round stopped: $e');
          }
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
        hosts: link.hosts,
        port: link.port,
        fingerprint: link.fingerprint,
        token: link.token,
        clock: clock);
    try {
      try {
        HubApi.ok(await api.call('GET', '/v1/ping'));
      } on SyncFailure catch (e) {
        if (e.problem != SyncProblem.hubUnreachable || !await _rediscover(link)) rethrow;
        HubApi.ok(await _api!.call('GET', '/v1/ping'));
      }
      final a = _api!;
      // Phone → computer: products added/edited/archived on the phone
      // first (a sale may be of a new product), then sales, then stock
      // changes (a count is compared with the stock after those sales).
      await _sendOps(a, OpKinds.catalog);
      while (true) {
        final batch = await store.pendingSalePayloads();
        if (batch.isEmpty) break;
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
        if (rejected > 0 || acked.isEmpty) break;
      }
      await _sendOps(a, OpKinds.stock);
      // Nothing left waiting: tell the computer that everything recorded
      // before this moment has arrived (count drafts can be approved).
      // The time is taken first: a sale recorded after it is not covered.
      final checkedAt = clock();
      if (await store.pendingCount() == 0) {
        HubApi.ok(await a.call('POST', '/v1/done',
            body: {'checkedAt': checkedAt.millisecondsSinceEpoch}));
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
      );
    } catch (err) {
      // Anything else (a stray I/O error, a bad answer) must not stop the
      // phone from retrying on the next round.
      final e = err is SyncFailure ? err : SyncFailure(SyncProblem.serverError, '$err');
      if (err is! SyncFailure) debugPrint('sync round: $err');
      var pending = status.value.pending;
      String? reason = status.value.rejectedReason;
      try {
        pending = await store.pendingCount();
        reason = await store.pendingError();
      } catch (_) {}
      status.value = SyncStatus(
        state: e.problem == SyncProblem.unpaired ? LinkState.unpaired : LinkState.offline,
        pending: pending,
        problem: e.problem,
        lastSyncAt: status.value.lastSyncAt,
        shopName: link.shopName,
        rejectedReason: reason,
      );
    }
  }

  /// Sends the waiting changes of these kinds; each one stays waiting until
  /// the computer confirms it (`saved`, or `duplicate` when it already had it).
  Future<void> _sendOps(HubApi a, List<String> kinds) async {
    while (true) {
      final batch = await store.pendingOpPayloads(kinds);
      if (batch.isEmpty) return;
      final res = HubApi.ok(await a.call('POST', '/v1/ops', body: {'ops': batch}));
      final acked = <String>[];
      var rejected = 0;
      for (final r in (res['results'] as List? ?? const [])) {
        final m = (r as Map).cast<String, dynamic>();
        if (m['status'] == 'saved' || m['status'] == 'duplicate') {
          acked.add('${m['id']}');
        } else {
          rejected++;
          await store.markOpRejected('${m['id']}', '${m['error'] ?? 'rejected'}');
        }
      }
      await store.markOpsSynced(acked);
      if (rejected > 0 || acked.isEmpty) return;
    }
  }

  /// «Sync a period»: sends every sale and change of [period] again (the
  /// computer keeps one copy of each) and copies everything back.
  Future<({int requeued, SyncStatus status})> syncPeriod(Period period) async {
    final n = await store.requeuePeriod(period);
    await refresh();
    return (requeued: n, status: await syncNow());
  }

  /// The inventory of [period] as the shop computer sees it (all phones
  /// and the computer together). Throws [SyncFailure] when unreachable.
  Future<InventoryReport> fetchInventory(Period period) async {
    final link = await LinkSettings.load(db);
    if (link == null) throw SyncFailure(SyncProblem.unpaired);
    final api = _api ??= HubApi(
        hosts: link.hosts,
        port: link.port,
        fingerprint: link.fingerprint,
        token: link.token,
        clock: clock);
    final body = HubApi.ok(await api.call('GET', '/v1/inventory', query: period.toQuery()));
    return InventoryReport.fromJson(body);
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
      _api = HubApi(
          hosts: updated.hosts,
          port: updated.port,
          fingerprint: link.fingerprint,
          token: link.token,
          clock: clock);
      return true;
    } catch (_) {
      return false;
    } finally {
      s?.close();
    }
  }
}

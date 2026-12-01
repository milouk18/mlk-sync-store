import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../data/database.dart';
import '../domain/periods.dart';
import 'hub_identity.dart';
import 'protocol.dart';
import 'sync_store.dart';

class PairingCode {
  PairingCode(this.code, this.expiresAt);
  final String code;
  final DateTime expiresAt;
  int attempts = 0;

  bool get usable => attempts < maxPairingAttempts && DateTime.now().isBefore(expiresAt);
}

/// Runs on the shop computer: an HTTPS server on the shop's Wi-Fi network.
/// Only phones that paired with a valid code (and got a secret token) can
/// read or send the shop's data. Works without internet.
class SyncServer {
  SyncServer(this.db, {this.port, this.identity, this.discovery = true});

  final AppDatabase db;

  /// Fixed port (0 = any free one, for tests). Null: the saved port, else
  /// [defaultHubPort], else any free one.
  final int? port;
  HubIdentity? identity;
  final bool discovery;

  late final SyncStore store = SyncStore(db);
  HttpServer? _http;
  RawDatagramSocket? _udp;
  PairingCode? _code;
  StreamSubscription<Set<TableUpdate>>? _watch;

  /// Bumped on every write to what phones copy: the copy's revision, so a
  /// change made in the same second as the previous one is never missed.
  int _generation = 0;
  final String _boot = randomToken().substring(0, 8);

  /// Bumped when a phone pairs, is unlinked, or is seen: the screen listens.
  final changes = ValueNotifier<int>(0);

  /// Test only: after saving a phone's sales, cut the connection instead
  /// of answering (simulates a lost confirmation).
  @visibleForTesting
  int dropAcksAfterSave = 0;

  bool get running => _http != null;

  /// Why the server could not start (shown on the link screen).
  Object? startError;

  /// [start] without throwing: the error is kept in [startError].
  Future<void> startSafely() async {
    try {
      startError = null;
      await start();
    } catch (e) {
      startError = e;
    }
    changes.value++;
  }
  int get boundPort => _http!.port;
  String get fingerprint => identity!.fingerprint;

  Future<void> start() async {
    identity ??= await HubIdentity.loadOrCreate(db);
    await identity!.save(db);
    final ctx = SecurityContext(withTrustedRoots: false)
      ..useCertificateChainBytes(utf8.encode(identity!.certPem))
      ..usePrivateKeyBytes(utf8.encode(identity!.keyPem));
    final saved = int.tryParse(await db.readSetting('hub.port') ?? '');
    final wanted = port ?? saved ?? defaultHubPort;
    try {
      _http = await HttpServer.bindSecure(InternetAddress.anyIPv4, wanted, ctx);
    } on SocketException {
      if (port != null && port != 0) rethrow;
      _http = await HttpServer.bindSecure(InternetAddress.anyIPv4, 0, ctx);
    }
    if (port == null) await db.writeSetting('hub.port', '${_http!.port}');
    _watch ??= db
        .tableUpdates(TableUpdateQuery.onAllTables([
          db.products,
          db.productBarcodes,
          db.productPrices,
          db.suppliers,
          db.supplierPrices,
          db.customers,
          db.stockMovements,
        ]))
        .listen((_) => _generation++);
    _http!.listen((r) => unawaited(_handle(r)));
    if (discovery) unawaited(_startDiscovery());
  }

  Future<void> stop() async {
    await _watch?.cancel();
    _watch = null;
    _udp?.close();
    _udp = null;
    await _http?.close(force: true);
    _http = null;
  }

  // ------------------------------------------------------------- pairing

  /// The code to show now; a new one when the old one expired or was used.
  PairingCode currentCode() {
    final c = _code;
    if (c != null && c.usable) return c;
    return _code = PairingCode(randomPairingCode(), DateTime.now().add(pairingCodeLifetime));
  }

  void renewCode() => _code = null;

  Future<PairingInfo> pairingInfo({List<String>? hosts}) async => PairingInfo(
        hosts: hosts ?? await lanAddresses(),
        port: boundPort,
        code: currentCode().code,
        fingerprint: fingerprint,
        shopName: await db.readSetting('shop.name') ?? '',
      );

  Future<List<PairedDevice>> devices() => (db.select(db.pairedDevices)
        ..orderBy([(d) => OrderingTerm.desc(d.pairedAt)]))
      .get();

  /// A phone counts as connected when it talked to us in the last 30 s
  /// (phones check in every few seconds).
  static bool isOnline(PairedDevice d) =>
      d.lastSeenAt != null &&
      DateTime.now().difference(d.lastSeenAt!) < const Duration(seconds: 30);

  Future<void> unlink(String deviceId) async {
    await (db.delete(db.pairedDevices)..where((d) => d.id.equals(deviceId))).go();
    changes.value++;
  }

  // ---------------------------------------------------------------- http

  Future<void> _handle(HttpRequest req) async {
    try {
      final path = req.uri.path;
      if (req.method == 'GET' && path == '/v1/info') {
        return await _json(req, 200, {
          'app': 'mlk-sync-store',
          'protocol': syncProtocol,
          'hubId': identity!.hubId,
          'shopName': await db.readSetting('shop.name') ?? '',
        });
      }
      if (req.headers.value(protocolHeader) != '$syncProtocol') {
        return await _json(req, 426, {'error': 'protocol', 'protocol': syncProtocol});
      }
      if (req.method == 'POST' && path == '/v1/pair') return await _pair(req);

      final device = await _auth(req);
      if (device == null) return await _json(req, 401, {'error': 'unpaired'});

      if (req.method == 'GET' && path == '/v1/ping') {
        return await _json(req, 200, {'hubId': identity!.hubId, 'time': DateTime.now().toIso8601String()});
      }
      if (req.method == 'POST' && path == '/v1/sales') return await _sales(req, device);
      if (req.method == 'POST' && path == '/v1/ops') return await _ops(req, device);
      if (req.method == 'GET' && path == '/v1/stock-report') {
        final q = req.uri.queryParameters;
        final from = DateTime.tryParse(q['from'] ?? ''), to = DateTime.tryParse(q['to'] ?? '');
        if (from == null || to == null) return await _json(req, 400, {'error': 'bad_request'});
        return await _json(req, 200, {'rows': await store.stockReport(Period.days(from, to))});
      }
      if (req.method == 'GET' && path == '/v1/snapshot') {
        // Captured before reading: a write during the read bumps it again.
        final rev = '$_boot.$_generation|${await store.revision()}';
        if (req.uri.queryParameters['since'] == rev) {
          req.response.statusCode = 304;
          return await req.response.close();
        }
        final snap = await store.buildSnapshot();
        snap['rev'] = rev;
        return await _json(req, 200, snap);
      }
      return await _json(req, 404, {'error': 'not_found'});
    } catch (e, st) {
      debugPrint('sync server: $e\n$st');
      try {
        await _json(req, 500, {'error': 'server'});
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>> _body(HttpRequest req) async {
    final text = await utf8.decodeStream(req);
    return (jsonDecode(text) as Map).cast<String, dynamic>();
  }

  Future<void> _pair(HttpRequest req) async {
    final b = await _body(req);
    final code = '${b['code'] ?? ''}';
    final deviceId = '${b['deviceId'] ?? ''}';
    final name = '${b['deviceName'] ?? ''}'.trim();
    if (deviceId.isEmpty) return _json(req, 400, {'error': 'bad_request'});

    final c = _code;
    if (c == null || !DateTime.now().isBefore(c.expiresAt)) {
      return _json(req, 403, {'error': 'expired_code'});
    }
    if (c.attempts >= maxPairingAttempts) {
      return _json(req, 403, {'error': 'too_many_attempts'});
    }
    if (!safeEquals(code, c.code)) {
      c.attempts++;
      changes.value++;
      return _json(req, 403, {
        'error': c.attempts >= maxPairingAttempts ? 'too_many_attempts' : 'bad_code'
      });
    }
    _code = null; // single use
    final token = randomToken();
    await db.into(db.pairedDevices).insertOnConflictUpdate(PairedDevicesCompanion.insert(
          id: deviceId,
          name: name.isEmpty ? deviceId.substring(0, 6) : name,
          tokenHash: hashToken(token),
          pairedAt: Value(DateTime.now()),
          lastSeenAt: Value(DateTime.now()),
        ));
    changes.value++;
    return _json(req, 200, {
      'token': token,
      'hubId': identity!.hubId,
      'shopName': await db.readSetting('shop.name') ?? '',
    });
  }

  Future<PairedDevice?> _auth(HttpRequest req) async {
    final h = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
    if (!h.startsWith('Bearer ')) return null;
    final hash = hashToken(h.substring(7).trim());
    final d = await (db.select(db.pairedDevices)..where((d) => d.tokenHash.equals(hash)))
        .getSingleOrNull();
    if (d == null) return null;
    final now = DateTime.now();
    if (d.lastSeenAt == null || now.difference(d.lastSeenAt!) > const Duration(seconds: 3)) {
      await (db.update(db.pairedDevices)..where((x) => x.id.equals(d.id)))
          .write(PairedDevicesCompanion(lastSeenAt: Value(now)));
      changes.value++;
    }
    return d;
  }

  Future<void> _sales(HttpRequest req, PairedDevice device) async {
    final b = await _body(req);
    final results = <Map<String, dynamic>>[];
    for (final raw in (b['sales'] as List? ?? const [])) {
      final p = (raw as Map).cast<String, dynamic>();
      final id = '${(p['sale'] as Map?)?['id']}';
      try {
        results.add({'saleId': id, 'status': await store.applySale(p, device.id)});
      } on SyncRejected catch (e) {
        results.add({'saleId': id, 'status': 'rejected', 'error': e.code});
      }
    }
    if (dropAcksAfterSave > 0) {
      dropAcksAfterSave--;
      final s = await req.response.detachSocket(writeHeaders: false);
      s.destroy();
      return;
    }
    return _json(req, 200, {'results': results});
  }

  /// Phone changes, applied in the order sent; each answered separately.
  Future<void> _ops(HttpRequest req, PairedDevice device) async {
    final b = await _body(req);
    final results = <Map<String, dynamic>>[];
    for (final raw in (b['ops'] as List? ?? const [])) {
      results.add(await store.applyOp((raw as Map).cast<String, dynamic>(), device.id));
    }
    if (dropAcksAfterSave > 0) {
      dropAcksAfterSave--;
      final s = await req.response.detachSocket(writeHeaders: false);
      s.destroy();
      return;
    }
    return _json(req, 200, {'results': results});
  }

  Future<void> _json(HttpRequest req, int status, Object body) async {
    req.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    await req.response.close();
  }

  // ----------------------------------------------------------- discovery

  /// Answers phones looking for this computer after its address changed.
  Future<void> _startDiscovery() async {
    try {
      final udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, discoveryPort);
      _udp = udp;
      udp.listen((e) {
        if (e != RawSocketEvent.read) return;
        final d = udp.receive();
        if (d == null) return;
        final msg = utf8.decode(d.data, allowMalformed: true);
        if (msg == 'MLKSYNC?${identity!.hubId}' && _http != null) {
          udp.send(utf8.encode('MLKSYNC!${identity!.hubId}:${_http!.port}'), d.address, d.port);
        }
      });
    } catch (e) {
      debugPrint('discovery off: $e');
    }
  }
}

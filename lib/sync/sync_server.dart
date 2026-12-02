import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../data/database.dart';
import '../domain/period.dart';
import '../services/inventory_service.dart';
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

  /// Bumped when a phone pairs, is unlinked, or is seen: the screen listens.
  final changes = ValueNotifier<int>(0);

  /// Test only: after saving a phone's sales or changes, cut the
  /// connection instead of answering (simulates a lost confirmation).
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
    // Drafts whose phone was unlinked while the computer was off.
    await InventoryService(db).settleDrafts();
    _http!.listen((r) => unawaited(_handle(r)));
    if (discovery) unawaited(_startDiscovery());
  }

  Future<void> stop() async {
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
    // Count drafts no longer wait for this phone.
    await InventoryService(db).settleDrafts();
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
      final offset = await _clockOffset(req, device);
      if (req.method == 'POST' && path == '/v1/sales') return await _sales(req, device, offset);
      if (req.method == 'POST' && path == '/v1/ops') return await _ops(req, device, offset);
      if (req.method == 'POST' && path == '/v1/done') {
        final b = await _body(req);
        final ms = b['checkedAt'];
        if (ms is! int) return await _json(req, 400, {'error': 'bad_request'});
        final n = await store.phoneComplete(
            device.id, DateTime.fromMillisecondsSinceEpoch(ms), offset);
        if (n > 0) changes.value++;
        return await _json(req, 200, {'settled': n});
      }
      if (req.method == 'GET' && path == '/v1/inventory') {
        final period = Period.fromQuery(req.uri.queryParameters);
        if (period == null) return await _json(req, 400, {'error': 'bad_period'});
        return await _json(req, 200, (await InventoryService(db).report(period)).toJson());
      }
      if (req.method == 'GET' && path == '/v1/snapshot') {
        final rev = await store.revision();
        if (req.uri.queryParameters['since'] == rev) {
          req.response.statusCode = 304;
          return await req.response.close();
        }
        return await _json(req, 200, await store.buildSnapshot());
      }
      return await _json(req, 404, {'error': 'not_found'});
    } on _TooLarge {
      try {
        await _json(req, 413, {'error': 'too_large'});
      } catch (_) {}
    } on FormatException {
      try {
        await _json(req, 400, {'error': 'bad_request'});
      } catch (_) {}
    } catch (e, st) {
      debugPrint('sync server: $e\n$st');
      try {
        await _json(req, 500, {'error': 'server'});
      } catch (_) {}
    }
  }

  /// Largest request body a paired phone may send (a batch of sales or
  /// changes is far smaller); pairing requests are tiny and come from
  /// devices not yet trusted, so they get much less.
  static const maxBodyBytes = 16 * 1024 * 1024;
  static const maxPairBodyBytes = 4 * 1024;

  Future<Map<String, dynamic>> _body(HttpRequest req, {int maxBytes = maxBodyBytes}) async {
    if (req.contentLength > maxBytes) throw const _TooLarge();
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in req) {
      bytes.add(chunk);
      // Stop reading at once: a device on the shop's Wi-Fi must not be able
      // to fill the computer's memory with an endless request.
      if (bytes.length > maxBytes) throw const _TooLarge();
    }
    final json = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (json is! Map) throw const FormatException('not a JSON object');
    return json.cast<String, dynamic>();
  }

  Future<void> _pair(HttpRequest req) async {
    final b = await _body(req, maxBytes: maxPairBodyBytes);
    final code = '${b['code'] ?? ''}';
    final deviceId = '${b['deviceId'] ?? ''}';
    final name = '${b['deviceName'] ?? ''}'.trim();
    if (deviceId.isEmpty || deviceId.length > 64) {
      return _json(req, 400, {'error': 'bad_request'});
    }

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
          name: name.isEmpty
              ? deviceId.substring(0, deviceId.length < 6 ? deviceId.length : 6)
              : (name.length > 60 ? name.substring(0, 60) : name),
          tokenHash: hashToken(token),
          pairedAt: Value(DateTime.now()),
          lastSeenAt: Value(DateTime.now()),
        ));
    changes.value++;
    return _json(req, 200, {
      'token': token,
      // Each phone its own block of internal barcodes (the computer is 000).
      'barcodeBlock': await _barcodeBlockFor(deviceId),
      'hubId': identity!.hubId,
      'shopName': await db.readSetting('shop.name') ?? '',
    });
  }

  /// The block of internal barcodes of a phone: the same one if it pairs
  /// again, a new one (001, 002, …) for a new phone.
  Future<int> _barcodeBlockFor(String deviceId) async {
    final key = 'barcode.block.$deviceId';
    final known = int.tryParse(await db.readSetting(key) ?? '');
    if (known != null) return known;
    var next = int.tryParse(await db.readSetting('barcode.nextBlock') ?? '') ?? 1;
    if (next < 1) next = 1;
    if (next > 999) next = 999;
    await db.writeSetting('barcode.nextBlock', '${next + 1}');
    await db.writeSetting(key, '$next');
    return next;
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

  /// Computer clock − phone clock for this request, kept for the phone.
  /// A jump larger than the clock margin means the phone's clock was
  /// changed: the old offset is kept until the phone sent everything.
  Future<Duration> _clockOffset(HttpRequest req, PairedDevice device) async {
    final ms = int.tryParse(req.headers.value(clockHeader) ?? '');
    if (ms == null) return Duration(milliseconds: device.clockOffsetMs ?? 0);
    final offset = DateTime.now().millisecondsSinceEpoch - ms;
    final old = device.clockOffsetMs;
    if (old == null || (old - offset).abs() > 1000) {
      final marginMs = 1000 *
          (int.tryParse(await db.readSetting(CountSettings.marginKey) ?? '') ??
              CountSettings.marginDefault);
      final jumped = old != null && (old - offset).abs() > marginMs;
      await (db.update(db.pairedDevices)..where((d) => d.id.equals(device.id))).write(
          PairedDevicesCompanion(
              clockOffsetMs: Value(offset),
              clockPrevOffsetMs: jumped && device.clockPrevOffsetMs == null
                  ? Value(old)
                  : const Value.absent()));
    }
    return Duration(milliseconds: offset);
  }

  Future<void> _sales(HttpRequest req, PairedDevice device, Duration offset) async {
    final b = await _body(req);
    final results = <Map<String, dynamic>>[];
    for (final raw in (b['sales'] as List? ?? const [])) {
      final p = (raw as Map).cast<String, dynamic>();
      final id = '${(p['sale'] as Map?)?['id']}';
      try {
        results.add({
          'saleId': id,
          'status': await store.applySale(p, device.id, clockOffset: offset)
        });
      } on SyncRejected catch (e) {
        results.add({'saleId': id, 'status': 'rejected', 'error': e.code});
      }
    }
    if (await _dropAck(req)) return;
    return _json(req, 200, {'results': results});
  }

  /// Product and stock changes made on a phone (add, edit, archive, in/out,
  /// physical count), each saved once.
  Future<void> _ops(HttpRequest req, PairedDevice device, Duration offset) async {
    final b = await _body(req);
    final results = <Map<String, dynamic>>[];
    for (final raw in (b['ops'] as List? ?? const [])) {
      final op = (raw as Map).cast<String, dynamic>();
      final id = '${op['id']}';
      try {
        results.add({'id': id, 'status': await store.applyOp(op, device.id, clockOffset: offset)});
      } on SyncRejected catch (e) {
        results.add({'id': id, 'status': 'rejected', 'error': e.code});
      }
    }
    if (results.any((r) => r['status'] == 'saved')) changes.value++;
    if (await _dropAck(req)) return;
    return _json(req, 200, {'results': results});
  }

  Future<bool> _dropAck(HttpRequest req) async {
    if (dropAcksAfterSave <= 0) return false;
    dropAcksAfterSave--;
    final s = await req.response.detachSocket(writeHeaders: false);
    s.destroy();
    return true;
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

/// A request body larger than allowed (answered 413).
class _TooLarge implements Exception {
  const _TooLarge();
}

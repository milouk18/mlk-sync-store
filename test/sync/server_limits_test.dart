// The shop computer's server is reachable by any device on the shop's
// Wi-Fi: requests that are too large or malformed are refused without
// filling its memory or stopping it.
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/sync/hub_identity.dart';
import 'package:mlk_sync_store/sync/protocol.dart';
import 'package:mlk_sync_store/sync/sync_server.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;
  late SyncServer hub;
  late HttpClient http;

  setUpAll(() async {
    db = AppDatabase(NativeDatabase.memory());
    hub = SyncServer(db, port: 0, identity: await HubIdentity.create(), discovery: false);
    await hub.start();
    http = HttpClient()..badCertificateCallback = (_, __, ___) => true;
  });

  tearDownAll(() async {
    http.close(force: true);
    await hub.stop();
    await db.close();
  });

  Future<(int, Map<String, dynamic>?)> post(String path, List<int> body,
      {bool chunked = false}) async {
    final req = await http.postUrl(Uri.parse('https://127.0.0.1:${hub.boundPort}$path'));
    req.headers.set(protocolHeader, '$syncProtocol');
    req.headers.contentType = ContentType.json;
    if (chunked) {
      req.headers.chunkedTransferEncoding = true;
    } else {
      req.contentLength = body.length;
    }
    try {
      req.add(body);
      final res = await req.close();
      final text = await utf8.decodeStream(res);
      return (res.statusCode, text.isEmpty ? null : (jsonDecode(text) as Map).cast<String, dynamic>());
    } on SocketException {
      return (-1, null); // the server may cut the connection: also a refusal
    } on HttpException {
      return (-1, null);
    }
  }

  Future<int> ping() async {
    final req = await http.getUrl(Uri.parse('https://127.0.0.1:${hub.boundPort}/v1/info'));
    final res = await req.close();
    await res.drain<void>();
    return res.statusCode;
  }

  test('a huge pairing request is refused and the server keeps working', () async {
    final big = utf8.encode('{"code":"${'1' * (SyncServer.maxPairBodyBytes * 4)}"}');
    final (status, body) = await post('/v1/pair', big);
    expect(status == 413 || status == -1, isTrue, reason: '$status $body');
    final (chunkedStatus, _) = await post('/v1/pair', big, chunked: true);
    expect(chunkedStatus == 413 || chunkedStatus == -1, isTrue);
    expect(await ping(), 200);
  });

  test('a malformed pairing request gets «bad request», not a crash', () async {
    var (status, body) = await post('/v1/pair', utf8.encode('not json'));
    expect(status, 400);
    expect(body?['error'], 'bad_request');
    (status, body) = await post('/v1/pair', utf8.encode('[1, 2]'));
    expect(status, 400);
    expect(await ping(), 200);
  });

  test('a short device id with a good code pairs (no crash on its name)', () async {
    final code = hub.currentCode().code;
    final (status, body) =
        await post('/v1/pair', utf8.encode(jsonEncode({'code': code, 'deviceId': 'ab'})));
    expect(status, 200, reason: '$body');
    expect((await hub.devices()).single.name, 'ab');
  });
}

// Updating with existing data: a computer and a linked phone whose data was
// made by an OLDER release's own code (tool/make_old_data.sh, run by CI),
// with one invoice already sent and one still waiting on the phone.
//
// Database upgrade + link between versions only: installing the update over
// the app on a real Samsung / Dell is not covered here.
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/l10n/sync_strings.dart';
import 'package:mlk_sync_store/services/cash_service.dart';
import 'package:mlk_sync_store/services/inventory_service.dart';
import 'package:mlk_sync_store/sync/hub_identity.dart';
import 'package:mlk_sync_store/sync/protocol.dart';
import 'package:mlk_sync_store/sync/sync_client.dart';
import 'package:mlk_sync_store/sync/sync_server.dart';
import 'package:mlk_sync_store/sync/sync_store.dart';
import 'package:sqlite3/sqlite3.dart' as raw;

import 'lan_cable.dart';

void report(String name, Map<String, Object?> r) =>
    // ignore: avoid_print
    print('RESULT $name: ${r.entries.map((e) => '${e.key}=${e.value}').join(' ')}');

/// Reads the not-yet-updated file without touching it.
List<Map<String, Object?>> peek(File f, String sql) {
  final db = raw.sqlite3.open(f.path, mode: raw.OpenMode.readOnly);
  try {
    return [for (final r in db.select(sql)) {for (final k in r.keys) k: r[k]}];
  } finally {
    db.dispose();
  }
}

/// The older computer app as a phone sees it: same certificate, answers
/// «protocol» to any other version (what every release does).
Future<HttpServer> oldComputer(File hubFile, int protocol) async {
  String setting(String k) =>
      peek(hubFile, "SELECT value FROM settings WHERE key = '$k'").single['value']! as String;
  final id = HubIdentity(
      hubId: setting('hub.id'), certPem: setting('hub.cert'), keyPem: setting('hub.key'));
  final ctx = SecurityContext(withTrustedRoots: false)
    ..useCertificateChainBytes(utf8.encode(id.certPem))
    ..usePrivateKeyBytes(utf8.encode(id.keyPem));
  final server = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, ctx);
  server.listen((req) async {
    final res = req.response..headers.contentType = ContentType.json;
    if (req.uri.path == '/v1/info') {
      res.write(jsonEncode({'app': 'mlk-sync-store', 'protocol': protocol, 'hubId': id.hubId}));
    } else if (req.headers.value(protocolHeader) != '$protocol') {
      res
        ..statusCode = 426
        ..write(jsonEncode({'error': 'protocol', 'protocol': protocol}));
    } else {
      res
        ..statusCode = 500
        ..write('{}');
    }
    await res.close();
  });
  return server;
}

/// The older phone app talking to the updated computer (its first request).
Future<({int status, Object? protocol})> oldPhonePing(int port, int protocol, String token) async {
  final c = HttpClient(context: SecurityContext(withTrustedRoots: false))
    ..badCertificateCallback = (_, __, ___) => true;
  try {
    final req = await c.getUrl(Uri.parse('https://127.0.0.1:$port/v1/ping'));
    req.headers
      ..set(protocolHeader, '$protocol')
      ..set(HttpHeaders.authorizationHeader, 'Bearer $token');
    final res = await req.close();
    final body = jsonDecode(await utf8.decodeStream(res)) as Map;
    return (status: res.statusCode, protocol: body['protocol']);
  } finally {
    c.close(force: true);
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final root = Directory('build/old_data');
  final sets = root.existsSync()
      ? (root.listSync().whereType<Directory>().toList()..sort((a, b) => a.path.compareTo(b.path)))
      : <Directory>[];
  if (sets.isEmpty) {
    test('upgrade from older releases', () {},
        skip: 'no data made by older releases here (CI makes it: tool/make_old_data.sh)');
    return;
  }

  for (final set in sets) {
    final meta = jsonDecode(File('${set.path}/meta.json').readAsStringSync()) as Map;
    final oldProtocol = meta['protocol'] as int;
    final name = '${(meta['commit'] as String).substring(0, 7)} '
        '(protocol $oldProtocol, database v${meta['schema']})';
    final compatible = oldProtocol == syncProtocol;

    for (final computerFirst in [true, false]) {
      final order = computerFirst ? 'computer updated first' : 'phone updated first';
      test('$name → now, $order: waiting invoice arrives once, data and link kept', () async {
        final dir = await Directory.systemTemp.createTemp('mlk_upgrade');
        final hubFile = File('${dir.path}/computer.sqlite');
        final phoneFile = File('${dir.path}/phone.sqlite');
        File('${set.path}/computer.sqlite').copySync(hubFile.path);
        File('${set.path}/phone.sqlite').copySync(phoneFile.path);
        final savedPort = meta['hubPort'] as int;
        final waitingSale = meta['waitingSale'] as String;
        final sentSale = meta['sentSale'] as String;
        final oil = meta['oil'] as String;
        final token = peek(phoneFile, "SELECT value FROM settings WHERE key = 'link.token'")
            .single['value']! as String;
        final phoneId = peek(phoneFile, "SELECT value FROM settings WHERE key = 'device_id'")
            .single['value']! as String;
        final r = <String, Object?>{'compatible': compatible};

        // The phone keeps calling the computer at the address it saved.
        final cable = LanCable(0)..port = savedPort;

        AppDatabase? hubDb;
        SyncServer? hub;
        Future<void> updateComputer() async {
          hubDb = AppDatabase(NativeDatabase(hubFile));
          hub = SyncServer(hubDb!, port: 0, discovery: false); // its own certificate
          await hub!.start();
          cable.targetPort = hub!.boundPort;
        }

        AppDatabase? phoneDb;
        SyncClient? client;
        Future<void> updatePhone() async {
          phoneDb = AppDatabase(NativeDatabase(phoneFile));
          client = SyncClient(phoneDb!, useDiscovery: false, deviceName: 'Samsung M36');
          await client!.refresh();
        }

        if (computerFirst) {
          await updateComputer();
          await cable.plug();
          // Old phone, new computer.
          final ping = await oldPhonePing(savedPort, oldProtocol, token);
          r['oldPhone→newComputer'] = '${ping.status}';
          if (compatible) {
            expect(ping.status, 200, reason: 'same protocol: the old phone is served');
          } else {
            expect(ping.status, 426, reason: 'refused as another version');
            expect(ping.protocol, syncProtocol, reason: 'tells which version it speaks');
          }
          // The old phone keeps its invoice (nothing confirmed it).
          expect(peek(phoneFile, "SELECT state FROM sync_outbox WHERE sale_id = '$waitingSale'")
              .single['state'], 'pending');
          await updatePhone();
        } else {
          await updatePhone();
          if (!compatible) {
            // New phone, old computer (still running the older release).
            final old = await oldComputer(hubFile, oldProtocol);
            cable.targetPort = old.port;
            await cable.plug();
            var s = await client!.syncNow();
            r['newPhone→oldComputer'] = s.problem?.name;
            expect(s.problem, SyncProblem.protocolMismatch);
            expect(s.pending, 1, reason: 'the invoice stays on the phone');
            r['message'] = syncStrings['ar']!['p_${s.problem!.name}'];
            expect(r['message'], contains('حدّث'));
            // Phone restarted: still waiting.
            client!.dispose();
            await phoneDb!.close();
            await updatePhone();
            expect(client!.status.value.pending, 1);
            await cable.unplug();
            await old.close(force: true);
          }
          await updateComputer();
          await cable.plug();
        }

        // Both updated.
        for (var i = 0; i < 2; i++) {
          final s = await client!.syncNow();
          expect(s.state, LinkState.connected, reason: 'linked without pairing again');
          expect(s.pending, 0);
        }
        Future<void> check(String when) async {
          final h = hubDb!, p = phoneDb!;
          Future<int> n(AppDatabase db, String sql) async =>
              (await db.customSelect(sql).getSingle()).read<int>('n');
          expect(await n(h, "SELECT count(*) AS n FROM sales WHERE id = '$waitingSale'"), 1, reason: when);
          expect(await n(h, "SELECT total_centimes AS n FROM sales WHERE id = '$waitingSale'"), 36000,
              reason: '$when: the waiting 360 DA invoice, unchanged');
          expect(await n(h, "SELECT count(*) AS n FROM stock_movements WHERE ref_id = '$waitingSale'"),
              greaterThanOrEqualTo(1));
          expect(await n(h, "SELECT coalesce(sum(qty), 0) AS n FROM stock_movements WHERE ref_id = '$waitingSale'"), -2,
              reason: '$when: deducted once');
          expect(await n(h, "SELECT count(*) AS n FROM sales WHERE id = '$sentSale'"), 1, reason: when);
          expect(await n(h, 'SELECT count(*) AS n FROM sales'), 2, reason: when);
          expect(await n(p, 'SELECT count(*) AS n FROM sales'), 2, reason: '$when: phone history kept');
          expect(await InventoryService(h).stockOf(oil), 7, reason: '$when: 10 − 1 − 2 once');
          expect(await InventoryService(p).stockOf(oil), 7, reason: when);
          expect((await (h.select(h.products)..where((x) => x.id.equals(oil))).getSingle()).nameAr, 'زيت');
          expect((await (p.select(p.products)..where((x) => x.id.equals(oil))).getSingle()).nameAr, 'زيت');
          expect((await h.select(h.pairedDevices).get()).map((d) => d.id), [phoneId], reason: when);
          expect((await LinkSettings.load(p))!.token, token, reason: '$when: same link');
          // v7 tables are there on both and the shop report reads old data.
          for (final db in [h, p]) {
            expect(await n(db, 'SELECT count(*) AS n FROM customer_payments'), 0, reason: when);
            expect(await n(db, 'SELECT count(*) AS n FROM cash_entries'), 0, reason: when);
            expect(await CashService(db).status(), isNull, reason: when);
          }
          final rep = await CashService(h).report(DateTime(2000), DateTime(2100));
          expect(rep.salesCount, 2, reason: when);
          r['hub'] = await InventoryService(h).stockOf(oil);
          r['phone'] = await InventoryService(p).stockOf(oil);
          r['invoicesHub'] = await n(h, 'SELECT count(*) AS n FROM sales');
          r['invoicesPhone'] = await n(p, 'SELECT count(*) AS n FROM sales');
        }

        await check('after the update');
        // Restart both and sync again: nothing moves.
        await hub!.stop();
        await hubDb!.close();
        client!.dispose();
        await phoneDb!.close();
        await updateComputer();
        await updatePhone();
        for (var i = 0; i < 2; i++) {
          await client!.syncNow();
        }
        await check('after restart and resync');
        report('upgrade ${(meta['commit'] as String).substring(0, 7)} $order', r);

        client!.dispose();
        await cable.unplug();
        await hub!.stop();
        await hubDb!.close();
        await phoneDb!.close();
        await dir.delete(recursive: true);
      }, timeout: const Timeout(Duration(minutes: 2)));
    }
  }
}

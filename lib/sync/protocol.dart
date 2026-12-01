import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Version of the phone ⇄ computer protocol. Both sides must match.
/// 2: phone changes (products, stock, counts), archived products.
const syncProtocol = 2;
const protocolHeader = 'x-mlk-protocol';

/// TCP port the shop computer listens on (another one is picked if busy).
/// This test line («MLK الجرد») uses its own ports, so it can run next to
/// the other MLK Sync Store build on the same computer and network.
const defaultHubPort = 47331;

/// UDP port used to find the computer again when its address changed.
const discoveryPort = 47332;

/// How long a pairing code shown on the computer stays valid.
const pairingCodeLifetime = Duration(minutes: 5);

/// Wrong codes allowed before the code is replaced by a new one.
const maxPairingAttempts = 5;

/// Why a link or sync step failed — each one has its own message telling
/// the shop owner what to do next.
enum SyncProblem {
  /// The phone itself is not on any Wi-Fi network.
  noNetwork,

  /// Nobody answers at the computer's address (app closed, other network,
  /// Windows firewall).
  hubUnreachable,

  /// Something answered, but it is not the paired shop computer.
  wrongHub,

  /// The computer no longer knows this phone (unlinked by the owner).
  unpaired,

  /// Pairing code typed or scanned is wrong.
  badCode,

  /// Pairing code is too old.
  codeExpired,

  /// Too many wrong codes: a new code is shown on the computer.
  tooManyAttempts,

  /// Phone and computer run different versions of the app.
  protocolMismatch,

  /// The scanned QR is not an MLK Sync Store code / address typed is invalid.
  invalidQr,

  /// The computer refused a sale (for example an unknown product).
  saleRejected,

  /// Unexpected error on the computer.
  serverError,
}

class SyncFailure implements Exception {
  SyncFailure(this.problem, [this.detail]);
  final SyncProblem problem;
  final String? detail;
  @override
  String toString() => 'SyncFailure(${problem.name}${detail == null ? '' : ': $detail'})';
}

/// SHA-256 of a certificate (DER bytes), lower-case hex.
String fingerprintOfDer(List<int> der) => sha256.convert(der).toString();

/// SHA-256 of the first certificate in a PEM text.
String fingerprintOfPem(String pem) {
  final body = pem
      .split('\n')
      .map((l) => l.trim())
      .skipWhile((l) => !l.startsWith('-----BEGIN CERTIFICATE'))
      .skip(1)
      .takeWhile((l) => !l.startsWith('-----END'))
      .join();
  return fingerprintOfDer(base64.decode(body));
}

/// Short form the owner can compare by eye: `3FA2-91C0-77BE-0D14`.
String shortFingerprint(String fp) {
  final s = fp.toUpperCase().substring(0, 16);
  return [for (var i = 0; i < 16; i += 4) s.substring(i, i + 4)].join('-');
}

String hashToken(String token) => sha256.convert(utf8.encode(token)).toString();

final _rnd = Random.secure();

String randomToken() =>
    base64Url.encode(List<int>.generate(32, (_) => _rnd.nextInt(256))).replaceAll('=', '');

String randomPairingCode() =>
    List<String>.generate(6, (_) => '${_rnd.nextInt(10)}').join();

/// Constant-time comparison (pairing codes, tokens).
bool safeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var r = 0;
  for (var i = 0; i < a.length; i++) {
    r |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return r == 0;
}

/// What the QR on the computer contains:
/// `mlksync://pair?h=192.168.1.5,10.0.0.4&p=47331&c=123456&f=<sha256>&n=<shop>`
class PairingInfo {
  const PairingInfo({
    required this.hosts,
    required this.port,
    required this.code,
    required this.fingerprint,
    this.shopName = '',
  });

  final List<String> hosts;
  final int port;
  final String code;

  /// Full SHA-256 of the computer's certificate: the phone only talks to
  /// the computer whose certificate matches.
  final String fingerprint;
  final String shopName;

  String toUri() => Uri(scheme: 'mlksync', host: 'pair', queryParameters: {
        'h': hosts.join(','),
        'p': '$port',
        'c': code,
        'f': fingerprint,
        if (shopName.isNotEmpty) 'n': shopName,
      }).toString();

  /// Null when [raw] is not a valid MLK Sync Store pairing code.
  static PairingInfo? parse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'mlksync' || uri.host != 'pair') return null;
    final q = uri.queryParameters;
    final hosts = (q['h'] ?? '')
        .split(',')
        .map((h) => h.trim())
        .where((h) => InternetAddress.tryParse(h) != null)
        .toList();
    final port = int.tryParse(q['p'] ?? '');
    final code = q['c'] ?? '';
    final fp = (q['f'] ?? '').toLowerCase();
    if (hosts.isEmpty ||
        port == null ||
        port <= 0 ||
        port > 65535 ||
        !RegExp(r'^\d{6}$').hasMatch(code) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(fp)) {
      return null;
    }
    return PairingInfo(
        hosts: hosts, port: port, code: code, fingerprint: fp, shopName: q['n'] ?? '');
  }
}

/// Parses an address typed by hand: `192.168.1.5` or `192.168.1.5:47331`.
/// Null when it is not an IPv4/IPv6 address.
({String host, int port})? parseManualAddress(String raw) {
  var s = raw.trim();
  var port = defaultHubPort;
  final m = RegExp(r'^(.+):(\d{1,5})$').firstMatch(s);
  if (m != null && !s.contains('::')) {
    s = m.group(1)!;
    port = int.parse(m.group(2)!);
  }
  if (InternetAddress.tryParse(s) == null || port <= 0 || port > 65535) return null;
  return (host: s, port: port);
}

/// Private IPv4 addresses of this machine on the shop network, best first.
Future<List<String>> lanAddresses() async {
  final List<NetworkInterface> list;
  try {
    list = await NetworkInterface.list(type: InternetAddressType.IPv4);
  } catch (_) {
    return const [];
  }
  bool isPrivate(String a) {
    if (a.startsWith('192.168.') || a.startsWith('10.')) return true;
    final m = RegExp(r'^172\.(\d+)\.').firstMatch(a);
    return m != null && int.parse(m.group(1)!) >= 16 && int.parse(m.group(1)!) <= 31;
  }

  int score(NetworkInterface i, String a) {
    final n = i.name.toLowerCase();
    var s = 0;
    if (RegExp('vethernet|virtual|vmware|hyper-v|vbox|docker|wsl').hasMatch(n)) s += 10;
    if (a.startsWith('192.168.56.')) s += 10; // VirtualBox host-only
    if (RegExp('wi-?fi|wlan|wireless').hasMatch(n)) s -= 2;
    if (!a.startsWith('192.168.')) s += 1;
    return s;
  }

  final found = <(int, String)>[];
  for (final i in list) {
    for (final a in i.addresses) {
      if (!a.isLoopback && !a.isLinkLocal && isPrivate(a.address)) {
        found.add((score(i, a.address), a.address));
      }
    }
  }
  found.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final f in found) f.$2];
}

/// True when this device has at least one network address other than
/// loopback (i.e. it is on some network).
Future<bool> hasLocalNetwork() async {
  try {
    final list = await NetworkInterface.list(type: InternetAddressType.any);
    return list.any((i) => i.addresses.any((a) => !a.isLoopback));
  } catch (_) {
    return true; // unknown: don't blame the phone's Wi-Fi
  }
}

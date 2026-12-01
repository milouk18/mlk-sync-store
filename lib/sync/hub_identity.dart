import 'dart:isolate';

import 'package:basic_utils/basic_utils.dart' as bu;
import 'package:pointycastle/export.dart' as pc;

import '../data/database.dart';
import 'protocol.dart';

/// The shop computer's identity: a self-signed TLS certificate (created once,
/// kept in the local database) and an id. Phones remember the certificate's
/// fingerprint when they pair, and refuse any other computer afterwards.
class HubIdentity {
  const HubIdentity({required this.hubId, required this.certPem, required this.keyPem});

  final String hubId;
  final String certPem;
  final String keyPem;

  String get fingerprint => fingerprintOfPem(certPem);

  static const _id = 'hub.id', _cert = 'hub.cert', _key = 'hub.key';

  /// Loads the saved identity, or creates one (a few seconds, off the UI
  /// thread) the first time.
  static Future<HubIdentity> loadOrCreate(AppDatabase db) async {
    final id = await db.readSetting(_id);
    final cert = await db.readSetting(_cert);
    final key = await db.readSetting(_key);
    if (id != null && cert != null && key != null) {
      return HubIdentity(hubId: id, certPem: cert, keyPem: key);
    }
    final created = await create();
    await created.save(db);
    return created;
  }

  Future<void> save(AppDatabase db) async {
    await db.writeSetting(_id, hubId);
    await db.writeSetting(_cert, certPem);
    await db.writeSetting(_key, keyPem);
  }

  static Future<HubIdentity> create() async {
    final (cert, key) = await Isolate.run(_generate);
    return HubIdentity(hubId: newId(), certPem: cert, keyPem: key);
  }
}

(String, String) _generate() {
  final pair = bu.CryptoUtils.generateRSAKeyPair(keySize: 2048);
  final priv = pair.privateKey as pc.RSAPrivateKey;
  final pub = pair.publicKey as pc.RSAPublicKey;
  final csr = bu.X509Utils.generateRsaCsrPem(
      {'CN': 'MLK Sync Store', 'O': 'MLK'}, priv, pub);
  final cert = bu.X509Utils.generateSelfSignedCertificate(priv, csr, 3650);
  return (cert, bu.CryptoUtils.encodeRSAPrivateKeyToPem(priv));
}

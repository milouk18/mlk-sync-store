import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:drift/drift.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pointycastle/export.dart' as pc;

import '../data/database.dart';
import '../domain/permissions.dart';
import 'auth_service.dart';

/// Why a backup file could not be restored.
enum BackupError {
  /// Not a backup made by this program.
  notABackup,

  /// The password is wrong (or the file was changed / damaged).
  wrongPassword,

  /// Made by a newer release: update the program first.
  tooNew,

  /// On a phone linked to the shop computer: the computer holds the data.
  linkedPhone,
}

class BackupException implements Exception {
  const BackupException(this.error);
  final BackupError error;

  @override
  String toString() => 'BackupException(${error.name})';
}

/// What a backup file says about itself (readable without the password).
class BackupInfo {
  const BackupInfo({
    required this.createdAt,
    required this.schema,
    required this.protected,
    required this.device,
  });

  final DateTime createdAt;
  final int schema;

  /// True when a password is needed to open it.
  final bool protected;
  final String device;
}

/// A backup file kept on this device.
class StoredBackup {
  const StoredBackup(this.file, this.at, this.size, {required this.automatic});
  final File file;
  final DateTime at;
  final int size;
  final bool automatic;

  String get name => file.uri.pathSegments.last;
}

/// Backups of the whole shop (every table), encrypted with AES-256-GCM.
///
/// * With a password: only someone who knows it can open the file. A lost
///   password cannot be recovered.
/// * Without a password: the file is still encrypted and checked against
///   damage, but any copy of MLK Sync Store can open it.
///
/// One automatic backup a day is kept on the device (the last
/// [keepAutomatic]); a copy of the database file is also made before each
/// upgrade of its layout.
class BackupService {
  BackupService(this.db, {Future<Directory> Function()? folder})
      : _folder = folder ?? _defaultFolder;

  final AppDatabase db;
  final Future<Directory> Function() _folder;

  static const extension = 'mlkbak';
  static const keepAutomatic = 10;
  static const _magic = 'MLKBK1\n';
  static const _iterations = 100000;

  /// Key material of backups made without a password.
  static const _builtIn = 'MLK Sync Store · built-in backup key · 2026';

  static Future<Directory> _defaultFolder() async {
    final base = Platform.isWindows
        ? await getApplicationDocumentsDirectory()
        : await getApplicationSupportDirectory();
    return Directory(Platform.isWindows
        ? '${base.path}${Platform.pathSeparator}MLK Sync Store${Platform.pathSeparator}Backups'
        : '${base.path}${Platform.pathSeparator}backups');
  }

  /// Folder where backups are kept on this device.
  Future<Directory> folder() async => (await _folder()).create(recursive: true);

  // ── making a backup ────────────────────────────────────────────────

  /// The whole shop as an encrypted backup file's bytes.
  Future<Uint8List> createBytes({String? password}) async {
    final work = await Directory.systemTemp.createTemp('mlkbak');
    try {
      final path = '${work.path}${Platform.pathSeparator}copy.sqlite';
      // A clean, consistent copy of the open database.
      await db.customStatement('VACUUM INTO ?', [path]);
      final raw = await File(path).readAsBytes();
      final header = <String, Object?>{
        'format': 1,
        'app': 'MLK Sync Store',
        'schema': db.schemaVersion,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'device': Platform.operatingSystem,
        'protected': password != null && password.isNotEmpty,
      };
      return await _sealInBackground(raw, header, password);
    } finally {
      await work.delete(recursive: true);
    }
  }

  /// Saves a backup in this device's backup folder and returns it.
  Future<StoredBackup> saveToFolder({String? password, bool automatic = false}) async {
    if (!automatic) db.access.require(Perm.backupRestore);
    final bytes = await createBytes(password: password);
    final now = DateTime.now();
    final dir = await folder();
    final kind = automatic ? 'auto' : 'backup';
    final file = File('${dir.path}${Platform.pathSeparator}$kind-${_stamp(now)}.$extension');
    await file.writeAsBytes(bytes, flush: true);
    if (automatic) await _prune(dir);
    return StoredBackup(file, now, bytes.length, automatic: automatic);
  }

  /// One automatic backup a day: does nothing when the last one is recent.
  Future<StoredBackup?> autoBackupIfDue({DateTime? now}) async {
    try {
      final at = now ?? DateTime.now();
      final last = (await list()).where((b) => b.automatic).firstOrNull;
      if (last != null && at.difference(last.at) < const Duration(hours: 20)) return null;
      return await saveToFolder(automatic: true);
    } catch (_) {
      return null; // never stops the shop's work
    }
  }

  /// Backups kept on this device, newest first.
  Future<List<StoredBackup>> list() async {
    final dir = await folder();
    final out = <StoredBackup>[];
    await for (final e in dir.list()) {
      if (e is! File || !e.path.endsWith('.$extension')) continue;
      final stat = await e.stat();
      out.add(StoredBackup(e, stat.modified, stat.size,
          automatic: e.uri.pathSegments.last.startsWith('auto-')));
    }
    out.sort((a, b) => b.at.compareTo(a.at));
    return out;
  }

  Future<void> _prune(Directory dir) async {
    final autos = (await list()).where((b) => b.automatic).toList();
    for (final old in autos.skip(keepAutomatic)) {
      await old.file.delete();
    }
  }

  // ── reading and restoring ──────────────────────────────────────────

  /// Reads the file's description; throws [BackupException] when it is not
  /// a backup of this program.
  static BackupInfo inspect(Uint8List bytes) {
    final (header, _) = _split(bytes);
    return BackupInfo(
      createdAt: DateTime.tryParse('${header['createdAt']}')?.toLocal() ?? DateTime(2000),
      schema: (header['schema'] as num?)?.toInt() ?? 0,
      protected: header['protected'] == true,
      device: '${header['device'] ?? ''}',
    );
  }

  /// Replaces every table of the shop by the backup's content. A safety
  /// backup of the current data is saved first (in the backup folder).
  ///
  /// A backup made by an older release is accepted: what it does not have
  /// yet (new tables, new columns) starts empty or with its default value.
  Future<void> restore(Uint8List bytes, {String? password, bool saveCurrentFirst = true}) async {
    db.access.require(Perm.backupRestore);
    final info = inspect(bytes);
    if (info.schema > db.schemaVersion) throw const BackupException(BackupError.tooNew);
    final raw = await _openInBackground(bytes, password);
    if (saveCurrentFirst) await saveToFolder(automatic: true);

    final work = await Directory.systemTemp.createTemp('mlkrestore');
    final path = '${work.path}${Platform.pathSeparator}restore.sqlite';
    await File(path).writeAsBytes(raw, flush: true);
    await db.customStatement('PRAGMA foreign_keys = OFF');
    await db.customStatement('ATTACH DATABASE ? AS bk', [path]);
    try {
      await db.transaction(() async {
        for (final table in db.allTables) {
          final name = table.actualTableName;
          final ours = table.$columns.map((c) => c.name).toSet();
          final theirs = (await db.customSelect('PRAGMA bk.table_info("$name")').get())
              .map((r) => r.read<String>('name'))
              .toSet();
          await db.customStatement('DELETE FROM main."$name"');
          final common = ours.intersection(theirs).map((c) => '"$c"').join(', ');
          if (common.isEmpty) continue;
          await db.customStatement(
              'INSERT INTO main."$name" ($common) SELECT $common FROM bk."$name"');
        }
      });
    } finally {
      await db.customStatement('DETACH DATABASE bk');
      await db.customStatement('PRAGMA foreign_keys = ON');
      await work.delete(recursive: true);
    }
    db.notifyUpdates({for (final t in db.allTables) TableUpdate.onTable(t)});
    await db.audit('backup.restore', after: {'schema': info.schema, 'createdAt': info.createdAt.toIso8601String()});
  }

  // ── before the database is opened ──────────────────────────────────

  /// Copies the database file before a new release upgrades its layout.
  /// Best effort: never stops the program from starting.
  static Future<void> beforeOpen() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final sep = Platform.pathSeparator;
      final file = File('${docs.path}${sep}mlk_sync_store.sqlite');
      if (!await file.exists()) return;
      final version = await _userVersion(file);
      if (version <= 0 || version >= AppDatabase.currentSchema) return;
      final dir = await (await _defaultFolder()).create(recursive: true);
      final stamp = _stamp(DateTime.now());
      final target = '${dir.path}${sep}before-upgrade-v$version-$stamp.sqlite';
      await file.copy(target);
      final wal = File('${file.path}-wal');
      if (await wal.exists()) await wal.copy('$target-wal');
    } catch (_) {}
  }

  /// SQLite keeps the layout version («user_version») at byte 60.
  static Future<int> _userVersion(File f) async {
    final raf = await f.open();
    try {
      final head = await raf.read(64);
      if (head.length < 64) return 0;
      return ByteData.sublistView(Uint8List.fromList(head)).getUint32(60);
    } finally {
      await raf.close();
    }
  }

  static String _stamp(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }
}

// ── file format ──────────────────────────────────────────────────────
//
// «MLKBK1\n» · header length (4 bytes, big endian) · header (JSON) ·
// AES-256-GCM( gzip(SQLite file) ), the header being authenticated too.

// Top-level: the background isolate receives only these values.
Future<Uint8List> _sealInBackground(
        Uint8List raw, Map<String, Object?> header, String? password) =>
    Isolate.run(() => _seal(raw, header, password));

Future<Uint8List> _openInBackground(Uint8List bytes, String? password) =>
    Isolate.run(() => _open(bytes, password));

Uint8List _seal(Uint8List raw, Map<String, Object?> header, String? password) {
  final rnd = Random.secure();
  Uint8List random(int n) => Uint8List.fromList(List.generate(n, (_) => rnd.nextInt(256)));
  final salt = random(16), nonce = random(12);
  final full = {
    ...header,
    'salt': base64.encode(salt),
    'nonce': base64.encode(nonce),
    'iterations': BackupService._iterations,
  };
  final headerBytes = utf8.encode(jsonEncode(full));
  final key = _key(password, salt, BackupService._iterations);
  final cipher = pc.GCMBlockCipher(pc.AESEngine())
    ..init(true, pc.AEADParameters(pc.KeyParameter(key), 128, nonce, headerBytes));
  final body = cipher.process(Uint8List.fromList(gzip.encode(raw)));
  final out = BytesBuilder(copy: false)
    ..add(ascii.encode(BackupService._magic))
    ..add((ByteData(4)..setUint32(0, headerBytes.length)).buffer.asUint8List())
    ..add(headerBytes)
    ..add(body);
  return out.takeBytes();
}

(Map<String, Object?>, int) _split(Uint8List bytes) {
  const magic = BackupService._magic;
  if (bytes.length < magic.length + 4 ||
      ascii.decode(bytes.sublist(0, magic.length), allowInvalid: true) != magic) {
    throw const BackupException(BackupError.notABackup);
  }
  final len = ByteData.sublistView(bytes, magic.length, magic.length + 4).getUint32(0);
  final start = magic.length + 4;
  if (len <= 0 || start + len > bytes.length) {
    throw const BackupException(BackupError.notABackup);
  }
  try {
    final header = jsonDecode(utf8.decode(bytes.sublist(start, start + len)));
    if (header is! Map<String, Object?> || header['app'] != 'MLK Sync Store') {
      throw const BackupException(BackupError.notABackup);
    }
    return (header, start + len);
  } on FormatException {
    throw const BackupException(BackupError.notABackup);
  }
}

Uint8List _open(Uint8List bytes, String? password) {
  final (header, bodyStart) = _split(bytes);
  final protected = header['protected'] == true;
  if (protected && (password == null || password.isEmpty)) {
    throw const BackupException(BackupError.wrongPassword);
  }
  final magicLen = BackupService._magic.length;
  final headerBytes = bytes.sublist(magicLen + 4, bodyStart);
  try {
    final salt = base64.decode('${header['salt']}');
    final nonce = base64.decode('${header['nonce']}');
    final iterations = (header['iterations'] as num).toInt();
    final key = _key(protected ? password : null, salt, iterations);
    final cipher = pc.GCMBlockCipher(pc.AESEngine())
      ..init(false, pc.AEADParameters(pc.KeyParameter(key), 128, nonce, headerBytes));
    final raw = gzip.decode(cipher.process(bytes.sublist(bodyStart)));
    final sqlite = ascii.encode('SQLite format 3');
    for (var i = 0; i < sqlite.length; i++) {
      if (raw.length <= i || raw[i] != sqlite[i]) {
        throw const BackupException(BackupError.notABackup);
      }
    }
    return Uint8List.fromList(raw);
  } on BackupException {
    rethrow;
  } catch (_) {
    throw const BackupException(BackupError.wrongPassword);
  }
}

Uint8List _key(String? password, Uint8List salt, int iterations) {
  final secret = utf8.encode(
      password == null || password.isEmpty ? BackupService._builtIn : 'pw:$password');
  final d = pc.PBKDF2KeyDerivator(pc.HMac(pc.SHA256Digest(), 64))
    ..init(pc.Pbkdf2Parameters(salt, iterations, 32));
  return d.process(Uint8List.fromList(secret));
}

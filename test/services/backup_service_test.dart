import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/backup_service.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late AppDatabase db;
  late CatalogService catalog;
  late BackupService backup;
  late Directory dir;
  late String oil;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    catalog = CatalogService(db);
    dir = await Directory.systemTemp.createTemp('mlk_backup_test');
    backup = BackupService(db, folder: () async => dir);
    oil = await catalog.saveProduct(const ProductInput(
        nameAr: 'زيت', barcodes: ['6130000000011'], tierPrices: {PriceTier.retail: 18000}));
    final sup = await catalog.addSupplier(name: 'المورد');
    await PurchaseService(db)
        .recordPurchase(supplierId: sup, lines: [PurchaseLineInput(oil, 10, 12000)]);
    await SaleService(db).recordSale(
        lines: [SaleLineInput(oil, 3, 18000)], payment: Payment.cash(54000), allowBelowCost: false);
    await db.writeSetting('locale', 'fr');
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<int> stock() async => (await catalog.productView(oil)).stock;
  Future<int> count(String table) async =>
      (await db.customSelect('SELECT COUNT(*) AS n FROM "$table"').getSingle()).read<int>('n');

  test('backup without password: everything comes back, later changes are gone', () async {
    final bytes = await backup.createBytes();
    final info = BackupService.inspect(bytes);
    expect(info.protected, isFalse);
    expect(info.schema, AppDatabase.currentSchema);
    // The SQLite file is not readable in the backup.
    expect(latin1.decode(bytes, allowInvalid: true).contains('SQLite format 3'), isFalse);

    expect(await stock(), 7);
    await SaleService(db).recordSale(
        lines: [SaleLineInput(oil, 5, 18000)], payment: Payment.cash(90000), allowBelowCost: false);
    await catalog.saveProduct(const ProductInput(nameAr: 'شاي', tierPrices: {PriceTier.retail: 5000}));
    await db.writeSetting('locale', 'ar');
    expect(await stock(), 2);
    expect(await count('products'), 2);

    await backup.restore(bytes, saveCurrentFirst: false);

    expect(await stock(), 7);
    expect(await count('products'), 1);
    expect(await count('sales'), 1);
    expect(await db.readSetting('locale'), 'fr');
    expect((await catalog.findByBarcode('6130000000011'))?.product.id, oil);
  });

  test('backup with password: wrong or missing password refused, right one works', () async {
    final bytes = await backup.createBytes(password: 'محل2026');
    expect(BackupService.inspect(bytes).protected, isTrue);
    await catalog.saveProduct(const ProductInput(nameAr: 'شاي', tierPrices: {PriceTier.retail: 5000}));

    for (final wrong in [null, '', 'wrong']) {
      await expectLater(
          backup.restore(bytes, password: wrong, saveCurrentFirst: false),
          throwsA(isA<BackupException>()
              .having((e) => e.error, 'error', BackupError.wrongPassword)));
    }
    expect(await count('products'), 2, reason: 'nothing changed after a refused restore');

    await backup.restore(bytes, password: 'محل2026', saveCurrentFirst: false);
    expect(await count('products'), 1);
  });

  test('damaged file, foreign file and newer release are refused', () async {
    final bytes = await backup.createBytes();

    final damaged = Uint8List.fromList(bytes)..[bytes.length - 20] ^= 0xFF;
    await expectLater(backup.restore(damaged, saveCurrentFirst: false),
        throwsA(isA<BackupException>().having((e) => e.error, 'error', BackupError.wrongPassword)));

    expect(() => BackupService.inspect(Uint8List.fromList(utf8.encode('hello world, not a backup'))),
        throwsA(isA<BackupException>().having((e) => e.error, 'error', BackupError.notABackup)));

    // Same file, header saying it comes from a newer database layout.
    final text = latin1.decode(bytes);
    final newer = latin1.encode(text.replaceFirst(
        '"schema":${AppDatabase.currentSchema}', '"schema":${AppDatabase.currentSchema + 1}'));
    expect(BackupService.inspect(newer).schema, AppDatabase.currentSchema + 1);
    await expectLater(backup.restore(newer, saveCurrentFirst: false),
        throwsA(isA<BackupException>().having((e) => e.error, 'error', BackupError.tooNew)));
    expect(await count('products'), 1);
  });

  test('backup made before a newer column existed: the column gets its default', () async {
    final bytes = await backup.createBytes();
    // Simulate an older file: drop products.category from a copy.
    final old = await Directory.systemTemp.createTemp('mlk_old');
    addTearDown(() => old.delete(recursive: true));
    final raw = await _decryptForTest(bytes, old);
    final copy = AppDatabase(NativeDatabase(raw));
    await copy.customStatement('PRAGMA foreign_keys = OFF');
    await copy.customStatement('ALTER TABLE products DROP COLUMN category');
    final olderBytes = await BackupService(copy, folder: () async => old).createBytes();
    await copy.close();

    await catalog.saveProduct(const ProductInput(nameAr: 'شاي', tierPrices: {PriceTier.retail: 5000}));
    await backup.restore(olderBytes, saveCurrentFirst: false);
    expect(await count('products'), 1);
    expect((await catalog.productView(oil)).product.category, isNull);
  });

  test('one automatic backup a day, the last ten are kept, safety copy before restore', () async {
    final first = await backup.autoBackupIfDue();
    expect(first, isNotNull);
    expect(await backup.autoBackupIfDue(), isNull, reason: 'already one today');
    expect(await backup.autoBackupIfDue(now: DateTime.now().add(const Duration(days: 1))), isNotNull);

    for (var i = 0; i < 12; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1100)); // distinct names
      await backup.saveToFolder(automatic: true);
    }
    final autos = (await backup.list()).where((b) => b.automatic).toList();
    expect(autos, hasLength(BackupService.keepAutomatic));

    final manual = await backup.saveToFolder(password: 'x');
    expect(manual.automatic, isFalse);
    expect((await backup.list()).first.automatic, isFalse);
    expect(manual.name, endsWith('.${BackupService.extension}'));
  }, timeout: const Timeout(Duration(minutes: 2)));
}

/// Writes the backup's database to a file (through a restore into a fresh
/// in-memory database, then a plain copy).
Future<File> _decryptForTest(Uint8List bytes, Directory dir) async {
  final fresh = AppDatabase(NativeDatabase.memory());
  await BackupService(fresh, folder: () async => dir).restore(bytes, saveCurrentFirst: false);
  final f = File('${dir.path}/copy.sqlite');
  await fresh.customStatement('VACUUM INTO ?', [f.path]);
  await fresh.close();
  return f;
}

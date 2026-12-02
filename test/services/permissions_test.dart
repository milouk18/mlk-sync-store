// Accounts and permissions are checked inside the services: a cashier
// cannot do, by any screen or shortcut, what his account does not allow.
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/domain/permissions.dart';
import 'package:mlk_sync_store/domain/pricing.dart';
import 'package:mlk_sync_store/services/auth_service.dart';
import 'package:mlk_sync_store/services/backup_service.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/customer_service.dart';
import 'package:mlk_sync_store/services/inventory_service.dart';
import 'package:mlk_sync_store/services/purchase_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;
  late AuthService auth;
  late CatalogService catalog;
  late SaleService sales;
  late String oil, ayoub;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    auth = AuthService(db);
    catalog = CatalogService(db);
    sales = SaleService(db);
    oil = await catalog.saveProduct(const ProductInput(nameAr: 'زيت', tierPrices: {PriceTier.retail: 18000}));
    ayoub = await catalog.addSupplier(name: 'أيوب');
    await PurchaseService(db).recordPurchase(supplierId: ayoub, lines: [PurchaseLineInput(oil, 5, 12000)]);
  });

  tearDown(() => db.close());

  Future<SaleResult> sell({int price = 18000, int qty = 1, Payment? pay, bool belowCost = false}) =>
      sales.recordSale(
          lines: [SaleLineInput(oil, qty, price)],
          payment: pay ?? Payment.cash(price * qty),
          allowBelowCost: belowCost);

  Future<String> setUpShop() async {
    final owner = await auth.createUser(name: 'صاحب', role: Role.cashier, code: '9999');
    expect(auth.roleOf(auth.current.value!), Role.owner, reason: 'the first account is always the owner');
    final cashier = await auth.createUser(name: 'كريم', role: Role.cashier, code: '1234');
    expect(owner, isNotEmpty);
    auth.signOut();
    return cashier;
  }

  test('no accounts: everything open, like earlier releases', () async {
    await auth.load();
    expect(auth.required.value, isFalse);
    await sell();
    await sales.returnItems((await db.select(db.sales).get()).single.id, cancelAll: true);
  });

  test('accounts exist, nobody signed in: nothing can be done', () async {
    await setUpShop();
    expect(() => sell(), throwsA(isA<PermissionDenied>()));
    expect(() => catalog.saveProduct(const ProductInput(nameAr: 'سكر')), throwsA(isA<PermissionDenied>()));
  });

  test('cashier: sells and discounts, but no price raise, loss, cancel, products, purchases, backups', () async {
    final cashier = await setUpShop();
    await auth.signIn(cashier, '1234');
    await sell(); // own price
    await sell(price: 17000); // discount: allowed to a cashier
    await expectLater(sell(price: 19000), throwsA(isA<PermissionDenied>()), reason: 'price raise');
    await expectLater(sell(price: 10000, belowCost: true), throwsA(isA<PermissionDenied>()));
    final saleId = (await db.select(db.sales).get()).first.id;
    await sales.returnItems(saleId, qtyByProduct: {oil: 1}); // returns: allowed
    await expectLater(sales.returnItems(saleId, cancelAll: true), throwsA(isA<PermissionDenied>()));
    await expectLater(
        catalog.saveProduct(ProductInput(id: oil, nameAr: 'زيت', tierPrices: const {PriceTier.retail: 1000})),
        throwsA(isA<PermissionDenied>()));
    await expectLater(PurchaseService(db).recordPurchase(supplierId: ayoub, lines: [PurchaseLineInput(oil, 1, 100)]),
        throwsA(isA<PermissionDenied>()));
    await expectLater(InventoryService(db).adjustStock(oil, 5), throwsA(isA<PermissionDenied>()));
    final backup = BackupService(db);
    await expectLater(backup.restore(Uint8List(0)), throwsA(isA<PermissionDenied>()));
    // Selling more than the stock needs its own permission.
    await expectLater(sell(qty: 50), throwsA(isA<NegativeStockException>()));
    expect(await catalog.stockOf(oil), 4, reason: 'refused sales changed nothing');
  });

  test('every refused / sensitive action leaves an audit line with user and values', () async {
    final cashier = await setUpShop();
    await auth.signIn(cashier, '1234');
    await sell(price: 17000);
    final trail = await db.auditTrail();
    final override = trail.firstWhere((a) => a.action == 'sale.override');
    expect(override.userName, 'كريم');
    expect(override.after, contains('17000'));
    expect(trail.any((a) => a.action == 'login' && a.userName == 'كريم'), isTrue);

    auth.signOut();
    final owner = (await auth.users()).firstWhere((u) => u.name == 'صاحب');
    await auth.signIn(owner.id, '9999');
    await catalog.saveProduct(ProductInput(id: oil, nameAr: 'زيت', tierPrices: const {PriceTier.retail: 20000}));
    final prices = (await db.auditTrail()).firstWhere((a) => a.action == 'product.prices');
    expect(prices.before, contains('18000'));
    expect(prices.after, contains('20000'));
    expect(prices.userName, 'صاحب');
  });

  test('codes are never stored, wrong codes lock the account for a minute', () async {
    final cashier = await setUpShop();
    final row = (await db.select(db.appUsers).get()).firstWhere((u) => u.id == cashier);
    expect(row.pinHash, isNot(contains('1234')));
    expect(row.pinHash, startsWith('pbkdf2-sha256\$'));
    final t0 = DateTime(2026, 12, 2, 10);
    for (var i = 0; i < AuthService.maxTries - 1; i++) {
      await expectLater(auth.signIn(cashier, '0000', now: t0),
          throwsA(isA<SignInException>().having((e) => e.error, 'error', SignInError.wrongCode)));
    }
    await expectLater(auth.signIn(cashier, '0000', now: t0),
        throwsA(isA<SignInException>().having((e) => e.error, 'error', SignInError.tooManyTries)));
    // Even the right code waits for the end of the lock.
    await expectLater(auth.signIn(cashier, '1234', now: t0.add(const Duration(seconds: 10))),
        throwsA(isA<SignInException>().having((e) => e.error, 'error', SignInError.tooManyTries)));
    await auth.signIn(cashier, '1234', now: t0.add(const Duration(minutes: 2)));
    expect(auth.current.value!.id, cashier);
    expect((await db.auditTrail()).where((a) => a.action == 'login.failed'), hasLength(AuthService.maxTries));
  });

  test('the last owner can never be removed; a cashier cannot manage users', () async {
    final cashier = await setUpShop();
    final owner = (await auth.users()).firstWhere((u) => u.name == 'صاحب');
    await auth.signIn(owner.id, '9999');
    await expectLater(auth.updateUser(owner.id, active: false), throwsA(isA<AccountRuleException>()));
    await expectLater(auth.updateUser(owner.id, role: Role.cashier), throwsA(isA<AccountRuleException>()));
    auth.signOut();
    await auth.signIn(cashier, '1234');
    await expectLater(auth.createUser(name: 'x', role: Role.owner, code: '5555'), throwsA(isA<PermissionDenied>()));
    await expectLater(auth.updateUser(cashier, perms: Perm.values.toSet()), throwsA(isA<PermissionDenied>()));
  });

  test('permissions changed by the owner apply at once', () async {
    final cashier = await setUpShop();
    final owner = (await auth.users()).firstWhere((u) => u.name == 'صاحب');
    await auth.signIn(owner.id, '9999');
    await auth.updateUser(cashier, perms: {...defaultPerms(Role.cashier)}..remove(Perm.debtSale));
    auth.signOut();
    await auth.signIn(cashier, '1234');
    final c = await CustomerService(db).addCustomer(name: 'سليم');
    await expectLater(sell(pay: Payment.debt(18000, customerId: c)), throwsA(isA<PermissionDenied>()));
  });

  test('customer debt limit', () async {
    final customers = CustomerService(db);
    final c = await customers.addCustomer(name: 'سليم');
    await customers.setDebtLimit(c, 30000);
    await sell(pay: Payment.debt(18000, customerId: c));
    await expectLater(sell(pay: Payment.debt(18000, customerId: c)), throwsA(isA<DebtLimitException>()));
    expect(await customers.balanceOf(c), 18000);
    await customers.recordPayment(c, 18000);
    await sell(pay: Payment.debt(18000, customerId: c));
  });

  test('database from release v7 gets accounts, audit log and debt limit', () async {
    final dir = await Directory.systemTemp.createTemp('mlkv7');
    final f = File('${dir.path}/v7.sqlite');
    var d = AppDatabase(NativeDatabase(f));
    await CustomerService(d).addCustomer(name: 'قديم');
    // Make it a v7 file: without the v8 tables and column.
    await d.customStatement('DROP TABLE app_users');
    await d.customStatement('DROP TABLE audit_entries');
    await d.customStatement('ALTER TABLE customers DROP COLUMN debt_limit_centimes');
    await d.customStatement('PRAGMA user_version = 7');
    await d.close();
    d = AppDatabase(NativeDatabase(f));
    final c = (await d.select(d.customers).get()).single;
    expect(c.name, 'قديم');
    expect(c.debtLimitCentimes, isNull);
    expect(await AuthService(d).hasUsers(), isFalse);
    await d.audit('test');
    expect(await d.auditTrail(), hasLength(1));
    await d.close();
    await dir.delete(recursive: true);
  });
}

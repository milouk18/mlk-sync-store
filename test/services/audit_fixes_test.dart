// Fixes of the full audit (fix/full-audit): search and duplicates with
// Arabic spellings, invoice numbers that never repeat, indexes, payments.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/domain/payment.dart';
import 'package:mlk_sync_store/services/catalog_service.dart';
import 'package:mlk_sync_store/services/customer_service.dart';
import 'package:mlk_sync_store/services/sale_service.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;
  late CatalogService catalog;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    catalog = CatalogService(db);
  });

  tearDown(() => db.close());

  test('search finds «أسبرين» typed «اسبرين», «حليب كاملة» typed «كامله»', () async {
    final a = await catalog.saveProduct(const ProductInput(nameAr: 'أسبرين 500'));
    final m = await catalog.saveProduct(const ProductInput(nameAr: 'حليب كاملة الدسم'));
    await catalog.saveProduct(const ProductInput(nameAr: 'سكر'));

    Future<List<String>> ids(String q) async =>
        [for (final v in await catalog.searchProducts(q)) v.product.id];
    expect(await ids('اسبرين'), [a]);
    expect(await ids('إسبرين'), [a]);
    expect(await ids('كامله'), [m]);
    expect(await ids(''), hasLength(3));
  });

  test('French names: case ignored, accents kept as typed', () async {
    final h = await catalog.saveProduct(const ProductInput(nameAr: 'زيت', nameFr: 'Huile Elio'));
    final e = await catalog.saveProduct(const ProductInput(nameAr: 'كراس', nameFr: 'Cahier École'));
    expect([for (final v in await catalog.searchProducts('huile')) v.product.id], [h]);
    expect([for (final v in await catalog.searchProducts('École')) v.product.id], [e]);
  });

  test('a «%» or «_» typed in the search does not list every product', () async {
    await catalog.saveProduct(const ProductInput(nameAr: 'زيت'));
    await catalog.saveProduct(const ProductInput(nameAr: 'تخفيض 50%'));
    expect((await catalog.searchProducts('%')).map((v) => v.product.nameAr), ['تخفيض 50%']);
    expect(await catalog.searchProducts('_'), isEmpty);
  });

  test('same product name with another hamza is flagged before saving', () async {
    await catalog.saveProduct(const ProductInput(nameAr: 'أرز بسمتي'));
    expect(await catalog.sameName('ارز  بسمتي'), hasLength(1));
  });

  test('duplicate suppliers: same name (Arabic spelling) or same phone', () async {
    await catalog.addSupplier(name: 'مؤسسة الأمل', phone: '0555 12 34 56');
    expect((await catalog.findDuplicateSupplier('مؤسسه الامل'))?.name, 'مؤسسة الأمل');
    expect((await catalog.findDuplicateSupplier('آخر', phone: '٠٥٥٥١٢٣٤٥٦'))?.name,
        'مؤسسة الأمل');
    expect(await catalog.findDuplicateSupplier('مورد جديد', phone: '0666000000'), isNull);
  });

  test('duplicate customers: «أحمد» and «احمد» are the same', () async {
    final customers = CustomerService(db);
    await customers.addCustomer(name: 'أحمد');
    await expectLater(
        customers.addCustomer(name: 'احمد'), throwsA(isA<DuplicateCustomerException>()));
    expect(await customers.list(query: 'احمد'), hasLength(1));
  });

  test('invoice numbers never repeat even if the counter was lost', () async {
    final p = await catalog.saveProduct(const ProductInput(nameAr: 'قلم'));
    final sales = SaleService(db);
    Future<String?> sell() async {
      final r = await sales.recordSale(
          lines: [SaleLineInput(p, 1, 5000)],
          payment: Payment.cash(5000),
          allowBelowCost: true);
      return (await (db.select(db.sales)..where((s) => s.id.equals(r.saleId))).getSingle())
          .number;
    }

    expect(await sell(), '000-000001');
    expect(await sell(), '000-000002');
    // Counter gone (or put back by an older backup): numbering continues.
    await db.writeSetting('sale.seq', '0');
    expect(await sell(), '000-000003');
  });

  test('indexes on the columns screens filter on exist', () async {
    await db.customSelect('SELECT 1').get(); // opens the database
    final rows = await db
        .customSelect("SELECT name FROM sqlite_master WHERE type = 'index'")
        .get();
    final names = rows.map((r) => r.read<String>('name')).toSet();
    expect(names, containsAll(AppDatabase.indexes.keys));
  });

  test('a payment can never take a debt below zero, even twice at once', () async {
    final customers = CustomerService(db);
    final c = await customers.addCustomer(name: 'سليم');
    final p = await catalog.saveProduct(const ProductInput(nameAr: 'خبز'));
    await SaleService(db).recordSale(
        lines: [SaleLineInput(p, 1, 10000)],
        payment: Payment.debt(10000, customerId: c),
        allowBelowCost: true);
    final results = await Future.wait([
      customers.recordPayment(c, 10000).then((_) => true, onError: (_) => false),
      customers.recordPayment(c, 10000).then((_) => true, onError: (_) => false),
    ]);
    expect(results.where((ok) => ok), hasLength(1));
    expect(await customers.balanceOf(c), 0);
  });
}

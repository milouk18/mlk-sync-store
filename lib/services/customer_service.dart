import 'package:drift/drift.dart';

import '../data/database.dart';
import '../domain/permissions.dart';
import 'auth_service.dart';
import '../domain/digits.dart';
import '../domain/text_search.dart';

/// A customer with the same name or phone already exists.
class DuplicateCustomerException implements Exception {
  DuplicateCustomerException(this.existing);
  final Customer existing;
  @override
  String toString() => 'DuplicateCustomerException: ${existing.name}';
}

/// Payment larger than what the customer owes, or not positive.
class InvalidPaymentException implements Exception {
  InvalidPaymentException(this.balanceCentimes);
  final int balanceCentimes;
  @override
  String toString() => 'InvalidPaymentException: owes $balanceCentimes';
}

class CustomerBalance {
  const CustomerBalance(this.customer, this.balanceCentimes);
  final Customer customer;

  /// What the customer still owes (debt sales − payments).
  final int balanceCentimes;
}

/// One line of a customer's statement.
class StatementLine {
  const StatementLine({
    required this.at,
    required this.kind,
    required this.amountCentimes,
    required this.balanceCentimes,
    this.reference,
  });
  final DateTime at;

  /// sale (debt), payment, or return (on a debt invoice).
  final String kind;

  /// + adds to the debt, − pays it back.
  final int amountCentimes;

  /// Balance after this line.
  final int balanceCentimes;

  /// Invoice number, payment note…
  final String? reference;
}

/// Customers, their debts and payments (all offline).
class CustomerService {
  CustomerService(this.db, {this.onPaymentInTransaction, this.onCommitted});
  final AppDatabase db;

  /// Runs inside the payment's transaction (a linked phone queues it).
  final Future<void> Function(String paymentId)? onPaymentInTransaction;
  final void Function()? onCommitted;

  /// «أحمد» and «احمد», «Karim » and «karim» are the same name.
  static String _norm(String s) => foldText(s);
  static String _digits(String? s) => normalizeDigits(s ?? '').replaceAll(RegExp(r'[^0-9]'), '');

  /// An existing customer with the same name, or the same phone number.
  Future<Customer?> findDuplicate(String name, String? phone) async {
    final n = _norm(name), p = _digits(phone);
    for (final c in await db.select(db.customers).get()) {
      if (_norm(c.name) == n) return c;
      if (p.length >= 6 && _digits(c.phone) == p) return c;
    }
    return null;
  }

  /// Adds a customer; refuses a duplicate unless [allowDuplicate].
  Future<String> addCustomer({required String name, String? phone, bool allowDuplicate = false}) async {
    if (name.trim().isEmpty) throw ArgumentError.value(name, 'name', 'required');
    db.access.require(Perm.manageCustomers);
    if (!allowDuplicate) {
      final d = await findDuplicate(name, phone);
      if (d != null) throw DuplicateCustomerException(d);
    }
    final id = newId();
    await db.into(db.customers).insert(CustomersCompanion.insert(
        id: Value(id),
        name: name.trim(),
        phone: Value((phone ?? '').trim().isEmpty ? null : phone!.trim())));
    return id;
  }

  Future<bool> _isLinkedPhone() async => await db.readSetting('link.token') != null;

  /// What is still owed on one debt invoice: its debt minus the goods
  /// brought back on it (a return first reduces what is owed).
  static const _saleDebt =
      'MAX(0, s.debt_centimes - coalesce((SELECT SUM(r.total_centimes) FROM sale_returns r '
      'WHERE r.sale_id = s.id), 0))';

  /// Debt from this device's own data: debt sales (not cancelled, less
  /// returns) − payments.
  Future<Map<String, int>> _localBalances({bool pendingOnly = false}) async {
    final pendSale = pendingOnly
        ? "AND s.id IN (SELECT sale_id FROM sync_outbox WHERE state = 'pending')"
        : '';
    final pendPay = pendingOnly
        ? "AND p.id IN (SELECT id FROM sync_ops WHERE state = 'pending')"
        : '';
    final rows = await db.customSelect(
      'SELECT c.id AS id, '
      '(SELECT coalesce(SUM($_saleDebt), 0) FROM sales s '
      ' WHERE s.customer_id = c.id AND s.cancelled_at IS NULL $pendSale) - '
      '(SELECT coalesce(SUM(p.amount_centimes), 0) FROM customer_payments p '
      ' WHERE p.customer_id = c.id $pendPay) AS bal '
      'FROM customers c',
      readsFrom: {
        db.customers,
        db.sales,
        db.saleReturns,
        db.customerPayments,
        db.syncOutbox,
        db.syncOps
      },
    ).get();
    return {for (final r in rows) r.read<String>('id'): r.read<int>('bal')};
  }

  /// What each customer owes. On a linked phone: the computer's figure
  /// (all devices) + this phone's sales and payments not yet sent.
  Future<Map<String, int>> balances() async {
    if (!await _isLinkedPhone()) return _localBalances();
    final hub = {
      for (final r in await db.select(db.hubCustomerBalances).get()) r.customerId: r.balanceCentimes
    };
    final pending = await _localBalances(pendingOnly: true);
    final ids = {...hub.keys, ...pending.keys};
    return {for (final id in ids) id: (hub[id] ?? 0) + (pending[id] ?? 0)};
  }

  Future<int> balanceOf(String customerId) async => (await balances())[customerId] ?? 0;

  /// Customers (name or phone containing [query]) with what they owe,
  /// biggest debt first.
  Future<List<CustomerBalance>> list({String query = '', bool debtorsOnly = false}) async {
    final b = await balances();
    final q = _norm(query);
    final out = [
      for (final c in await db.select(db.customers).get())
        if (q.isEmpty ||
            _norm(c.name).contains(q) ||
            (_digits(q).isNotEmpty && _digits(c.phone).contains(_digits(q))))
          if (!debtorsOnly || (b[c.id] ?? 0) > 0) CustomerBalance(c, b[c.id] ?? 0),
    ];
    out.sort((a, c) {
      final d = c.balanceCentimes.compareTo(a.balanceCentimes);
      return d != 0 ? d : a.customer.name.compareTo(c.customer.name);
    });
    return out;
  }

  /// Total owed by all customers.
  Future<int> totalDebts() async =>
      (await balances()).values.where((v) => v > 0).fold<int>(0, (a, v) => a + v);

  /// Highest debt allowed for the customer (null: no limit).
  Future<void> setDebtLimit(String customerId, int? limitCentimes) async {
    db.access.require(Perm.manageCustomers);
    if (limitCentimes != null && limitCentimes < 0) throw ArgumentError.value(limitCentimes, 'limit');
    final before = await (db.select(db.customers)..where((c) => c.id.equals(customerId))).getSingle();
    await (db.update(db.customers)..where((c) => c.id.equals(customerId)))
        .write(CustomersCompanion(debtLimitCentimes: Value(limitCentimes), updatedAt: Value(DateTime.now())));
    await db.audit('customer.limit', entity: 'customer', entityId: customerId,
        before: {'limit': before.debtLimitCentimes}, after: {'limit': limitCentimes});
  }

  /// Records money paid back (partial or full). Never more than owed.
  Future<String> recordPayment(String customerId, int amountCentimes,
      {String? note, DateTime? at}) async {
    db.access.require(Perm.manageCustomers);
    final id = await db.transaction(() async {
      // Checked inside the transaction: two payments typed at the same time
      // (double tap) can never take the debt below zero.
      final owed = await balanceOf(customerId);
      if (amountCentimes <= 0 || amountCentimes > owed) throw InvalidPaymentException(owed);
      final pid = newId();
      await db.into(db.customerPayments).insert(CustomerPaymentsCompanion.insert(
            id: Value(pid),
            customerId: customerId,
            amountCentimes: amountCentimes,
            at: Value(at ?? DateTime.now()),
            note: Value(note),
          ));
      await onPaymentInTransaction?.call(pid);
      return pid;
    });
    onCommitted?.call();
    return id;
  }

  /// Debt sales, debt brought back, and payments, oldest first, with the
  /// running balance (this device's data; on a linked phone the computer
  /// holds the full history).
  Future<List<StatementLine>> statement(String customerId) async {
    final sales = await (db.select(db.sales)
          ..where((s) =>
              s.customerId.equals(customerId) &
              s.debtCentimes.isBiggerThanValue(0) &
              s.cancelledAt.isNull()))
        .get();
    final events = <(DateTime, String, int, String?)>[];
    for (final s in sales) {
      events.add((s.at, 'sale', s.debtCentimes, s.number));
      final rets = await (db.select(db.saleReturns)
            ..where((r) => r.saleId.equals(s.id))
            ..orderBy([(r) => OrderingTerm.asc(r.at)]))
          .get();
      var left = s.debtCentimes;
      for (final r in rets) {
        final off = r.totalCentimes < left ? r.totalCentimes : left;
        left -= off;
        if (off > 0) events.add((r.at, 'return', -off, s.number));
      }
    }
    for (final p in await (db.select(db.customerPayments)
          ..where((p) => p.customerId.equals(customerId)))
        .get()) {
      events.add((p.at, 'payment', -p.amountCentimes, p.note));
    }
    events.sort((a, b) => a.$1.compareTo(b.$1));
    var bal = 0;
    return [
      for (final e in events)
        StatementLine(
            at: e.$1,
            kind: e.$2,
            amountCentimes: e.$3,
            balanceCentimes: bal += e.$3,
            reference: e.$4),
    ];
  }

  /// Computer: each customer's balance, sent to the phones with the catalog.
  Future<Map<String, int>> balancesForPhones() => _localBalances();

  /// Phone: keeps the computer's balances (replaces the previous copy).
  Future<void> applyHubBalances(Map<String, int> b) => db.transaction(() async {
        await db.delete(db.hubCustomerBalances).go();
        for (final e in b.entries) {
          await db.into(db.hubCustomerBalances).insert(
              HubCustomerBalancesCompanion.insert(customerId: e.key, balanceCentimes: e.value));
        }
      });
}

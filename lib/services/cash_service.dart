import 'package:drift/drift.dart';

import '../data/database.dart';
import '../domain/permissions.dart';
import 'auth_service.dart';

/// A drawer is already open (close it first) / none is open.
class CashDrawerStateException implements Exception {
  CashDrawerStateException(this.code);

  /// already_open or not_open.
  final String code;
  @override
  String toString() => 'CashDrawerStateException: $code';
}

/// What should be in the drawer now.
class DrawerStatus {
  const DrawerStatus({
    required this.session,
    required this.cashSalesCentimes,
    required this.paymentsCentimes,
    required this.incomesCentimes,
    required this.expensesCentimes,
    required this.refundsCentimes,
  });
  final CashSession session;
  final int cashSalesCentimes;

  /// Debts paid back in cash.
  final int paymentsCentimes;
  final int incomesCentimes;
  final int expensesCentimes;

  /// Money given back for returned goods (not taken off a debt).
  final int refundsCentimes;

  int get expectedCentimes =>
      session.openingCentimes +
      cashSalesCentimes +
      paymentsCentimes +
      incomesCentimes -
      expensesCentimes -
      refundsCentimes;
}

/// Totals of a period (day, week, month, year or any range).
class PeriodReport {
  const PeriodReport({
    required this.from,
    required this.to,
    required this.salesCount,
    required this.salesCentimes,
    required this.cashCentimes,
    required this.cardCentimes,
    required this.debtCentimes,
    required this.returnsCentimes,
    required this.grossProfitCentimes,
    required this.expensesCentimes,
    required this.incomesCentimes,
    required this.paymentsCentimes,
  });
  final DateTime from, to;
  final int salesCount;

  /// All invoices of the period (a cancellation comes back in returns).
  final int salesCentimes;
  final int cashCentimes, cardCentimes, debtCentimes;

  /// Goods brought back in the period (cancellations included).
  final int returnsCentimes;

  /// (price − actual cost) of what was sold, less what was brought back.
  final int grossProfitCentimes;
  final int expensesCentimes, incomesCentimes;

  /// Debts paid back in the period.
  final int paymentsCentimes;

  int get netSalesCentimes => salesCentimes - returnsCentimes;
  int get netProfitCentimes => grossProfitCentimes - expensesCentimes + incomesCentimes;
}

/// Cash drawer (open/close), expenses and other income, and period
/// reports. All local and offline.
class CashService {
  CashService(this.db, {this.onEntryInTransaction, this.onCommitted});
  final AppDatabase db;

  /// Runs inside the entry's transaction (a linked phone queues it).
  final Future<void> Function(String entryId)? onEntryInTransaction;
  final void Function()? onCommitted;

  static const expense = 'expense', income = 'income';

  Future<CashSession?> openSession() => (db.select(db.cashSessions)
        ..where((s) => s.closedAt.isNull())
        ..orderBy([(s) => OrderingTerm.desc(s.openedAt)])
        ..limit(1))
      .getSingleOrNull();

  Future<String> open(int openingCentimes, {DateTime? at}) async {
    if (openingCentimes < 0) throw ArgumentError.value(openingCentimes, 'opening');
    db.access.require(Perm.openDrawer);
    return db.transaction(() async {
      if (await openSession() != null) throw CashDrawerStateException('already_open');
      final id = newId();
      await db.into(db.cashSessions).insert(CashSessionsCompanion.insert(
          id: Value(id), openedAt: Value(at ?? DateTime.now()), openingCentimes: openingCentimes));
      return id;
    });
  }

  Future<int> _sum(String sql, List<Variable> vars, Set<ResultSetImplementation> from) async =>
      (await db.customSelect(sql, variables: vars, readsFrom: from).getSingle()).read<int>('v');

  /// Expected cash since the drawer was opened (this device only).
  Future<DrawerStatus?> status({DateTime? now}) async {
    final s = await openSession();
    if (s == null) return null;
    final end = now ?? DateTime.now();
    final v = [Variable.withDateTime(s.openedAt), Variable.withDateTime(end)];
    const range = 'at >= ?1 AND at <= ?2';
    final cash = await _sum(
        "SELECT coalesce(SUM(cash_centimes), 0) AS v FROM sales WHERE $range AND device_id = 'local'",
        v, {db.sales});
    final pay = await _sum(
        "SELECT coalesce(SUM(amount_centimes), 0) AS v FROM customer_payments WHERE $range AND device_id = 'local'",
        v, {db.customerPayments});
    final inc = await _sum(
        "SELECT coalesce(SUM(amount_centimes), 0) AS v FROM cash_entries WHERE $range AND kind = 'income' AND device_id = 'local'",
        v, {db.cashEntries});
    final exp = await _sum(
        "SELECT coalesce(SUM(amount_centimes), 0) AS v FROM cash_entries WHERE $range AND kind = 'expense' AND device_id = 'local'",
        v, {db.cashEntries});
    // A return on a debt invoice first lowers the debt; only the rest is
    // given back in cash.
    final refunds = await _sum(
        'SELECT coalesce(SUM(MAX(0, r.total_centimes - MAX(0, s.debt_centimes - '
        '  coalesce((SELECT SUM(r2.total_centimes) FROM sale_returns r2 '
        '   WHERE r2.sale_id = s.id AND (r2.at < r.at OR (r2.at = r.at AND r2.id < r.id))), 0)))), 0) AS v '
        'FROM sale_returns r JOIN sales s ON s.id = r.sale_id '
        "WHERE r.at >= ?1 AND r.at <= ?2 AND r.device_id = 'local'",
        v, {db.saleReturns, db.sales});
    return DrawerStatus(
        session: s,
        cashSalesCentimes: cash,
        paymentsCentimes: pay,
        incomesCentimes: inc,
        expensesCentimes: exp,
        refundsCentimes: refunds);
  }

  /// Closes the drawer with the counted cash; returns the difference
  /// (counted − expected).
  Future<int> close(int countedCentimes, {DateTime? at}) async {
    db.access.require(Perm.openDrawer);
    final when = at ?? DateTime.now();
    final st = await status(now: when);
    if (st == null) throw CashDrawerStateException('not_open');
    await db.audit('drawer.close', entity: 'drawer', entityId: st.session.id,
        after: {'expected': st.expectedCentimes, 'counted': countedCentimes});
    await (db.update(db.cashSessions)..where((x) => x.id.equals(st.session.id))).write(
        CashSessionsCompanion(
            closedAt: Value(when),
            expectedCentimes: Value(st.expectedCentimes),
            countedCentimes: Value(countedCentimes),
            updatedAt: Value(when)));
    return countedCentimes - st.expectedCentimes;
  }

  Future<List<CashSession>> closedSessions({int limit = 30}) => (db.select(db.cashSessions)
        ..where((s) => s.closedAt.isNotNull())
        ..orderBy([(s) => OrderingTerm.desc(s.closedAt)])
        ..limit(limit))
      .get();

  /// Records an expense or other income.
  Future<String> addEntry({
    required String kind,
    required String category,
    required int amountCentimes,
    String? note,
    DateTime? at,
  }) async {
    if (kind != expense && kind != income) throw ArgumentError.value(kind, 'kind');
    db.access.require(Perm.openDrawer);
    if (amountCentimes <= 0) throw ArgumentError.value(amountCentimes, 'amount');
    if (category.trim().isEmpty) throw ArgumentError.value(category, 'category');
    final id = await db.transaction(() async {
      final eid = newId();
      final s = await openSession();
      await db.into(db.cashEntries).insert(CashEntriesCompanion.insert(
          id: Value(eid),
          at: Value(at ?? DateTime.now()),
          kind: kind,
          category: category.trim(),
          amountCentimes: amountCentimes,
          note: Value((note ?? '').trim().isEmpty ? null : note!.trim()),
          sessionId: Value(s?.id)));
      await onEntryInTransaction?.call(eid);
      return eid;
    });
    onCommitted?.call();
    return id;
  }

  Future<List<CashEntry>> entries(DateTime from, DateTime to) => (db.select(db.cashEntries)
        ..where((e) => e.at.isBiggerOrEqualValue(from) & e.at.isSmallerThanValue(to))
        ..orderBy([(e) => OrderingTerm.desc(e.at)]))
      .get();

  /// Categories already used (most used first), to pick from.
  Future<List<String>> categories(String kind) async {
    final rows = await db.customSelect(
        'SELECT category AS c FROM cash_entries WHERE kind = ?1 GROUP BY category ORDER BY count(*) DESC',
        variables: [Variable.withString(kind)],
        readsFrom: {db.cashEntries}).get();
    return [for (final r in rows) r.read<String>('c')];
  }

  /// Totals of [from, to) for every device whose data is here (on the
  /// computer: the whole shop).
  Future<PeriodReport> report(DateTime from, DateTime to) async {
    db.access.require(Perm.viewReports);
    final v = [Variable.withDateTime(from), Variable.withDateTime(to)];
    final row = await db.customSelect(
        'SELECT count(*) AS n, coalesce(SUM(total_centimes), 0) AS t, '
        'coalesce(SUM(cash_centimes), 0) AS c, coalesce(SUM(card_centimes), 0) AS k, '
        'coalesce(SUM(debt_centimes), 0) AS d FROM sales '
        'WHERE at >= ?1 AND at < ?2',
        variables: v,
        readsFrom: {db.sales}).getSingle();
    final soldProfit = await _sum(
        'SELECT coalesce(SUM((l.unit_price_centimes - l.unit_cost_centimes) * l.qty), 0) AS v '
        'FROM sale_lines l JOIN sales s ON s.id = l.sale_id WHERE s.at >= ?1 AND s.at < ?2',
        v, {db.saleLines, db.sales});
    final returns = await _sum(
        'SELECT coalesce(SUM(total_centimes), 0) AS v FROM sale_returns WHERE at >= ?1 AND at < ?2',
        v, {db.saleReturns});
    // Profit lost on what came back: its price minus its cost on the invoice.
    final returnedProfit = await _sum(
        'SELECT coalesce(SUM((rl.unit_price_centimes - coalesce((SELECT MAX(l.unit_cost_centimes) '
        '  FROM sale_lines l WHERE l.sale_id = r.sale_id AND l.product_id = rl.product_id), 0)) * rl.qty), 0) AS v '
        'FROM sale_return_lines rl JOIN sale_returns r ON r.id = rl.return_id '
        'WHERE r.at >= ?1 AND r.at < ?2',
        v, {db.saleReturnLines, db.saleReturns, db.saleLines});
    Future<int> entry(String kind) => _sum(
        'SELECT coalesce(SUM(amount_centimes), 0) AS v FROM cash_entries '
        'WHERE at >= ?1 AND at < ?2 AND kind = ?3',
        [...v, Variable.withString(kind)], {db.cashEntries});
    final pay = await _sum(
        'SELECT coalesce(SUM(amount_centimes), 0) AS v FROM customer_payments WHERE at >= ?1 AND at < ?2',
        v, {db.customerPayments});
    return PeriodReport(
      from: from,
      to: to,
      salesCount: row.read<int>('n'),
      salesCentimes: row.read<int>('t'),
      cashCentimes: row.read<int>('c'),
      cardCentimes: row.read<int>('k'),
      debtCentimes: row.read<int>('d'),
      returnsCentimes: returns,
      grossProfitCentimes: soldProfit - returnedProfit,
      expensesCentimes: await entry(expense),
      incomesCentimes: await entry(income),
      paymentsCentimes: pay,
    );
  }

  /// Best sellers ([desc]) or slowest movers of [from, to), net of returns.
  Future<List<(String productId, String name, int qty, int amountCentimes)>> topProducts(
      DateTime from, DateTime to,
      {int limit = 10, bool desc = true}) async {
    final rows = await db.customSelect(
        'SELECT p.id AS id, p.name_ar AS name, '
        ' coalesce((SELECT SUM(l.qty) FROM sale_lines l JOIN sales s ON s.id = l.sale_id '
        '   WHERE l.product_id = p.id AND s.at >= ?1 AND s.at < ?2), 0) - '
        ' coalesce((SELECT SUM(rl.qty) FROM sale_return_lines rl JOIN sale_returns r ON r.id = rl.return_id '
        '   WHERE rl.product_id = p.id AND r.at >= ?1 AND r.at < ?2), 0) AS q, '
        ' coalesce((SELECT SUM(l.qty * l.unit_price_centimes) FROM sale_lines l JOIN sales s ON s.id = l.sale_id '
        '   WHERE l.product_id = p.id AND s.at >= ?1 AND s.at < ?2), 0) AS a '
        'FROM products p WHERE p.archived = 0 '
        'ORDER BY q ${desc ? 'DESC' : 'ASC'}, name LIMIT ?3',
        variables: [Variable.withDateTime(from), Variable.withDateTime(to), Variable.withInt(limit)],
        readsFrom: {db.products, db.saleLines, db.sales, db.saleReturnLines, db.saleReturns}).get();
    return [
      for (final r in rows)
        (r.read<String>('id'), r.read<String>('name'), r.read<int>('q'), r.read<int>('a')),
    ];
  }

  /// Stock value at cost (last purchase cost, else the highest supplier
  /// cost) of the goods on hand.
  Future<int> stockValueCentimes() => _sum(
      'SELECT coalesce(SUM(st.q * coalesce(p.last_purchase_cost_centimes, '
      '  (SELECT MAX(sp.unit_cost_centimes) FROM supplier_prices sp WHERE sp.product_id = p.id), 0)), 0) AS v '
      'FROM (SELECT product_id AS pid, SUM(qty) AS q FROM stock_movements GROUP BY product_id '
      '      HAVING SUM(qty) > 0) st JOIN products p ON p.id = st.pid',
      const [], {db.stockMovements, db.products, db.supplierPrices});
}

/// Who may do what. Checked inside the services (not only by hiding
/// buttons): a screen, a shortcut or a future feature calling a service
/// gets the same answer.
library;

/// Everything a shop owner can allow or refuse to a user.
enum Perm {
  /// Sell (open the cashier).
  sell,

  /// See purchase prices and costs.
  viewCost,

  /// See profits.
  viewProfit,

  /// See expenses and the cash drawer.
  viewExpenses,

  /// Change a sale price at the cashier, or product prices.
  editPrices,

  /// Give a discount.
  discount,

  /// Sell below the purchase price.
  sellBelowCost,

  /// Sell on credit (customer debt).
  debtSale,

  /// Take back products.
  returns,

  /// Cancel a whole invoice.
  cancelInvoices,

  /// Change an invoice already saved (cancel and sell again).
  editInvoices,

  /// Open / close the cash drawer, cash in and out.
  openDrawer,

  /// Stock in/out and physical counts.
  manageStock,

  /// Sell more than the stock (negative stock).
  negativeStock,

  /// Add, change, archive, delete products and suppliers.
  manageProducts,

  /// Purchase invoices.
  purchases,

  /// Customers and their payments.
  manageCustomers,

  /// Dashboard and reports.
  viewReports,

  /// Backups and restore.
  backupRestore,

  /// Users, permissions, audit log.
  manageUsers,

  /// Link and unlink phones / computers.
  manageDevices,

  /// App settings (appearance, cashier layout, shortcuts, paper).
  settings,
}

/// Kinds of accounts, each with its default permissions (changeable).
enum Role { owner, manager, cashier, stock, accountant }

Set<Perm> defaultPerms(Role r) => switch (r) {
      Role.owner => Perm.values.toSet(),
      Role.manager => Perm.values.toSet()..remove(Perm.manageUsers),
      Role.cashier => {Perm.sell, Perm.debtSale, Perm.discount, Perm.returns, Perm.openDrawer, Perm.manageCustomers},
      Role.stock => {Perm.manageStock, Perm.manageProducts, Perm.purchases, Perm.viewCost},
      Role.accountant => {
          Perm.viewCost,
          Perm.viewProfit,
          Perm.viewExpenses,
          Perm.viewReports,
          Perm.manageCustomers,
          Perm.openDrawer,
        },
    };

/// Refused because the signed-in user lacks [perm].
class PermissionDenied implements Exception {
  const PermissionDenied(this.perm);
  final Perm perm;
  @override
  String toString() => 'PermissionDenied(${perm.name})';
}

/// What the current session may do.
abstract class Access {
  const Access();
  bool can(Perm p);
  String? get userId;
  String? get userName;

  /// Throws [PermissionDenied] when [p] is not allowed.
  void require(Perm p) {
    if (!can(p)) throw PermissionDenied(p);
  }
}

/// No accounts created yet (a single-person shop, or before the owner sets
/// them up): everything is allowed, like earlier releases.
class OpenAccess extends Access {
  const OpenAccess();
  @override
  bool can(Perm p) => true;
  @override
  String? get userId => null;
  @override
  String? get userName => null;
}

/// Accounts exist and nobody is signed in: nothing is allowed.
class LockedAccess extends Access {
  const LockedAccess();
  @override
  bool can(Perm p) => false;
  @override
  String? get userId => null;
  @override
  String? get userName => null;
}

/// A signed-in user.
class UserAccess extends Access {
  const UserAccess(this.userId, this.userName, this.perms, {this.role});
  @override
  final String userId;
  @override
  final String userName;
  final Set<Perm> perms;
  final Role? role;
  @override
  bool can(Perm p) => perms.contains(p);
}

String encodePerms(Set<Perm> p) => [for (final x in Perm.values) if (p.contains(x)) x.name].join(',');

Set<Perm> decodePerms(String s) => {
      for (final n in s.split(','))
        if (Perm.values.any((p) => p.name == n)) Perm.values.byName(n),
    };

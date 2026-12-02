import 'package:flutter/widgets.dart';

import '../data/database.dart';
import '../services/cash_service.dart';
import '../services/auth_service.dart';
import '../services/backup_service.dart';
import '../services/catalog_service.dart';
import '../services/customer_service.dart';
import '../services/inventory_service.dart';
import '../services/modules_service.dart';
import '../services/purchase_service.dart';
import '../services/sale_service.dart';
import '../sync/sync_client.dart';
import '../sync/sync_server.dart';
import '../sync/sync_store.dart';
import 'prefs.dart';

/// The app's services, shared by every screen.
class Services {
  Services(this.db, {this.hub, this.client})
      : purchases = PurchaseService(db),
        sync = SyncStore(db) {
    // On a linked phone every product or stock change is queued for the
    // shop computer in the same transaction, then sent right away (and
    // again automatically until the computer confirms it).
    catalog = CatalogService(db,
        onProductChanged: sync.enqueueProductIfLinked, onCommitted: client?.kick);
    sales = SaleService(db,
        onSaleInTransaction: sync.enqueueIfLinked,
        onReturnInTransaction: sync.enqueueReturnIfLinked,
        onCommitted: client?.kick,
        moduleActive: (m) => modules.isActive(m));
    inventory = InventoryService(db,
        onStockOp: sync.enqueueStockOpIfLinked, onCommitted: client?.kick);
    customers = CustomerService(db,
        onPaymentInTransaction: sync.enqueuePaymentIfLinked, onCommitted: client?.kick);
    cash = CashService(db,
        onEntryInTransaction: sync.enqueueCashEntryIfLinked, onCommitted: client?.kick);
  }

  final AppDatabase db;
  late final BackupService backup = BackupService(db);

  /// Accounts, signing in, permissions of the session.
  late final AuthService auth = AuthService(db);

  /// Cashier layout, shortcuts, home tiles, receipt paper of this device.
  late final UiPrefs ui = UiPrefs(db);

  /// Optional modules (« الوحدات الإضافية ») of this company.
  late final ModulesService modules = ModulesService(db);
  late final CatalogService catalog;
  final PurchaseService purchases;
  late final SaleService sales;
  late final InventoryService inventory;
  late final CustomerService customers;
  late final CashService cash;
  final SyncStore sync;

  /// Shop computer (Windows): receives phones on the Wi-Fi network.
  final SyncServer? hub;

  /// Phone (Android): linked to the shop computer.
  final SyncClient? client;

  /// On a linked phone, suppliers, supplier prices and purchases are
  /// managed on the shop computer. Products (add, edit, archive, barcode)
  /// and stock (in/out, physical count) can be changed on the phone: they
  /// are sent to the computer automatically.
  bool get catalogLocked => client?.status.value.linked ?? false;

  /// Linked phone: product and stock changes go to the shop computer.
  bool get sendsChangesToComputer => client?.status.value.linked ?? false;
}

class ServicesScope extends InheritedWidget {
  const ServicesScope({super.key, required this.services, required super.child});
  final Services services;

  static Services of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ServicesScope>()!.services;

  @override
  bool updateShouldNotify(ServicesScope oldWidget) =>
      services != oldWidget.services;
}

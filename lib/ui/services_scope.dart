import 'package:flutter/widgets.dart';

import '../data/database.dart';
import '../services/catalog_service.dart';
import '../services/inventory_service.dart';
import '../services/purchase_service.dart';
import '../services/sale_service.dart';
import '../sync/sync_client.dart';
import '../sync/sync_server.dart';
import '../sync/sync_store.dart';

/// The app's services, shared by every screen.
class Services {
  Services(this.db, {this.hub, this.client})
      : catalog = CatalogService(db),
        purchases = PurchaseService(db),
        sync = SyncStore(db) {
    sales = SaleService(db, onSaleInTransaction: sync.enqueueIfLinked);
    inventory = InventoryService(db, onOp: sync.enqueueOpIfLinked);
  }

  final AppDatabase db;
  final CatalogService catalog;
  final PurchaseService purchases;
  late final SaleService sales;

  /// Stock in/out, archive, product names and barcodes, physical counts:
  /// on a linked phone each change is queued for the computer.
  late final InventoryService inventory;
  final SyncStore sync;

  /// Shop computer (Windows): receives phones on the Wi-Fi network.
  final SyncServer? hub;

  /// Phone (Android): linked to the shop computer.
  final SyncClient? client;

  /// On a linked phone, prices, suppliers and purchases are managed on the
  /// shop computer. New products, names, barcodes, archiving, units in/out
  /// and counts are allowed: they reach the computer by themselves.
  bool get catalogLocked => client?.status.value.linked ?? false;

  /// After a change on the phone: send it now (it stays queued if the
  /// computer can't be reached).
  void changed() => client?.kick();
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

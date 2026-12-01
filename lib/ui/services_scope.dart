import 'package:flutter/widgets.dart';

import '../data/database.dart';
import '../services/catalog_service.dart';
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
  }

  final AppDatabase db;
  final CatalogService catalog;
  final PurchaseService purchases;
  late final SaleService sales;
  final SyncStore sync;

  /// Shop computer (Windows): receives phones on the Wi-Fi network.
  final SyncServer? hub;

  /// Phone (Android): linked to the shop computer.
  final SyncClient? client;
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

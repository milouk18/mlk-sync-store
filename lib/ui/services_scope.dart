import 'package:flutter/widgets.dart';

import '../data/database.dart';
import '../services/catalog_service.dart';
import '../services/purchase_service.dart';
import '../services/sale_service.dart';

/// The app's services, shared by every screen.
class Services {
  Services(this.db)
      : catalog = CatalogService(db),
        purchases = PurchaseService(db),
        sales = SaleService(db);

  final AppDatabase db;
  final CatalogService catalog;
  final PurchaseService purchases;
  final SaleService sales;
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

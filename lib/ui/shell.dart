import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import 'inventory/inventory_page.dart';
import 'locale_controller.dart';
import 'products/product_list_page.dart';
import 'purchases/purchase_page.dart';
import 'sales/invoices_page.dart';
import 'sales/sale_page.dart';
import 'services_scope.dart';
import 'suppliers/supplier_page.dart';
import 'sync/link_hub_page.dart';
import 'sync/link_phone_page.dart';
import 'theme.dart';

/// App logo: a storefront wrapped by the two sync arrows.
class MlkLogo extends StatelessWidget {
  const MlkLogo({super.key, this.size = 36});
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _LogoPainter());
}

class _LogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 112;
    canvas.scale(s);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(0, 0, 112, 112), const Radius.circular(28)),
      Paint()..color = Brand.primary,
    );
    final white = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..strokeJoin = StrokeJoin.round;
    final roof = Path()
      ..moveTo(30, 44)
      ..lineTo(36, 32)
      ..lineTo(76, 32)
      ..lineTo(82, 44);
    final awning = Path()..moveTo(30, 44);
    for (var i = 0; i < 4; i++) {
      awning.relativeQuadraticBezierTo(6.5, 8, 13, 0);
    }
    final walls = Path()
      ..moveTo(35, 52)
      ..lineTo(35, 78)
      ..lineTo(77, 78)
      ..lineTo(77, 52);
    canvas
      ..drawPath(roof, white)
      ..drawPath(awning, white)
      ..drawPath(walls, white)
      ..drawRRect(
        RRect.fromRectAndRadius(
            const Rect.fromLTWH(49, 60, 14, 18), const Radius.circular(2)),
        Paint()..color = Brand.accent,
      );
  }

  @override
  bool shouldRepaint(_LogoPainter oldDelegate) => false;
}

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.locale});
  final LocaleController locale;

  @override
  State<AppShell> createState() => _AppShellState();
}

/// Stable key of each place in the app. The highlighted tab and the page
/// shown are both derived from the same key, never from a list position
/// (the list changes with the screen width).
enum Dest { sale, products, inventory, purchases, suppliers, invoices, link }

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  Dest current = Dest.sale;

  /// Keeps the sale screen (and its open cart) when the layout switches
  /// between side rail and bottom bar.
  final _saleKey = GlobalKey(debugLabel: 'sale');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back on the phone (Wi-Fi may be back): send waiting invoices now.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) ServicesScope.of(context).client?.kick();
  }

  /// Narrow screen: the inventory opens from the top bar.
  void _openInventory() => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (c) => Scaffold(
          appBar: AppBar(title: Text(AppLocalizations.of(c)['navInventory'])),
          body: const InventoryPage())));

  /// Phone, narrow screen: the link screen opens from the top bar.
  void _openLink() => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (c) => Scaffold(
          appBar: AppBar(title: Text(AppLocalizations.of(c)['navLinkPhone'])),
          body: const LinkPhonePage())));

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final services = ServicesScope.of(context);
    final hub = services.hub, client = services.client;
    final all = <(Dest, IconData, String)>[
      (Dest.sale, Icons.point_of_sale, t.navSale),
      (Dest.products, Icons.inventory_2_outlined, t.navProducts),
      (Dest.inventory, Icons.fact_check_outlined, t['navInventory']),
      (Dest.purchases, Icons.receipt_long_outlined, t.navPurchases),
      (Dest.suppliers, Icons.local_shipping_outlined, t.navSuppliers),
      (Dest.invoices, Icons.history, t['navInvoices']),
      if (hub != null) (Dest.link, Icons.phonelink_ring, t['navLinkHub']),
      if (client != null) (Dest.link, Icons.phonelink, t['navLinkPhone']),
    ];
    // A linked phone sells; purchases are entered on the shop computer so
    // the stock stays right on both.
    final purchases = client == null
        ? const PurchasePage()
        : ValueListenableBuilder(
            valueListenable: client.status,
            builder: (context, s, _) => s.linked
                ? Center(
                    child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(t['onlyOnComputer'], textAlign: TextAlign.center)))
                : const PurchasePage());
    // The sale screen stays alive so an open sale survives tab changes;
    // the other screens are rebuilt (fresh data) each time they are shown.
    Widget pageFor(Dest shown) {
      final onSale = shown == Dest.sale;
      return Stack(fit: StackFit.expand, children: [
        Offstage(
          offstage: !onSale,
          child: TickerMode(
              enabled: onSale, child: KeyedSubtree(key: _saleKey, child: const SalePage())),
        ),
        if (!onSale)
          switch (shown) {
            Dest.products => const ProductListPage(),
            Dest.inventory => const InventoryPage(),
            Dest.purchases => purchases,
            Dest.suppliers => const SupplierPage(),
            Dest.invoices => const InvoicesPage(),
            Dest.link => hub != null ? const LinkHubPage() : const LinkPhonePage(),
            Dest.sale => const SizedBox.shrink(),
          },
      ]);
    }
    final langButton = TextButton(
      onPressed: widget.locale.toggle,
      child: Text(t.switchLanguage),
    );

    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 840;
      // On a phone's bottom bar the link screen and the inventory live in
      // the top bar (a bottom bar holds five places at most).
      final items = wide
          ? all
          : all
              .where((i) =>
                  i.$1 != Dest.inventory && (client == null || i.$1 != Dest.link))
              .toList();
      // The current place is not in this layout (the link screen when the
      // window gets narrow): show «البيع» and highlight it, and stay there.
      if (!items.any((i) => i.$1 == current)) current = Dest.sale;
      final index = items.indexWhere((i) => i.$1 == current);
      final page = pageFor(current);
      void go(int i) => setState(() => current = items[i].$1);
      if (wide) {
        return Scaffold(
          body: Row(children: [
            NavigationRail(
              extended: c.maxWidth >= 1100,
              minExtendedWidth: 220,
              backgroundColor: Brand.ink,
              indicatorColor: Brand.primary,
              selectedIndex: index,
              onDestinationSelected: go,
              selectedIconTheme: const IconThemeData(color: Colors.white),
              unselectedIconTheme:
                  const IconThemeData(color: Brand.sidebarText),
              selectedLabelTextStyle: Theme.of(context)
                  .textTheme
                  .labelLarge
                  ?.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
              unselectedLabelTextStyle: Theme.of(context)
                  .textTheme
                  .labelLarge
                  ?.copyWith(color: Brand.sidebarText),
              leading: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const MlkLogo(),
                  if (c.maxWidth >= 1100) ...[
                    const SizedBox(width: 10),
                    Text(t.appTitle,
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 16)),
                  ],
                ]),
              ),
              trailing: Padding(
                padding: const EdgeInsets.only(top: 24),
                child: c.maxWidth >= 1100
                    ? TextButton.icon(
                        onPressed: widget.locale.toggle,
                        icon: const Icon(Icons.translate,
                            color: Brand.sidebarText),
                        label: Text(t.switchLanguage,
                            style: const TextStyle(color: Brand.sidebarText)),
                      )
                    : IconButton(
                        tooltip: t.switchLanguage,
                        onPressed: widget.locale.toggle,
                        icon: const Icon(Icons.translate,
                            color: Brand.sidebarText),
                      ),
              ),
              destinations: [
                for (final it in items)
                  NavigationRailDestination(
                      icon: Icon(it.$2), label: Text(it.$3)),
              ],
            ),
            Expanded(child: page),
          ]),
        );
      }
      return Scaffold(
        appBar: AppBar(
          titleSpacing: 12,
          title: Row(children: [
            const MlkLogo(size: 30),
            const SizedBox(width: 10),
            Flexible(
              child: Text(t.appTitle,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ]),
          actions: [
            IconButton(
                key: const Key('openInventory'),
                tooltip: t['navInventory'],
                onPressed: _openInventory,
                icon: const Icon(Icons.fact_check_outlined)),
            if (client != null)
              ValueListenableBuilder(
                valueListenable: client.status,
                builder: (context, s, _) => s.linked
                    ? SyncStatusChip(client: client, onTap: _openLink)
                    : IconButton(
                        tooltip: t['navLinkPhone'],
                        onPressed: _openLink,
                        icon: const Icon(Icons.phonelink)),
              ),
            langButton,
          ],
        ),
        body: page,
        bottomNavigationBar: NavigationBar(
          selectedIndex: index,
          onDestinationSelected: go,
          destinations: [
            for (final it in items)
              NavigationDestination(icon: Icon(it.$2), label: it.$3),
          ],
        ),
      );
    });
  }
}

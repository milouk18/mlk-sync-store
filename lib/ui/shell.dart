import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import 'locale_controller.dart';
import 'products/product_list_page.dart';
import 'purchases/purchase_page.dart';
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

class _AppShellState extends State<AppShell> {
  int index = 0;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final services = ServicesScope.of(context);
    final hub = services.hub, client = services.client;
    final items = <(IconData, String)>[
      (Icons.point_of_sale, t.navSale),
      (Icons.inventory_2_outlined, t.navProducts),
      (Icons.receipt_long_outlined, t.navPurchases),
      (Icons.local_shipping_outlined, t.navSuppliers),
      if (hub != null) (Icons.phonelink_ring, t['navLinkHub']),
      if (client != null) (Icons.phonelink, t['navLinkPhone']),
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
    final page = Stack(fit: StackFit.expand, children: [
      Offstage(
        offstage: index != 0,
        child: TickerMode(enabled: index == 0, child: const SalePage()),
      ),
      if (index != 0)
        switch (index) {
          1 => const ProductListPage(),
          2 => purchases,
          3 => const SupplierPage(),
          _ => hub != null ? const LinkHubPage() : const LinkPhonePage(),
        },
    ]);
    final langButton = TextButton(
      onPressed: widget.locale.toggle,
      child: Text(t.switchLanguage),
    );

    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth >= 840) {
        return Scaffold(
          body: Row(children: [
            NavigationRail(
              extended: c.maxWidth >= 1100,
              minExtendedWidth: 220,
              backgroundColor: Brand.ink,
              indicatorColor: Brand.primary,
              selectedIndex: index,
              onDestinationSelected: (i) => setState(() => index = i),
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
                      icon: Icon(it.$1), label: Text(it.$2)),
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
            if (client != null)
              SyncStatusChip(
                  client: client, onTap: () => setState(() => index = items.length - 1)),
            langButton,
          ],
        ),
        body: page,
        bottomNavigationBar: NavigationBar(
          selectedIndex: index,
          onDestinationSelected: (i) => setState(() => index = i),
          destinations: [
            for (final it in items)
              NavigationDestination(icon: Icon(it.$1), label: it.$2),
          ],
        ),
      );
    });
  }
}

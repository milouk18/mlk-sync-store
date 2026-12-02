import 'package:flutter/material.dart';

import '../common.dart';
import '../design/design.dart';
import '../prefs.dart';
import '../services_scope.dart';
import '../shell.dart';
import '../theme.dart';

/// Icon, name and color of each place of the app (home tiles, settings).
({IconData icon, String label, ActionTone tone}) homeTileInfo(BuildContext context, String id) {
  final t = context.t;
  final services = ServicesScope.of(context);
  return switch (id) {
    'sale' => (icon: Icons.point_of_sale, label: t.navSale, tone: ActionTone.confirm),
    'dashboard' => (icon: Icons.dashboard_outlined, label: t['navDashboard'], tone: ActionTone.normal),
    'products' => (icon: Icons.inventory_2_outlined, label: t.navProducts, tone: ActionTone.normal),
    'inventory' => (icon: Icons.fact_check_outlined, label: t['navInventory'], tone: ActionTone.normal),
    'customers' => (icon: Icons.people_alt_outlined, label: t['navCustomers'], tone: ActionTone.normal),
    'cash' => (icon: Icons.account_balance_wallet_outlined, label: t['navCash'], tone: ActionTone.normal),
    'purchases' => (icon: Icons.receipt_long_outlined, label: t.navPurchases, tone: ActionTone.normal),
    'suppliers' => (icon: Icons.local_shipping_outlined, label: t.navSuppliers, tone: ActionTone.normal),
    'invoices' => (icon: Icons.history, label: t['navInvoices'], tone: ActionTone.normal),
    'link' => (
        icon: services.hub != null ? Icons.phonelink_ring : Icons.phonelink,
        label: services.hub != null ? t['navLinkHub'] : t['navLinkPhone'],
        tone: ActionTone.normal
      ),
    _ => (icon: Icons.settings_outlined, label: t['navSettings'], tone: ActionTone.neutral),
  };
}

Dest destOfTile(String id) => Dest.values.firstWhere((d) => d.name == id, orElse: () => Dest.settings);

/// The home screen: one big square per place of the app, in the order the
/// owner chose (Settings → Home screen), hidden ones left out.
class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.onOpen});
  final void Function(Dest) onOpen;

  @override
  Widget build(BuildContext context) {
    final services = ServicesScope.of(context);
    final ui = services.ui;
    final hasLink = services.hub != null || services.client != null;
    return ValueListenableBuilder<HomeLayout>(
      valueListenable: ui.home,
      builder: (context, layout, _) {
        final ids = [
          for (final id in layout.visible)
            if ((id != 'link' || hasLink) && canOpen(services.db.access, destOfTile(id))) id
        ];
        return LayoutBuilder(builder: (context, c) {
          // Phones: two or three big squares per row; computers: as many
          // as fit at the chosen size.
          final narrow = c.maxWidth < 600;
          final ext = narrow
              ? ((c.maxWidth - 2 * Gap.l - 2 * Gap.m) / 3).clamp(96.0, 150.0)
              : layout.tileSize.extent * 1.35;
          return ListView(padding: const EdgeInsets.all(Gap.l), children: [
            Row(children: [
              const MlkLogo(size: 44),
              const SizedBox(width: Gap.m),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(context.t.appTitle, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                  Text(context.t['synced'], style: TextStyle(color: Brand.muted)),
                ]),
              ),
            ]),
            const SizedBox(height: Gap.xl),
            Wrap(spacing: Gap.m, runSpacing: Gap.m, children: [
              for (final id in ids)
                Builder(builder: (context) {
                  final info = homeTileInfo(context, id);
                  return ActionTile(
                    key: Key('home-$id'),
                    icon: info.icon,
                    label: info.label,
                    tone: info.tone,
                    extent: ext,
                    onPressed: () => onOpen(destOfTile(id)),
                  );
                }),
            ]),
          ]);
        });
      },
    );
  }
}

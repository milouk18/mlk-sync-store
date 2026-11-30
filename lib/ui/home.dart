import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/i18n.dart';
import 'dashboard_page.dart';
import 'pos_page.dart';
import 'products_page.dart';
import 'settings_page.dart';
import 'suppliers_page.dart';
import 'widgets.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int index = 0;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final items = <(IconData, IconData, String)>[
      (Icons.dashboard_outlined, Icons.dashboard, tr('dashboard')),
      (Icons.point_of_sale_outlined, Icons.point_of_sale, tr('pos')),
      (Icons.inventory_2_outlined, Icons.inventory_2, tr('products')),
      (Icons.local_shipping_outlined, Icons.local_shipping, tr('suppliers')),
      (Icons.settings_outlined, Icons.settings, tr('settings')),
    ];
    final Widget page = switch (index) {
      0 => const DashboardPage(),
      1 => const PosPage(),
      2 => const ProductsPage(),
      3 => const SuppliersPage(),
      _ => const SettingsPage(),
    };
    final body = AppBackground(child: SafeArea(child: page));

    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 800;
      if (wide) {
        final extended = c.maxWidth >= 1150;
        return Scaffold(
          body: Row(
            children: [
              NavigationRail(
                extended: extended,
                selectedIndex: index,
                onDestinationSelected: (i) => setState(() => index = i),
                leading: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const MlkLogo(),
                      if (extended) ...[
                        const SizedBox(width: 10),
                        Text(state.storeName,
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 16)),
                      ],
                    ],
                  ),
                ),
                destinations: [
                  for (final it in items)
                    NavigationRailDestination(
                      icon: Icon(it.$1),
                      selectedIcon: Icon(it.$2),
                      label: Text(it.$3),
                    ),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: body),
            ],
          ),
        );
      }
      return Scaffold(
        appBar: AppBar(
          title: Row(children: [
            const MlkLogo(size: 32),
            const SizedBox(width: 10),
            Flexible(child: Text(state.storeName, overflow: TextOverflow.ellipsis)),
          ]),
        ),
        body: body,
        bottomNavigationBar: NavigationBar(
          selectedIndex: index,
          onDestinationSelected: (i) => setState(() => index = i),
          destinations: [
            for (final it in items)
              NavigationDestination(
                icon: Icon(it.$1),
                selectedIcon: Icon(it.$2),
                label: it.$3,
              ),
          ],
        ),
      );
    });
  }
}

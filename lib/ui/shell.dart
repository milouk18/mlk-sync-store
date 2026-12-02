import 'package:flutter/material.dart';

import '../domain/modules.dart';
import '../domain/permissions.dart';
import '../l10n/app_localizations.dart';
import 'appearance.dart';
import 'common.dart';
import 'cash/cash_page.dart';
import 'customers/customers_page.dart';
import 'dashboard/dashboard_page.dart';
import 'desktop/desktop_chrome.dart';
import 'home/home_page.dart';
import 'inventory/inventory_page.dart';
import 'locale_controller.dart';
import 'modules/modules_page.dart';
import 'products/product_list_page.dart';
import 'purchases/purchase_page.dart';
import 'sales/invoices_page.dart';
import 'sales/sale_page.dart';
import 'services_scope.dart';
import 'settings/settings_page.dart';
import 'settings/shortcuts_page.dart';
import 'suppliers/supplier_page.dart';
import 'sync/link_hub_page.dart';
import 'sync/link_phone_page.dart';
import 'theme.dart';
import 'window_mode.dart';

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
  const AppShell({super.key, required this.locale, this.appearance});
  final LocaleController locale;

  /// The app's look (null in some tests: the default one).
  final AppearanceController? appearance;

  @override
  State<AppShell> createState() => _AppShellState();
}

/// Stable key of each place in the app. The highlighted tab and the page
/// shown are both derived from the same key, never from a list position
/// (the list changes with the screen width).
enum Dest { sale, home, dashboard, products, inventory, customers, cash, purchases, suppliers, invoices, link, settings, modules }

/// Permission needed to open a place (null: everyone signed in). The
/// services check the same permissions again for every operation.
Perm? destPerm(Dest d) => switch (d) {
      Dest.sale => Perm.sell,
      Dest.dashboard => Perm.viewReports,
      Dest.products || Dest.suppliers => Perm.manageProducts,
      Dest.inventory => Perm.manageStock,
      Dest.customers => Perm.manageCustomers,
      Dest.cash => Perm.openDrawer,
      Dest.purchases => Perm.purchases,
      Dest.link => Perm.manageDevices,
      Dest.modules => Perm.settings,
      Dest.home || Dest.invoices || Dest.settings => null,
    };

bool canOpen(Access a, Dest d) {
  final p = destPerm(d);
  return p == null || a.can(p);
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  Dest current = Dest.sale;

  /// Desktop: pages open in tabs (the cashier is always reachable from the
  /// side bar and the toolbar, it is not a tab).
  final List<Dest> _tabs = [];
  late final AppearanceController appearance = widget.appearance ?? AppearanceController();

  Widget get _settings => SettingsPage(appearance: appearance, locale: widget.locale);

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
    _fullScreen?.removeListener(_onFullScreen);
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

  /// Narrow screen: dashboard, customers and cash open from the «more» menu.
  void _openPage(String title, Widget page) => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (c) => Scaffold(appBar: AppBar(title: Text(title)), body: page)));

  /// Phone, narrow screen: the link screen opens from the top bar.
  void _openLink() => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (c) => Scaffold(
          appBar: AppBar(title: Text(AppLocalizations.of(c)['navLinkPhone'])),
          body: const LinkPhonePage())));

  /// Places shown in the current side rail / bottom bar.
  Set<Dest> _inBar = const {};

  /// A home tile: a place of the bar is selected; the others (phone) open
  /// on top, with a back arrow.
  void _openFromHome(Dest d) {
    if (_inBar.contains(d)) return setState(() => current = d);
    final t = AppLocalizations.of(context);
    final services = ServicesScope.of(context);
    switch (d) {
      case Dest.dashboard:
        _openPage(t['navDashboard'], const DashboardPage());
      case Dest.customers:
        _openPage(t['navCustomers'], const CustomersPage());
      case Dest.cash:
        _openPage(t['navCash'], const CashPage());
      case Dest.inventory:
        _openInventory();
      case Dest.suppliers:
        _openPage(t.navSuppliers, const SupplierPage());
      case Dest.link:
        services.hub != null ? _openPage(t['navLinkHub'], const LinkHubPage()) : _openLink();
      case Dest.settings:
        _openPage(t['navSettings'], _settings);
      default:
        setState(() => current = d);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final fs = ServicesScope.of(context).ui.fullScreen;
    if (!identical(fs, _fullScreen)) {
      _fullScreen?.removeListener(_onFullScreen);
      _fullScreen = fs..addListener(_onFullScreen);
    }
  }

  ValueNotifier<bool>? _fullScreen;
  void _onFullScreen() {
    if (mounted) setState(() {});
    setRealFullScreen(_fullScreen?.value ?? false);
  }

  // ---- Desktop chrome (wide windows) ----

  void _go(Dest d) => setState(() => current = d);

  void _push(String title, Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (c) => Scaffold(appBar: AppBar(title: Text(title)), body: page)));

  Widget _tabStrip(List<(Dest, IconData, String)> items) {
    (IconData, String) info(Dest d) {
      final i = items.firstWhere((x) => x.$1 == d);
      return (i.$2, i.$3);
    }

    return DesktopTabs(tabs: [
      for (final d in _tabs)
        PageTab(d.name, info(d).$1, info(d).$2,
            selected: d == current,
            onSelect: () => _go(d),
            onClose: () => setState(() {
                  final at = _tabs.indexOf(d);
                  _tabs.remove(d);
                  if (current == d) {
                    current = _tabs.isEmpty ? Dest.home : _tabs[at < _tabs.length ? at : _tabs.length - 1];
                  }
                })),
    ]);
  }

  Widget _toolbar(List<(Dest, IconData, String)> items) {
    final t = AppLocalizations.of(context);
    final services = ServicesScope.of(context);
    final open = {for (final i in items) i.$1};
    ToolButton tool(Dest d, IconData icon, String label, Color color) =>
        ToolButton(d.name, icon, label, color, open.contains(d) ? () => _go(d) : null, selected: current == d);
    return DesktopToolbar(buttons: [
      if (open.contains(Dest.products)) tool(Dest.products, Icons.inventory_2, t.navProducts, FnColor.normal),
      if (open.contains(Dest.inventory)) tool(Dest.inventory, Icons.fact_check, t['navInventory'], FnColor.normal),
      if (open.contains(Dest.purchases)) tool(Dest.purchases, Icons.receipt_long, t.navPurchases, FnColor.normal),
      if (open.contains(Dest.suppliers)) tool(Dest.suppliers, Icons.local_shipping, t.navSuppliers, FnColor.normal),
      if (open.contains(Dest.sale)) tool(Dest.sale, Icons.point_of_sale, t.navSale, FnColor.sale),
      if (open.contains(Dest.invoices)) tool(Dest.invoices, Icons.history, t['navInvoices'], FnColor.normal),
      if (open.contains(Dest.customers)) tool(Dest.customers, Icons.people_alt, t['navCustomers'], FnColor.normal),
      if (open.contains(Dest.cash)) tool(Dest.cash, Icons.account_balance_wallet, t['navCash'], FnColor.hold),
      if (open.contains(Dest.dashboard)) tool(Dest.dashboard, Icons.bar_chart, t['navDashboard'], FnColor.reports),
      if (open.contains(Dest.modules)) tool(Dest.modules, Icons.extension, t['navModules'], FnColor.reports),
    ], trailing: [
      if (services.auth.current.value != null)
        ToolButton('lock', Icons.lock, t['mi_lock'], FnColor.hold, services.auth.signOut),
    ]);
  }

  List<MenuGroup> _menus(List<(Dest, IconData, String)> items) {
    final t = AppLocalizations.of(context);
    final services = ServicesScope.of(context);
    final open = {for (final i in items) i.$1};
    final mods = services.modules;
    MenuEntry dest(Dest d, IconData icon, String label, {bool divider = false}) =>
        MenuEntry(d.name, label, icon, open.contains(d) ? () => _go(d) : null, divider: divider);
    MenuEntry notYet(String key, IconData icon, String label) =>
        MenuEntry(key, '$label ${t['mi_notYet']}', icon, null);
    final look = appearance;
    final dark = look.value.mode == ThemeMode.dark;
    final groups = <MenuGroup>[
      MenuGroup('file', t['menu_file'], [
        dest(Dest.home, Icons.apps, t['navHome']),
        if (open.contains(Dest.settings)) dest(Dest.settings, Icons.backup_outlined, t['mi_backup']),
        if (services.auth.current.value != null)
          MenuEntry('lock', t['mi_lock'], Icons.lock_outline, services.auth.signOut),
        MenuEntry('closeTabs', t['mi_closeAllTabs'], Icons.tab_unselected,
            _tabs.isEmpty ? null : () => setState(() {
                  _tabs.clear();
                  current = Dest.home;
                }),
            divider: true),
        for (final (code, name) in const [('ar', 'العربية'), ('fr', 'Français'), ('en', 'English')])
          MenuEntry('lang-$code', '${t['mi_language']}: $name', Icons.translate,
              widget.locale.value.languageCode == code ? null : () => widget.locale.value = Locale(code),
              divider: code == 'ar'),
        MenuEntry('darkMode', t['mi_darkMode'], dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            () => look.update((a) => a.copyWith(mode: dark ? ThemeMode.light : ThemeMode.dark)),
            divider: true),
      ]),
      if (open.contains(Dest.products))
        MenuGroup('products', t['menu_products'], [dest(Dest.products, Icons.inventory_2_outlined, t.navProducts)]),
      if (open.contains(Dest.inventory))
        MenuGroup('stock', t['menu_stock'], [dest(Dest.inventory, Icons.fact_check_outlined, t['navInventory'])]),
      if (open.contains(Dest.purchases))
        MenuGroup('purchases', t['menu_purchases'], [dest(Dest.purchases, Icons.receipt_long_outlined, t.navPurchases)]),
      if (open.contains(Dest.modules))
        MenuGroup('warehouses', t['menu_warehouses'], [
          mods.isActive(MlkModule.multiWarehouse)
              ? MenuEntry('multiWarehouse', t['mi_multiWarehouse'], Icons.warehouse_outlined, null)
              : notYet('multiWarehouse', Icons.warehouse_outlined, t['mi_multiWarehouse']),
        ]),
      MenuGroup('sales', t['menu_sales'], [
        dest(Dest.sale, Icons.point_of_sale, t.navSale),
        dest(Dest.invoices, Icons.history, t['navInvoices']),
      ]),
      if (open.contains(Dest.suppliers))
        MenuGroup('suppliers', t['menu_suppliers'], [dest(Dest.suppliers, Icons.local_shipping_outlined, t.navSuppliers)]),
      if (open.contains(Dest.customers))
        MenuGroup('customers', t['menu_customers'], [dest(Dest.customers, Icons.people_alt_outlined, t['navCustomers'])]),
      if (open.contains(Dest.cash)) ...[
        MenuGroup('expenses', t['menu_expenses'], [dest(Dest.cash, Icons.money_off_outlined, t['navCash'])]),
        MenuGroup('treasury', t['menu_treasury'], [dest(Dest.cash, Icons.account_balance_wallet_outlined, t['navCash'])]),
      ],
      if (open.contains(Dest.dashboard))
        MenuGroup('statistics', t['menu_statistics'], [dest(Dest.dashboard, Icons.bar_chart, t['navDashboard'])]),
      if (open.contains(Dest.modules))
        MenuGroup('maintenance', t['menu_maintenance'], [notYet('repair', Icons.build_outlined, t['mi_repair'])]),
      if (open.contains(Dest.modules))
        MenuGroup('modules', t['menu_modules'], [
          dest(Dest.modules, Icons.extension_outlined, t['navModules']),
          MenuEntry('wizard', t['wizardTitle'], Icons.storefront_outlined,
              () => _push(t['wizardTitle'], const ActivityWizardPage())),
        ]),
      if (open.contains(Dest.link))
        MenuGroup('tools', t['menu_tools'], [
          dest(Dest.link, Icons.phonelink_ring, services.hub != null ? t['navLinkHub'] : t['navLinkPhone']),
        ]),
      if (open.contains(Dest.settings))
        MenuGroup('settings', t['menu_settings'], [
          dest(Dest.settings, Icons.settings_outlined, t['navSettings']),
          if (services.db.access.can(Perm.settings))
            MenuEntry('shortcuts', t['kbShortcuts'], Icons.keyboard_outlined,
                () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ShortcutsPage()))),
        ]),
      MenuGroup('help', t['menu_help'], [
        MenuEntry('about', t['mi_about'], Icons.info_outline, () => showDialog<void>(
              context: context,
              builder: (c) => AlertDialog(
                title: Row(children: [const MlkLogo(size: 32), const SizedBox(width: 10), Text(c.t.appTitle)]),
                content: Text(c.t['aboutText']),
                actions: [TextButton(onPressed: () => Navigator.of(c).pop(), child: Text(c.t['ok']))],
              ),
            )),
      ]),
    ];
    return groups;
  }

  Widget _statusBar() {
    final t = AppLocalizations.of(context);
    final services = ServicesScope.of(context);
    final user = services.auth.current.value;
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final hub = services.hub;
    return DesktopStatusBar(items: [
      (Icons.storefront_outlined, t.appTitle),
      (Icons.person_outline, '${t['sb_user']}: ${user?.name ?? t['sb_noUser']}'),
      if (hub != null)
        (Icons.dns_outlined, hub.running ? t['sb_server'] : t['sb_serverOff'])
      else if (services.client == null)
        (Icons.computer, t['sb_local']),
      (Icons.translate, widget.locale.value.languageCode.toUpperCase()),
      (Icons.calendar_today_outlined, '${two(now.day)}/${two(now.month)}/${now.year}'),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final services = ServicesScope.of(context);
    final hub = services.hub, client = services.client;
    final all = <(Dest, IconData, String)>[
      (Dest.sale, Icons.point_of_sale, t.navSale),
      (Dest.home, Icons.apps, t['navHome']),
      (Dest.dashboard, Icons.dashboard_outlined, t['navDashboard']),
      (Dest.products, Icons.inventory_2_outlined, t.navProducts),
      (Dest.inventory, Icons.fact_check_outlined, t['navInventory']),
      (Dest.customers, Icons.people_alt_outlined, t['navCustomers']),
      (Dest.cash, Icons.account_balance_wallet_outlined, t['navCash']),
      (Dest.purchases, Icons.receipt_long_outlined, t.navPurchases),
      (Dest.suppliers, Icons.local_shipping_outlined, t.navSuppliers),
      (Dest.invoices, Icons.history, t['navInvoices']),
      if (hub != null) (Dest.link, Icons.phonelink_ring, t['navLinkHub']),
      if (client != null) (Dest.link, Icons.phonelink, t['navLinkPhone']),
      (Dest.settings, Icons.settings_outlined, t['navSettings']),
      (Dest.modules, Icons.extension_outlined, t['navModules']),
    ].where((i) => canOpen(services.db.access, i.$1)).toList();
    final access = services.db.access;
    final signedIn = services.auth.current.value;
    final signOutButton = signedIn == null
        ? null
        : IconButton(
            key: const Key('signOut'),
            tooltip: '${t['signOut']} (${signedIn.name})',
            onPressed: services.auth.signOut,
            icon: const Icon(Icons.logout));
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
            Dest.home => HomePage(onOpen: _openFromHome),
            Dest.dashboard => const DashboardPage(),
            Dest.customers => const CustomersPage(),
            Dest.cash => const CashPage(),
            Dest.products => const ProductListPage(),
            Dest.inventory => const InventoryPage(),
            Dest.purchases => purchases,
            Dest.suppliers => const SupplierPage(),
            Dest.invoices => const InvoicesPage(),
            Dest.link => hub != null ? const LinkHubPage() : const LinkPhonePage(),
            Dest.settings => _settings,
            Dest.modules => const ModulesPage(),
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
                  !const [
                    Dest.inventory,
                    Dest.dashboard,
                    Dest.customers,
                    Dest.cash,
                    Dest.settings,
                    Dest.suppliers,
                    Dest.modules,
                  ].contains(i.$1) &&
                  (client == null || i.$1 != Dest.link))
              .toList();
      // The current place is not in this layout (the link screen when the
      // window gets narrow): show «البيع» and highlight it, and stay there.
      if (!items.any((i) => i.$1 == current)) current = items.first.$1;
      final index = items.indexWhere((i) => i.$1 == current);
      // The chosen background (Settings → Appearance) behind every screen.
      final page = ValueListenableBuilder<Appearance>(
        valueListenable: appearance,
        builder: (context, look, child) => AppBackground(appearance: look, child: child!),
        child: pageFor(current),
      );
      void go(int i) => setState(() => current = items[i].$1);
      _inBar = {for (final i in items) i.$1};
      // F11 on the cashier screen: nothing but the cashier.
      if (services.ui.fullScreen.value && current == Dest.sale) {
        return Scaffold(body: page);
      }
      if (wide) {
        if (current != Dest.sale && !_tabs.contains(current)) _tabs.add(current);
        _tabs.removeWhere((d) => !items.any((i) => i.$1 == d));
        final admin = current != Dest.sale;
        final rail = Row(children: [
            // Many places: the rail scrolls when the window is short.
            NavigationRail(
              scrollable: true,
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
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (signOutButton != null)
                    c.maxWidth >= 1100
                        ? TextButton.icon(
                            key: const Key('signOut'),
                            onPressed: services.auth.signOut,
                            icon: const Icon(Icons.logout, color: Brand.sidebarText),
                            label: Text('${t['signOut']}\n${signedIn!.name}',
                                style: const TextStyle(color: Brand.sidebarText)))
                        : IconButton(
                            key: const Key('signOut'),
                            tooltip: t['signOut'],
                            onPressed: services.auth.signOut,
                            icon: const Icon(Icons.logout, color: Brand.sidebarText)),
                  c.maxWidth >= 1100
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
                ]),
              ),
              destinations: [
                for (final it in items)
                  NavigationRailDestination(
                      icon: Icon(it.$2), label: Text(it.$3)),
              ],
            ),
            Expanded(
              child: Column(children: [
                if (admin) _tabStrip(items),
                Expanded(child: page),
              ]),
            ),
          ]);
        // Tree order (status bar, pages, toolbar, menus) puts the side bar
        // first; the column is drawn from the bottom so the menus are on top.
        return Scaffold(
          body: Column(
              verticalDirection: VerticalDirection.up,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
            _statusBar(),
            Expanded(child: rail),
            if (admin) _toolbar(items),
            if (admin) DesktopMenuBar(groups: _menus(items)),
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
            if (canOpen(access, Dest.inventory))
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
            PopupMenuButton<Dest>(
              key: const Key('moreMenu'),
              tooltip: t['more'],
              onSelected: (d) {
                switch (d) {
                  case Dest.dashboard:
                    _openPage(t['navDashboard'], const DashboardPage());
                  case Dest.customers:
                    _openPage(t['navCustomers'], const CustomersPage());
                  case Dest.cash:
                    _openPage(t['navCash'], const CashPage());
                  case Dest.suppliers:
                    _openPage(t.navSuppliers, const SupplierPage());
                  case Dest.settings:
                    _openPage(t['navSettings'], _settings);
                  default:
                }
              },
              itemBuilder: (_) => [
                if (canOpen(access, Dest.dashboard))
                PopupMenuItem(
                    key: const Key('menuDashboard'),
                    value: Dest.dashboard,
                    child: ListTile(
                        leading: const Icon(Icons.dashboard_outlined), title: Text(t['navDashboard']))),
                if (canOpen(access, Dest.customers))
                PopupMenuItem(
                    key: const Key('menuCustomers'),
                    value: Dest.customers,
                    child: ListTile(
                        leading: const Icon(Icons.people_alt_outlined), title: Text(t['navCustomers']))),
                if (canOpen(access, Dest.cash))
                PopupMenuItem(
                    key: const Key('menuCash'),
                    value: Dest.cash,
                    child: ListTile(
                        leading: const Icon(Icons.account_balance_wallet_outlined),
                        title: Text(t['navCash']))),
                if (canOpen(access, Dest.suppliers))
                PopupMenuItem(
                    key: const Key('menuSuppliers'),
                    value: Dest.suppliers,
                    child: ListTile(
                        leading: const Icon(Icons.local_shipping_outlined), title: Text(t.navSuppliers))),
                PopupMenuItem(
                    key: const Key('menuSettings'),
                    value: Dest.settings,
                    child: ListTile(
                        leading: const Icon(Icons.settings_outlined), title: Text(t['navSettings']))),
              ],
            ),
            if (signOutButton != null) signOutButton,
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

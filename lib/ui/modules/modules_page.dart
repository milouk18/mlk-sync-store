import 'package:flutter/material.dart';

import '../../domain/modules.dart';
import '../../domain/permissions.dart';
import '../../l10n/mlkpro_strings.dart';
import '../common.dart';
import '../design/design.dart';
import '../services_scope.dart';
import '../theme.dart';

/// Icon of each module on its card.
IconData moduleIcon(MlkModule m) => switch (m) {
      MlkModule.customerDisplay => Icons.connected_tv_outlined,
      MlkModule.displayAds => Icons.slideshow_outlined,
      MlkModule.multiShop => Icons.store_mall_directory_outlined,
      MlkModule.multiWarehouse => Icons.warehouse_outlined,
      MlkModule.multiPos => Icons.point_of_sale_outlined,
      MlkModule.mobileSync => Icons.phonelink_ring_outlined,
      MlkModule.remoteShopSync => Icons.cloud_sync_outlined,
      MlkModule.loyalty => Icons.loyalty_outlined,
      MlkModule.giftCards => Icons.card_giftcard_outlined,
      MlkModule.creditSales => Icons.request_quote_outlined,
      MlkModule.installments => Icons.calendar_view_month_outlined,
      MlkModule.cheques => Icons.money_outlined,
      MlkModule.bankAccounts => Icons.account_balance_outlined,
      MlkModule.serialNumbers => Icons.pin_outlined,
      MlkModule.imei => Icons.smartphone_outlined,
      MlkModule.lots => Icons.inventory_outlined,
      MlkModule.expiry => Icons.event_busy_outlined,
      MlkModule.phoneRepair => Icons.build_outlined,
      MlkModule.warranty => Icons.verified_user_outlined,
      MlkModule.afterSales => Icons.support_agent_outlined,
      MlkModule.usedProducts => Icons.recycling_outlined,
      MlkModule.digitalProducts => Icons.vpn_key_outlined,
      MlkModule.restaurant => Icons.restaurant_outlined,
      MlkModule.kitchenDisplay => Icons.soup_kitchen_outlined,
      MlkModule.apparel => Icons.checkroom_outlined,
      MlkModule.production => Icons.precision_manufacturing_outlined,
      MlkModule.imports => Icons.directions_boat_outlined,
      MlkModule.calendar => Icons.calendar_month_outlined,
      MlkModule.delivery => Icons.local_shipping_outlined,
      MlkModule.promotions => Icons.local_offer_outlined,
      MlkModule.scale => Icons.scale_outlined,
      MlkModule.advancedLabels => Icons.qr_code_2_outlined,
      MlkModule.assets => Icons.domain_outlined,
      MlkModule.priceChecker => Icons.price_check_outlined,
      MlkModule.salesContracts => Icons.description_outlined,
      MlkModule.staffShifts => Icons.badge_outlined,
      MlkModule.advancedReports => Icons.bar_chart_outlined,
      MlkModule.cloudBackup => Icons.backup_outlined,
      MlkModule.ecommerce => Icons.shopping_cart_outlined,
      MlkModule.multiCurrency => Icons.currency_exchange_outlined,
      MlkModule.autoParts => Icons.car_repair_outlined,
      MlkModule.partsCompatibility => Icons.device_hub_outlined,
      MlkModule.bundles => Icons.all_inbox_outlined,
      MlkModule.reservations => Icons.bookmark_added_outlined,
    };

/// The owner's message when a change is refused.
String refusalText(BuildContext context, ModuleCheck c) {
  final t = context.t;
  final names = c.others.map((m) => moduleSpecs[m]!.name(context.lang)).join('، ');
  return fill(t['mod_off_${c.refusal!.name}'], names);
}

enum _Filter { all, on, available }

/// « الوحدات الإضافية » / « Modules complémentaires » / « Additional modules ».
class ModulesPage extends StatefulWidget {
  const ModulesPage({super.key});

  @override
  State<ModulesPage> createState() => _ModulesPageState();
}

class _ModulesPageState extends State<ModulesPage> {
  _Filter filter = _Filter.all;
  bool busy = false;

  Future<void> _toggle(MlkModule m, bool on) async {
    if (busy) return;
    setState(() => busy = true);
    final services = ServicesScope.of(context);
    try {
      var open = 0;
      if (!on && m == MlkModule.creditSales) {
        open = (await services.customers.balances()).values.where((b) => b > 0).length;
      }
      final c = await services.modules.setEnabled(m, on, openTransactions: open);
      if (!mounted) return;
      context.toast(c.allowed ? context.t[on ? 'mod_enabled' : 'mod_disabled'] : refusalText(context, c));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final lang = context.lang;
    final services = ServicesScope.of(context);
    final canChange = services.db.access.can(Perm.settings);
    return ValueListenableBuilder<ModuleState>(
      valueListenable: services.modules.state,
      builder: (context, state, _) {
        final shown = [
          for (final m in MlkModule.values)
            if (filter == _Filter.all ||
                (filter == _Filter.on && state.isActive(m)) ||
                (filter == _Filter.available && moduleSpecs[m]!.available))
              m
        ];
        final onCount = MlkModule.values.where(state.isActive).length;
        return ListView(padding: const EdgeInsets.all(Gap.l), children: [
          Text(t['modulesIntro']),
          const SizedBox(height: Gap.m),
          Wrap(spacing: Gap.m, runSpacing: Gap.s, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SegmentedButton<_Filter>(
              key: const Key('modulesFilter'),
              showSelectedIcon: false,
              segments: [
                for (final f in _Filter.values)
                  ButtonSegment(value: f, label: Text(t['mod_filter${f.name[0].toUpperCase()}${f.name.substring(1)}'])),
              ],
              selected: {filter},
              onSelectionChanged: (s) => setState(() => filter = s.first),
            ),
            Text(t['mod_count']
                .replaceAll('{0}', '$onCount')
                .replaceAll('{1}', '${MlkModule.values.length}')),
            if (canChange)
              OutlinedButton.icon(
                key: const Key('openWizard'),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (c) => Scaffold(appBar: AppBar(title: Text(c.t['wizardTitle'])), body: const ActivityWizardPage()))),
                icon: const Icon(Icons.storefront_outlined),
                label: Text(t['wizardOpen']),
              ),
          ]),
          const SizedBox(height: Gap.m),
          LayoutBuilder(builder: (context, c) {
            final cols = (c.maxWidth / 360).floor().clamp(1, 4);
            final w = (c.maxWidth - (cols - 1) * Gap.m) / cols;
            return Wrap(spacing: Gap.m, runSpacing: Gap.m, children: [
              for (final m in shown)
                SizedBox(
                    width: w,
                    child: _ModuleCard(
                      module: m,
                      lang: lang,
                      active: state.isActive(m),
                      onChanged: canChange && !busy ? (v) => _toggle(m, v) : null,
                    )),
            ]);
          }),
        ]);
      },
    );
  }
}

class _ModuleCard extends StatelessWidget {
  const _ModuleCard({required this.module, required this.lang, required this.active, this.onChanged});
  final MlkModule module;
  final String lang;
  final bool active;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final spec = moduleSpecs[module]!;
    final (statusText, statusColor, statusIcon) = switch (spec.status) {
      ModuleStatus.ready => (t['mod_ready'], ActionTone.confirm.color, Icons.check_circle),
      ModuleStatus.partial => (t['mod_partial'], ActionTone.hold.color, Icons.timelapse),
      ModuleStatus.planned => (t['mod_planned'], Colors.grey, Icons.construction),
    };
    return Panel(
      key: Key('module-${module.name}'),
      child: Row(children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: (spec.available ? Brand.primary : Colors.grey).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(moduleIcon(module), color: spec.available ? Brand.primary : Colors.grey),
        ),
        const SizedBox(width: Gap.m),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(spec.name(lang), style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Row(children: [
              Icon(statusIcon, size: 14, color: statusColor),
              const SizedBox(width: 4),
              Text(statusText, style: TextStyle(fontSize: 12, color: statusColor)),
            ]),
            if (spec.requires.isNotEmpty)
              Text(fill(t['mod_needs'], spec.requires.map((d) => moduleSpecs[d]!.name(lang)).join('، ')),
                  style: const TextStyle(fontSize: 12)),
          ]),
        ),
        Switch(
          key: Key('moduleSwitch-${module.name}'),
          value: active,
          onChanged: spec.available ? onChanged : null,
        ),
      ]),
    );
  }
}

/// First start (or later): choose the shop's business, the matching
/// modules are turned on. Nothing is turned off, no data is touched.
class ActivityWizardPage extends StatefulWidget {
  const ActivityWizardPage({super.key});

  @override
  State<ActivityWizardPage> createState() => _ActivityWizardPageState();
}

class _ActivityWizardPageState extends State<ActivityWizardPage> {
  BusinessActivity? chosen;

  IconData _icon(BusinessActivity a) => switch (a) {
        BusinessActivity.grocery => Icons.local_grocery_store_outlined,
        BusinessActivity.supermarket => Icons.shopping_basket_outlined,
        BusinessActivity.phoneShop => Icons.smartphone_outlined,
        BusinessActivity.phonePartsShop => Icons.memory_outlined,
        BusinessActivity.repairWorkshop => Icons.build_outlined,
        BusinessActivity.clothing => Icons.checkroom_outlined,
        BusinessActivity.shoes => Icons.ice_skating_outlined,
        BusinessActivity.autoParts => Icons.car_repair_outlined,
        BusinessActivity.electricalSupplies => Icons.electrical_services_outlined,
        BusinessActivity.electronics => Icons.tv_outlined,
        BusinessActivity.restaurant => Icons.restaurant_outlined,
        BusinessActivity.cafe => Icons.local_cafe_outlined,
        BusinessActivity.bakery => Icons.bakery_dining_outlined,
        BusinessActivity.wholesaler => Icons.warehouse_outlined,
        BusinessActivity.digitalProducts => Icons.vpn_key_outlined,
        BusinessActivity.usedProducts => Icons.recycling_outlined,
        BusinessActivity.production => Icons.precision_manufacturing_outlined,
        BusinessActivity.general => Icons.storefront_outlined,
        BusinessActivity.custom => Icons.tune,
      };

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final services = ServicesScope.of(context);
    final current = services.modules.activity.value;
    final selected = chosen ?? current;
    return ListView(padding: const EdgeInsets.all(Gap.l), children: [
      Text(t['wizardIntro']),
      if (current != null) ...[
        const SizedBox(height: Gap.s),
        Text(fill(t['wizardCurrent'], t['act_${current.name}']), style: const TextStyle(fontWeight: FontWeight.w600)),
      ],
      const SizedBox(height: Gap.l),
      Wrap(spacing: Gap.m, runSpacing: Gap.m, children: [
        for (final a in BusinessActivity.values)
          ActionTile(
            key: Key('activity-${a.name}'),
            icon: _icon(a),
            label: t['act_${a.name}'],
            tone: ActionTone.neutral,
            selected: selected == a,
            size: TileSize.large,
            onPressed: () => setState(() => chosen = a),
          ),
      ]),
      const SizedBox(height: Gap.xl),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: FilledButton.icon(
          key: const Key('wizardApply'),
          style: FilledButton.styleFrom(backgroundColor: ActionTone.confirm.color),
          onPressed: chosen == null || !services.db.access.can(Perm.settings)
              ? null
              : () async {
                  final a = chosen!;
                  await services.modules.chooseActivity(a);
                  if (!context.mounted) return;
                  context.toast(fill(context.t['wizardDone'], context.t['act_${a.name}']));
                  setState(() => chosen = null);
                },
          icon: const Icon(Icons.check),
          label: Text(t['wizardApply']),
        ),
      ),
    ]);
  }
}

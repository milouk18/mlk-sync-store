import 'package:flutter/material.dart';

import '../common.dart';
import '../design/design.dart';
import '../home/home_page.dart';
import '../prefs.dart';
import '../sales/sale_page.dart' show posActionIcon, posActionTone;
import '../services_scope.dart';
import '../shortcuts/shortcuts.dart';
import '../theme.dart';

/// Settings → Cashier screen: mode, button size and order (drag and drop),
/// buttons shown, buttons per row, invoice table side, number pad, photos.
class PosLayoutPage extends StatelessWidget {
  const PosLayoutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final ui = ServicesScope.of(context).ui;
    ui.ensureLoaded();
    return Scaffold(
      appBar: AppBar(title: Text(t['posSettings'])),
      body: ValueListenableBuilder<PosLayout>(
        valueListenable: ui.pos,
        builder: (context, l, _) {
          Future<void> set(PosLayout v) => ui.pos.update(v);
          Widget label(String s) => Padding(
                padding: const EdgeInsets.only(top: Gap.l, bottom: Gap.s),
                child: Text(s, style: const TextStyle(fontWeight: FontWeight.w700)),
              );
          return Align(
            alignment: AlignmentDirectional.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: ListView(padding: const EdgeInsets.all(Gap.l), children: [
                label(t['posMode']),
                SegmentedButton<PosMode>(
                  key: const Key('posMode'),
                  segments: [
                    for (final m in PosMode.values)
                      ButtonSegment(value: m, label: Text(t['mode_${m.name}'])),
                  ],
                  selected: {l.mode},
                  onSelectionChanged: (s) => set(l.withMode(s.first)),
                ),
                label(t['tileSize']),
                SegmentedButton<TileSize>(
                  segments: [
                    for (final s in TileSize.values) ButtonSegment(value: s, label: Text(t['tile_${s.name}'])),
                  ],
                  selected: {l.tileSize},
                  onSelectionChanged: (s) => set(l.copyWith(tileSize: s.first)),
                ),
                label(t['perRow']),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final n in [0, 4, 5, 6, 8, 10])
                    ChoiceChip(
                      label: Text(n == 0 ? t['perRowAuto'] : '$n'),
                      selected: l.columns == n,
                      onSelected: (_) => set(l.copyWith(columns: n)),
                    ),
                ]),
                label(t['cartSide']),
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(value: true, label: Text(t['cartStart'])),
                    ButtonSegment(value: false, label: Text(t['cartEnd'])),
                  ],
                  selected: {l.cartAtStart},
                  onSelectionChanged: (s) => set(l.copyWith(cartAtStart: s.first)),
                ),
                const SizedBox(height: Gap.s),
                SwitchListTile(
                  key: const Key('showNumpad'),
                  title: Text(t['showNumpad']),
                  value: l.showNumpad,
                  onChanged: (v) => set(l.copyWith(showNumpad: v)),
                ),
                SwitchListTile(
                  title: Text(t['showProductsPanel']),
                  value: l.showProductsPanel,
                  onChanged: (v) => set(l.copyWith(showProductsPanel: v)),
                ),
                SwitchListTile(
                  title: Text(t['showImages']),
                  value: l.showImages,
                  onChanged: (v) => set(l.copyWith(showImages: v)),
                ),
                label(t['posButtons']),
                Card(
                  child: ReorderableListView(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    buildDefaultDragHandles: false,
                    onReorder: (from, to) {
                      final order = [...l.order];
                      final a = order.removeAt(from);
                      order.insert(to > from ? to - 1 : to, a);
                      set(l.copyWith(order: order));
                    },
                    children: [
                      for (final (i, a) in l.order.indexed)
                        ListTile(
                          key: Key('posBtn-${a.name}'),
                          leading: Icon(posActionIcon(a), color: posActionTone(a) == ActionTone.normal ? Brand.primary : posActionTone(a).color),
                          title: Text(t['a_${a.name}']),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            Checkbox(
                              key: Key('posShow-${a.name}'),
                              value: !l.hidden.contains(a),
                              // «Pay» can never be hidden.
                              onChanged: a == PosAction.pay
                                  ? null
                                  : (v) => set(l.copyWith(
                                      hidden: v == true ? ({...l.hidden}..remove(a)) : {...l.hidden, a})),
                            ),
                            ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle)),
                          ]),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: Gap.m),
                OutlinedButton.icon(
                  key: const Key('resetPosLayout'),
                  onPressed: () => set(const PosLayout()),
                  icon: const Icon(Icons.restart_alt),
                  label: Text(t['resetLayout']),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }
}

/// Settings → Home screen: order (drag and drop), shown tiles, tile size.
class HomeLayoutPage extends StatelessWidget {
  const HomeLayoutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final ui = ServicesScope.of(context).ui;
    ui.ensureLoaded();
    return Scaffold(
      appBar: AppBar(title: Text(t['homeSettings'])),
      body: ValueListenableBuilder<HomeLayout>(
        valueListenable: ui.home,
        builder: (context, l, _) => Align(
          alignment: AlignmentDirectional.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(padding: const EdgeInsets.all(Gap.l), children: [
              Text(t['tileSize'], style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: Gap.s),
              SegmentedButton<TileSize>(
                segments: [
                  for (final s in TileSize.values) ButtonSegment(value: s, label: Text(t['tile_${s.name}'])),
                ],
                selected: {l.tileSize},
                onSelectionChanged: (s) => ui.home.update(l.copyWith(tileSize: s.first)),
              ),
              const SizedBox(height: Gap.l),
              Text(t['homeTiles'], style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: Gap.s),
              Card(
                child: ReorderableListView(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  onReorder: (from, to) {
                    final order = [...l.order];
                    final id = order.removeAt(from);
                    order.insert(to > from ? to - 1 : to, id);
                    ui.home.update(l.copyWith(order: order));
                  },
                  children: [
                    for (final (i, id) in l.order.indexed)
                      Builder(
                        key: Key('homeTile-$id'),
                        builder: (context) {
                          final info = homeTileInfo(context, id);
                          return ListTile(
                            leading: Icon(info.icon, color: Brand.primary),
                            title: Text(info.label),
                            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                              Checkbox(
                                value: !l.hidden.contains(id),
                                onChanged: id == 'settings'
                                    ? null
                                    : (v) => ui.home.update(l.copyWith(
                                        hidden: v == true ? ({...l.hidden}..remove(id)) : {...l.hidden, id})),
                              ),
                              ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle)),
                            ]),
                          );
                        },
                      ),
                  ],
                ),
              ),
              const SizedBox(height: Gap.m),
              OutlinedButton.icon(
                onPressed: () => ui.home.update(const HomeLayout()),
                icon: const Icon(Icons.restart_alt),
                label: Text(t['resetLayout']),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

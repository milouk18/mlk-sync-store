import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/i18n.dart';
import 'widgets.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  TextEditingController? store;
  TextEditingController? mRetail;
  TextEditingController? mSemi;
  TextEditingController? mWholesale;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppScope.of(context);
    store ??= TextEditingController(text: s.storeName);
    mRetail ??= TextEditingController(text: numText(s.marginRetail));
    mSemi ??= TextEditingController(text: numText(s.marginSemi));
    mWholesale ??= TextEditingController(text: numText(s.marginWholesale));
  }

  Widget _section(String title, List<Widget> children) => Card(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              ...children,
            ],
          ),
        ),
      );

  Widget _margin(TextEditingController c, String label,
          void Function(double) onSave) =>
      SizedBox(
        width: 150,
        child: TextField(
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: label, suffixText: '%'),
          onChanged: (v) => onSave(parseNum(v)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        PageHeader(title: tr('settings')),
        _section(tr('general'), [
          TextField(
            controller: store,
            decoration: InputDecoration(
                labelText: tr('store_name'),
                prefixIcon: const Icon(Icons.storefront)),
            onSubmitted: s.setStoreName,
            onChanged: s.setStoreName,
          ),
          const SizedBox(height: 16),
          Text(tr('language')),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'ar', label: Text('العربية')),
              ButtonSegment(value: 'fr', label: Text('Français')),
            ],
            selected: {s.lang},
            onSelectionChanged: (v) => s.setLang(v.first),
          ),
          const SizedBox(height: 16),
          Text(tr('margins')),
          const SizedBox(height: 6),
          Wrap(spacing: 12, runSpacing: 12, children: [
            _margin(mRetail!, tr('retail'), (v) => s.setMargins(retail: v)),
            _margin(mSemi!, tr('semi'), (v) => s.setMargins(semi: v)),
            _margin(mWholesale!, tr('wholesale'),
                (v) => s.setMargins(wholesale: v)),
          ]),
        ]),
        _section(tr('appearance'), [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('dark_mode')),
            secondary: const Icon(Icons.dark_mode_outlined),
            value: s.dark,
            onChanged: s.setDark,
          ),
          const SizedBox(height: 8),
          Text(tr('theme_color')),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (var i = 0; i < AppState.colors.length; i++)
                InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => s.setColor(i),
                  child: CircleAvatar(
                    radius: 20,
                    backgroundColor: AppState.colors[i],
                    child: s.colorIndex == i
                        ? const Icon(Icons.check, color: Colors.white)
                        : null,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(tr('background')),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (var i = 0; i < AppState.backgroundKeys.length; i++)
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => s.setBackground(i),
                  child: Container(
                    width: 110,
                    height: 80,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: s.backgroundIndex == i
                            ? cs.primary
                            : cs.outlineVariant,
                        width: s.backgroundIndex == i ? 3 : 1,
                      ),
                    ),
                    child: CustomPaint(
                      painter:
                          BgPainter(i, cs.primary, cs.tertiary, cs.surface),
                      child: Center(
                        child: Text(tr(AppState.backgroundKeys[i]),
                            style: const TextStyle(fontSize: 12)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ]),
        const SizedBox(height: 12),
        const Center(child: MlkLogo(size: 56)),
        const SizedBox(height: 6),
        const Center(child: Text('MLK Sync Store v0.1.0')),
      ],
    );
  }
}

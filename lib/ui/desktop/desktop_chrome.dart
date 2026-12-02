/// Desktop (Windows, wide windows) management chrome of MLK PRO, organised
/// like a classic business program: a menu bar with drop-down menus, a
/// toolbar of square coloured buttons, page tabs and a status bar.
library;

import 'package:flutter/material.dart';

import '../common.dart';
import '../theme.dart';

/// Colours by kind of function (never the only cue: each has its icon).
abstract final class FnColor {
  static const sale = Color(0xFF1E8E3E); // green: pay, confirm
  static const normal = Color(0xFF1F5FAD); // blue: everyday
  static const hold = Color(0xFFE07B00); // orange: warnings
  static const reports = Color(0xFF6A3FB5); // purple: statistics
  static const danger = Color(0xFFC62828); // red: delete, quit
}

/// One entry of a drop-down menu. [onPressed] null: shown grey
/// (not available in this version or not allowed).
class MenuEntry {
  const MenuEntry(this.keyName, this.label, this.icon, this.onPressed, {this.divider = false});
  final String keyName;
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  /// A line above this entry.
  final bool divider;
}

class MenuGroup {
  const MenuGroup(this.keyName, this.label, this.entries);
  final String keyName;
  final String label;
  final List<MenuEntry> entries;
}

/// The top menu bar (« ملف — Fichier — File » …).
class DesktopMenuBar extends StatelessWidget {
  const DesktopMenuBar({super.key, required this.groups});
  final List<MenuGroup> groups;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      // MenuBar scrolls by itself when the menus are wider than the window.
      child: MenuBar(
          key: const Key('menuBar'),
          style: const MenuStyle(
            elevation: WidgetStatePropertyAll(0),
            padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 4)),
          ),
          children: [
            for (final g in groups)
              SubmenuButton(
                key: Key('menu-${g.keyName}'),
                // Compact: the 16 menus fit a 1366-pixel window.
                style: const ButtonStyle(
                  padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 7)),
                  visualDensity: VisualDensity.compact,
                ),
                menuChildren: [
                  for (final e in g.entries) ...[
                    if (e.divider) const Divider(height: 1),
                    MenuItemButton(
                      key: Key('mi-${e.keyName}'),
                      leadingIcon: Icon(e.icon, size: 18),
                      onPressed: e.onPressed,
                      child: Text(e.label),
                    ),
                  ],
                ],
                // Size only: the app's font family is kept.
                child: Text(g.label, style: const TextStyle(fontSize: 13)),
              ),
          ],
        ),
    );
  }
}

/// A square button of the toolbar: coloured icon, name under it.
class ToolButton {
  const ToolButton(this.keyName, this.icon, this.label, this.color, this.onPressed, {this.selected = false});
  final String keyName;
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onPressed;
  final bool selected;
}

class DesktopToolbar extends StatelessWidget {
  const DesktopToolbar({super.key, required this.buttons, this.trailing = const []});
  final List<ToolButton> buttons;

  /// Buttons at the end of the bar (lock, quit…).
  final List<ToolButton> trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const Key('toolbar'),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Row(children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [for (final b in buttons) _Tool(b)]),
          ),
        ),
        for (final b in trailing) _Tool(b),
      ]),
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool(this.b);
  final ToolButton b;

  @override
  Widget build(BuildContext context) {
    final enabled = b.onPressed != null;
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: b.label,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Material(
          color: b.selected ? b.color.withValues(alpha: 0.14) : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: b.selected ? BorderSide(color: b.color, width: 1.5) : BorderSide.none,
          ),
          child: InkWell(
            key: Key('tool-${b.keyName}'),
            borderRadius: BorderRadius.circular(10),
            onTap: b.onPressed,
            child: SizedBox(
              width: 82,
              height: 62,
              child: Opacity(
                opacity: enabled ? 1 : 0.4,
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(color: b.color, borderRadius: BorderRadius.circular(8)),
                    child: Icon(b.icon, color: Colors.white, size: 20),
                  ),
                  const SizedBox(height: 3),
                  Text(b.label,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, height: 1.1, color: scheme.onSurface)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One open page in the tab strip.
class PageTab {
  const PageTab(this.keyName, this.icon, this.label, {required this.selected, required this.onSelect, this.onClose});
  final String keyName;
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onSelect;

  /// Null: this tab cannot be closed.
  final VoidCallback? onClose;
}

class DesktopTabs extends StatelessWidget {
  const DesktopTabs({super.key, required this.tabs});
  final List<PageTab> tabs;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const Key('pageTabs'),
      height: 34,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: ListView(scrollDirection: Axis.horizontal, children: [
        for (final tab in tabs)
          Material(
            color: tab.selected ? scheme.surface : Colors.transparent,
            child: InkWell(
              key: Key('tab-${tab.keyName}'),
              onTap: tab.onSelect,
              child: Container(
                padding: const EdgeInsetsDirectional.only(start: 10, end: 4),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(color: tab.selected ? Brand.primary : Colors.transparent, width: 2.5),
                    right: BorderSide(color: scheme.outlineVariant),
                  ),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(tab.icon, size: 16, color: tab.selected ? Brand.primary : scheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Text(tab.label,
                      style: TextStyle(
                          fontSize: 13, fontWeight: tab.selected ? FontWeight.w700 : FontWeight.w400)),
                  if (tab.onClose != null)
                    IconButton(
                      key: Key('tabClose-${tab.keyName}'),
                      tooltip: context.t['tabClose'],
                      visualDensity: VisualDensity.compact,
                      iconSize: 14,
                      onPressed: tab.onClose,
                      icon: const Icon(Icons.close),
                    )
                  else
                    const SizedBox(width: 8),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Bottom line: company, user, link state, language, date.
class DesktopStatusBar extends StatelessWidget {
  const DesktopStatusBar({super.key, required this.items});
  final List<(IconData, String)> items;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const Key('statusBar'),
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(children: [
        for (final (icon, text) in items) ...[
          Icon(icon, size: 14, color: scheme.onSurfaceVariant),
          const SizedBox(width: 4),
          Flexible(
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          ),
          const SizedBox(width: 18),
        ],
      ]),
    );
  }
}

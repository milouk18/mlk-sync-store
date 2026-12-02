/// MLK design system: one set of building blocks for every screen.
///
/// * [ActionTone] — what an action does, shown by a color AND an icon
///   shape, never by color alone (green confirm ✓, red delete ✕, orange
///   hold ⏸, blue normal).
/// * [ActionTile] — the big square button (icon, name, shortcut).
/// * [BigAmount] — an amount the cashier reads from far (total, change).
/// * [NumPad] — digits for touch screens.
/// * [Panel] — the rounded surface every block sits on.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// Spacing scale (multiples of 4).
abstract final class Gap {
  static const xs = 4.0, s = 8.0, m = 12.0, l = 16.0, xl = 24.0;
}

enum ActionTone {
  /// Confirm, pay: green.
  confirm,

  /// Delete, cancel: red.
  danger,

  /// Hold an invoice: orange.
  hold,

  /// Everyday actions: blue.
  normal,

  /// Secondary: the surface color.
  neutral;

  Color get color => switch (this) {
        confirm => const Color(0xFF1E8E3E),
        danger => const Color(0xFFC62828),
        hold => const Color(0xFFE07B00),
        normal => const Color(0xFF1F5FAD),
        neutral => Brand.surface,
      };

  Color get onColor => this == neutral ? (Brand.surface.computeLuminance() > 0.5 ? Brand.ink : Colors.white) : Colors.white;

  /// Small mark in the tile's corner so the kind of action is readable
  /// without colors (color blindness, black & white screens).
  IconData? get mark => switch (this) {
        confirm => Icons.check_circle,
        danger => Icons.cancel,
        hold => Icons.pause_circle,
        normal || neutral => null,
      };
}

/// Size of the square buttons (Settings → cashier).
enum TileSize {
  small(84),
  medium(104),
  large(128);

  const TileSize(this.extent);
  final double extent;
}

/// The big square button: icon on top, name, and its keyboard shortcut.
class ActionTile extends StatelessWidget {
  const ActionTile({
    super.key,
    required this.icon,
    required this.label,
    this.shortcut,
    this.tone = ActionTone.normal,
    this.onPressed,
    this.size = TileSize.medium,
    this.badge,
    this.selected = false,
    this.extent,
  });

  final IconData icon;
  final String label;

  /// Shown under the name, e.g. «F10».
  final String? shortcut;
  final ActionTone tone;

  /// Null: shown disabled (not allowed now, or nothing to act on).
  final VoidCallback? onPressed;
  final TileSize size;

  /// A count in the corner (held invoices…).
  final int? badge;
  final bool selected;

  /// Side length overriding [size] (a fixed number of buttons per row).
  final double? extent;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final bg = tone.color;
    final fg = tone.onColor;
    final side = tone == ActionTone.neutral || selected
        ? BorderSide(color: selected ? Brand.primary : Brand.border, width: selected ? 2.5 : 1)
        : BorderSide.none;
    final ext = extent ?? size.extent;
    final iconSize = ext * 0.32;
    return Semantics(
      button: true,
      enabled: enabled,
      label: shortcut == null ? label : '$label ($shortcut)',
      child: Opacity(
        opacity: enabled ? 1 : 0.4,
        child: SizedBox(
          width: ext,
          height: ext,
          child: Material(
            color: bg,
            elevation: tone == ActionTone.neutral ? 0 : 1,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: side),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: Stack(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
                  // Large text settings or long names: the content shrinks
                  // to fit the square instead of overflowing it.
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SizedBox(
                        width: ext - 12,
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icon, size: iconSize, color: tone == ActionTone.neutral ? Brand.primary : fg),
                    const SizedBox(height: 6),
                    Text(label,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: fg,
                              fontWeight: FontWeight.w700,
                              fontSize: ext < 100 ? 12 : 13.5,
                              height: 1.15)),
                    if (shortcut != null && shortcut!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(shortcut!,
                            textDirection: TextDirection.ltr,
                            style: TextStyle(
                                color: fg.withValues(alpha: 0.8),
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [FontFeature.tabularFigures()])),
                      ),
                        ]),
                      ),
                    ),
                  ),
                ),
                if (tone.mark != null)
                  PositionedDirectional(
                      top: 5, end: 5, child: Icon(tone.mark, size: 14, color: fg.withValues(alpha: 0.85))),
                if (badge != null && badge! > 0)
                  PositionedDirectional(
                    top: 4,
                    start: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(color: Brand.accent, borderRadius: BorderRadius.circular(10)),
                      child: Text('${badge!}',
                          style: const TextStyle(color: Brand.ink, fontWeight: FontWeight.w800, fontSize: 11)),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Rounded surface for a block of a screen.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(Gap.m), this.color});
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(
          color: color ?? Brand.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Brand.border),
        ),
        child: child,
      );
}

/// An amount in very large digits (the total the customer must pay).
class BigAmount extends StatelessWidget {
  const BigAmount({super.key, required this.label, required this.text, this.size = 44, this.color, this.amountKey});
  final String label;
  final String text;
  final double size;
  final Color? color;
  final Key? amountKey;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(color: Brand.sidebarText, fontSize: 14)),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(text,
              key: amountKey,
              style: TextStyle(
                  color: color ?? Colors.white,
                  fontSize: size,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()])),
        ),
      ]);
}

/// Digits for touch screens: types into [controller] (the field the cashier
/// chose: paid amount, quantity…).
class NumPad extends StatelessWidget {
  const NumPad({super.key, required this.controller, this.onEnter, this.decimal = true});
  final TextEditingController controller;
  final VoidCallback? onEnter;
  final bool decimal;

  void _type(String s) {
    final v = controller.value;
    final start = v.selection.isValid ? v.selection.start : v.text.length;
    final end = v.selection.isValid ? v.selection.end : v.text.length;
    final text = v.text.replaceRange(start, end, s);
    controller.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: start + s.length));
  }

  void _back() {
    final v = controller.value;
    if (v.text.isEmpty) return;
    final sel = v.selection;
    if (sel.isValid && !sel.isCollapsed) {
      controller.value = TextEditingValue(
          text: v.text.replaceRange(sel.start, sel.end, ''),
          selection: TextSelection.collapsed(offset: sel.start));
      return;
    }
    final at = sel.isValid ? sel.start : v.text.length;
    if (at == 0) return;
    controller.value = TextEditingValue(
        text: v.text.replaceRange(at - 1, at, ''), selection: TextSelection.collapsed(offset: at - 1));
  }

  @override
  Widget build(BuildContext context) {
    Widget key(String label, VoidCallback onTap, {Color? color, Key? k, IconData? icon}) => Expanded(
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: SizedBox(
              height: 52,
              child: FilledButton.tonal(
                key: k,
                style: FilledButton.styleFrom(
                  padding: EdgeInsets.zero,
                  backgroundColor: color,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () {
                  HapticFeedback.selectionClick();
                  onTap();
                },
                child: icon != null
                    ? Icon(icon)
                    : Text(label, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
              ),
            ),
          ),
        );
    Widget row(List<Widget> keys) => Row(children: keys);
    return Directionality(
      // Digits stay in phone-keypad order in Arabic too.
      textDirection: TextDirection.ltr,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        row([for (final d in ['7', '8', '9']) key(d, () => _type(d), k: Key('np-$d'))]),
        row([for (final d in ['4', '5', '6']) key(d, () => _type(d), k: Key('np-$d'))]),
        row([for (final d in ['1', '2', '3']) key(d, () => _type(d), k: Key('np-$d'))]),
        row([
          key(decimal ? '.' : '00', () => _type(decimal ? '.' : '00'), k: const Key('np-dot')),
          key('0', () => _type('0'), k: const Key('np-0')),
          key('⌫', _back, k: const Key('np-back'), icon: Icons.backspace_outlined),
        ]),
        row([
          key('C', () => controller.clear(), k: const Key('np-clear'), color: ActionTone.danger.color.withValues(alpha: 0.18)),
          if (onEnter != null)
            key('↵', onEnter!, k: const Key('np-enter'), icon: Icons.keyboard_return, color: ActionTone.confirm.color.withValues(alpha: 0.25)),
        ]),
      ]),
    );
  }
}

/// A section title used inside screens.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.icon, this.trailing});
  final String text;
  final IconData? icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Gap.s),
        child: Row(children: [
          if (icon != null) ...[Icon(icon, size: 20, color: Brand.primary), const SizedBox(width: 8)],
          Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          if (trailing != null) trailing!,
        ]),
      );
}

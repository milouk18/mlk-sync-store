/// Keyboard shortcuts of the cashier, changeable in Settings → Keyboard
/// shortcuts, saved on this device.
///
/// Every shortcut runs the same code as its button ([PosAction]): a
/// shortcut can never do what the button would not be allowed to do.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../data/database.dart';

/// Everything the cashier can do from a button or a key.
enum PosAction {
  search,
  newInvoice,
  editQty,
  editPrice,
  chooseCustomer,
  discount,
  holdInvoice,
  recallInvoice,
  debtSale,
  pay,
  fullScreen,
  printInvoice,
  findAlt,
  focusBarcode,
  returnGoods,
  newInvoiceAlt,
  printAlt,
  cancelInvoice,
  deleteLine,
  back,
  qtyPlus,
  qtyMinus,

  // Buttons without a default shortcut (one can be given in the settings).
  scanCamera,
  addProduct,
  priceCheck,
  cashSession,
  todaySales,
  customerDisplay,
}

/// A key with its modifiers, saved as text (`ctrl+keyB`, `f10`).
@immutable
class KeyCombo {
  const KeyCombo(this.key, {this.ctrl = false, this.shift = false, this.alt = false});

  /// A physical-independent key: on an AZERTY keyboard Ctrl+B is the key
  /// that types «b», like on QWERTY.
  final LogicalKeyboardKey key;
  final bool ctrl, shift, alt;

  bool get hasModifier => ctrl || shift || alt;

  bool get isFunctionKey => _functionKeys.contains(key);

  /// Works even while the cashier types in a text field.
  bool get safeWhileTyping => isFunctionKey || ctrl || alt;

  SingleActivator get activator =>
      SingleActivator(key, control: ctrl, shift: shift, alt: alt);

  /// `Ctrl + F`, `F10`, `Del`, `+`.
  String get label {
    final parts = [
      if (ctrl) 'Ctrl',
      if (alt) 'Alt',
      if (shift) 'Shift',
      _keyName(key),
    ];
    return parts.join(' + ');
  }

  String encode() => [
        if (ctrl) 'ctrl',
        if (alt) 'alt',
        if (shift) 'shift',
        '${key.keyId}',
      ].join('+');

  static KeyCombo? decode(String s) {
    final parts = s.split('+');
    final id = int.tryParse(parts.last);
    if (id == null) return null;
    final key = LogicalKeyboardKey.findKeyByKeyId(id) ?? LogicalKeyboardKey(id);
    return KeyCombo(key,
        ctrl: parts.contains('ctrl'), alt: parts.contains('alt'), shift: parts.contains('shift'));
  }

  /// Same key whatever left/right modifier or numpad/main row variant.
  bool matches(KeyEvent e, {required bool ctrlDown, required bool shiftDown, required bool altDown}) {
    if (ctrl != ctrlDown || alt != altDown) return false;
    // Shift is part of «+» on many keyboards: only checked when asked for.
    if (shift && !shiftDown) return false;
    return _same(key, e.logicalKey);
  }

  static bool _same(LogicalKeyboardKey a, LogicalKeyboardKey b) {
    if (a == b) return true;
    for (final g in _equivalent) {
      if (g.contains(a) && g.contains(b)) return true;
    }
    return false;
  }

  @override
  bool operator ==(Object other) =>
      other is KeyCombo &&
      _same(other.key, key) &&
      other.ctrl == ctrl &&
      other.shift == shift &&
      other.alt == alt;

  @override
  int get hashCode => Object.hash(ctrl, shift, alt);

  @override
  String toString() => label;
}

/// Keys that do the same thing (numpad or main row).
final _equivalent = [
  {LogicalKeyboardKey.add, LogicalKeyboardKey.numpadAdd, LogicalKeyboardKey.equal},
  {LogicalKeyboardKey.minus, LogicalKeyboardKey.numpadSubtract},
  {LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter},
];

final _functionKeys = {
  LogicalKeyboardKey.f1, LogicalKeyboardKey.f2, LogicalKeyboardKey.f3, //
  LogicalKeyboardKey.f4, LogicalKeyboardKey.f5, LogicalKeyboardKey.f6,
  LogicalKeyboardKey.f7, LogicalKeyboardKey.f8, LogicalKeyboardKey.f9,
  LogicalKeyboardKey.f10, LogicalKeyboardKey.f11, LogicalKeyboardKey.f12,
};

String _keyName(LogicalKeyboardKey k) {
  if (k == LogicalKeyboardKey.delete) return 'Del';
  if (k == LogicalKeyboardKey.escape) return 'Esc';
  if (k == LogicalKeyboardKey.numpadAdd || k == LogicalKeyboardKey.add) return '+';
  if (k == LogicalKeyboardKey.numpadSubtract || k == LogicalKeyboardKey.minus) return '−';
  if (k == LogicalKeyboardKey.enter) return 'Enter';
  if (k == LogicalKeyboardKey.space) return 'Space';
  final l = k.keyLabel;
  return l.isEmpty ? (k.debugName ?? '?') : l.toUpperCase();
}

/// Default shortcuts (the shop owner's list).
final Map<PosAction, KeyCombo> defaultShortcuts = {
  PosAction.search: const KeyCombo(LogicalKeyboardKey.f1),
  PosAction.newInvoice: const KeyCombo(LogicalKeyboardKey.f2),
  PosAction.editQty: const KeyCombo(LogicalKeyboardKey.f3),
  PosAction.editPrice: const KeyCombo(LogicalKeyboardKey.f4),
  PosAction.chooseCustomer: const KeyCombo(LogicalKeyboardKey.f5),
  PosAction.discount: const KeyCombo(LogicalKeyboardKey.f6),
  PosAction.holdInvoice: const KeyCombo(LogicalKeyboardKey.f7),
  PosAction.recallInvoice: const KeyCombo(LogicalKeyboardKey.f8),
  PosAction.debtSale: const KeyCombo(LogicalKeyboardKey.f9),
  PosAction.pay: const KeyCombo(LogicalKeyboardKey.f10),
  PosAction.fullScreen: const KeyCombo(LogicalKeyboardKey.f11),
  PosAction.printInvoice: const KeyCombo(LogicalKeyboardKey.f12),
  PosAction.findAlt: const KeyCombo(LogicalKeyboardKey.keyF, ctrl: true),
  PosAction.focusBarcode: const KeyCombo(LogicalKeyboardKey.keyB, ctrl: true),
  PosAction.returnGoods: const KeyCombo(LogicalKeyboardKey.keyR, ctrl: true),
  PosAction.newInvoiceAlt: const KeyCombo(LogicalKeyboardKey.keyN, ctrl: true),
  PosAction.printAlt: const KeyCombo(LogicalKeyboardKey.keyP, ctrl: true),
  PosAction.cancelInvoice: const KeyCombo(LogicalKeyboardKey.delete, ctrl: true),
  PosAction.deleteLine: const KeyCombo(LogicalKeyboardKey.delete),
  PosAction.back: const KeyCombo(LogicalKeyboardKey.escape),
  PosAction.qtyPlus: const KeyCombo(LogicalKeyboardKey.numpadAdd),
  PosAction.qtyMinus: const KeyCombo(LogicalKeyboardKey.numpadSubtract),
};

/// Combinations kept for the operating system or for text editing: they
/// cannot be given to an action.
final reservedCombos = <KeyCombo, String>{
  const KeyCombo(LogicalKeyboardKey.f4, alt: true): 'Alt + F4',
  const KeyCombo(LogicalKeyboardKey.tab, alt: true): 'Alt + Tab',
  const KeyCombo(LogicalKeyboardKey.keyC, ctrl: true): 'Ctrl + C',
  const KeyCombo(LogicalKeyboardKey.keyV, ctrl: true): 'Ctrl + V',
  const KeyCombo(LogicalKeyboardKey.keyX, ctrl: true): 'Ctrl + X',
  const KeyCombo(LogicalKeyboardKey.keyA, ctrl: true): 'Ctrl + A',
  const KeyCombo(LogicalKeyboardKey.keyZ, ctrl: true): 'Ctrl + Z',
  const KeyCombo(LogicalKeyboardKey.keyY, ctrl: true): 'Ctrl + Y',
  const KeyCombo(LogicalKeyboardKey.tab): 'Tab',
  const KeyCombo(LogicalKeyboardKey.enter): 'Enter',
};

/// Keys that cannot be a shortcut alone: letters, digits and space are
/// what a USB barcode scanner and the cashier type.
bool typesText(KeyCombo c) {
  if (c.ctrl || c.alt) return false;
  final k = c.key;
  if (k == LogicalKeyboardKey.space) return true;
  final label = k.keyLabel;
  return label.length == 1 && RegExp(r'[0-9A-Za-z؀-ۿ]').hasMatch(label);
}

/// Why a combination cannot be saved for [action], or null when it can.
enum ComboProblem { reserved, typesText, usedBy }

class ComboCheck {
  const ComboCheck(this.problem, [this.other]);
  final ComboProblem problem;
  final PosAction? other;
}

/// The cashier's shortcuts: one combination (or none = off) per action.
class ShortcutsController extends ValueNotifier<Map<PosAction, KeyCombo?>> {
  ShortcutsController({AppDatabase? db})
      : _db = db,
        super(Map.of(defaultShortcuts));

  final AppDatabase? _db;
  static const settingKey = 'shortcuts.v1';
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded || _db == null) return;
    _loaded = true;
    final raw = await _db.readSetting(settingKey);
    if (raw == null) return;
    final m = importJson(raw);
    if (m != null) super.value = m;
  }

  KeyCombo? of(PosAction a) => value[a];

  /// [combo] for [action], or why not.
  ComboCheck? check(PosAction action, KeyCombo combo) {
    if (reservedCombos.containsKey(combo)) return const ComboCheck(ComboProblem.reserved);
    if (typesText(combo)) return const ComboCheck(ComboProblem.typesText);
    for (final e in value.entries) {
      if (e.key != action && e.value == combo) return ComboCheck(ComboProblem.usedBy, e.key);
    }
    return null;
  }

  /// Sets (or turns off with null) the shortcut of [action]. Returns the
  /// problem instead of saving a conflicting one.
  Future<ComboCheck?> set(PosAction action, KeyCombo? combo) async {
    if (combo != null) {
      final p = check(action, combo);
      if (p != null) return p;
    }
    value = {...value, action: combo};
    await _save();
    return null;
  }

  Future<void> resetDefaults() async {
    value = Map.of(defaultShortcuts);
    await _save();
  }

  Future<void> _save() async => _db?.writeSetting(settingKey, exportJson());

  /// All shortcuts as JSON (to copy to another computer).
  String exportJson() => const JsonEncoder.withIndent('  ').convert({
        'app': 'MLK Sync Store',
        'shortcuts': {for (final a in PosAction.values) a.name: value[a]?.encode()},
      });

  /// Reads an export; null when it is not one, or it has conflicts.
  static Map<PosAction, KeyCombo?>? importJson(String text) {
    try {
      final j = jsonDecode(text);
      if (j is! Map || j['shortcuts'] is! Map) return null;
      final s = j['shortcuts'] as Map;
      final out = Map<PosAction, KeyCombo?>.of(defaultShortcuts);
      for (final a in PosAction.values) {
        if (!s.containsKey(a.name)) continue;
        final v = s[a.name];
        out[a] = v is String ? KeyCombo.decode(v) : null;
      }
      final used = <KeyCombo>{};
      for (final c in out.values.whereType<KeyCombo>()) {
        if (!used.add(c) || reservedCombos.containsKey(c) || typesText(c)) return null;
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  /// Applies an export; false when it is invalid (nothing changed).
  Future<bool> import(String text) async {
    final m = importJson(text);
    if (m == null) return false;
    value = m;
    await _save();
    return true;
  }

  /// The action of this key press, if any.
  PosAction? actionFor(KeyEvent e) {
    final hw = HardwareKeyboard.instance;
    for (final entry in value.entries) {
      final c = entry.value;
      if (c != null &&
          c.matches(e,
              ctrlDown: hw.isControlPressed || hw.isMetaPressed,
              shiftDown: hw.isShiftPressed,
              altDown: hw.isAltPressed)) {
        return entry.key;
      }
    }
    return null;
  }
}

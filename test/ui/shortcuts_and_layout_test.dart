import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/data/database.dart';
import 'package:mlk_sync_store/ui/design/design.dart';
import 'package:mlk_sync_store/ui/prefs.dart';
import 'package:mlk_sync_store/ui/settings/shortcuts_page.dart';
import 'package:mlk_sync_store/ui/shortcuts/shortcuts.dart';

import 'helpers.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('shortcuts', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    test('defaults are the owner\'s list, without conflicts', () {
      final c = ShortcutsController();
      expect(c.of(PosAction.pay)!.label, 'F10');
      expect(c.of(PosAction.focusBarcode)!.label, 'Ctrl + B');
      expect(c.of(PosAction.cancelInvoice)!.label, 'Ctrl + Del');
      final used = c.value.values.whereType<KeyCombo>().toList();
      expect(used.toSet(), hasLength(used.length));
    });

    test('conflicts, system keys and plain letters are refused', () async {
      final c = ShortcutsController(db: db);
      final used = await c.set(PosAction.discount, const KeyCombo(LogicalKeyboardKey.f10));
      expect(used!.problem, ComboProblem.usedBy);
      expect(used.other, PosAction.pay);
      expect((await c.set(PosAction.discount, const KeyCombo(LogicalKeyboardKey.keyC, ctrl: true)))!.problem,
          ComboProblem.reserved);
      expect((await c.set(PosAction.discount, const KeyCombo(LogicalKeyboardKey.f4, alt: true)))!.problem,
          ComboProblem.reserved);
      expect((await c.set(PosAction.discount, const KeyCombo(LogicalKeyboardKey.keyD)))!.problem,
          ComboProblem.typesText, reason: 'a scanner types letters');
      expect((await c.set(PosAction.discount, const KeyCombo(LogicalKeyboardKey.digit5)))!.problem,
          ComboProblem.typesText);
      expect(c.of(PosAction.discount)!.label, 'F6', reason: 'unchanged after refusals');
    });

    test('changes are saved, survive a restart, export and import', () async {
      final c = ShortcutsController(db: db);
      await c.set(PosAction.discount, const KeyCombo(LogicalKeyboardKey.keyD, ctrl: true, shift: true));
      await c.set(PosAction.fullScreen, null);
      final again = ShortcutsController(db: db);
      await again.load();
      expect(again.of(PosAction.discount)!.label, 'Ctrl + Shift + D');
      expect(again.of(PosAction.fullScreen), isNull);

      final json = again.exportJson();
      await again.resetDefaults();
      expect(again.of(PosAction.discount)!.label, 'F6');
      expect(await again.import(json), isTrue);
      expect(again.of(PosAction.discount)!.label, 'Ctrl + Shift + D');
      expect(await again.import('{"shortcuts": {"pay": "ctrl+${LogicalKeyboardKey.keyC.keyId}"}}'), isFalse);
      expect(await again.import('not json'), isFalse);
    });

    test('numpad + and main-row + are the same key', () {
      expect(const KeyCombo(LogicalKeyboardKey.numpadAdd), const KeyCombo(LogicalKeyboardKey.add));
      expect(KeyCombo.decode(const KeyCombo(LogicalKeyboardKey.f7, alt: true).encode()),
          const KeyCombo(LogicalKeyboardKey.f7, alt: true));
    });
  });

  group('layouts', () {
    test('cashier layout round-trips; modes are presets; new buttons appear', () {
      final l = const PosLayout().withMode(PosMode.simple);
      expect(l.visible, containsAll([PosAction.pay, PosAction.holdInvoice]));
      expect(l.visible, isNot(contains(PosAction.discount)));
      expect(l.tileSize, TileSize.large);
      final back = PosLayout.fromJson(l.toJson());
      expect(back.visible, l.visible);
      expect(back.mode, PosMode.simple);
      final old = PosLayout.fromJson({'order': ['pay', 'search']});
      expect(old.order.first, PosAction.pay);
      expect(old.order, containsAll(defaultPosButtons));
      expect(const PosLayout().withMode(PosMode.touch).showNumpad, isTrue);
    });

    test('home layout never hides the settings', () {
      final h = HomeLayout.fromJson({
        'order': ['invoices', 'sale'],
        'hidden': ['settings', 'cash'],
      });
      expect(h.order.take(2), ['invoices', 'sale']);
      expect(h.hidden, {'cash'});
      expect(h.visible, contains('settings'));
    });
  });

  testWidgets('settings page: record a new shortcut by pressing it', (tester) async {
    final s = newServices();
    await pumpPage(tester, s, const ShortcutsPage(), size: const Size(1280, 2600));
    await tester.tap(find.byKey(const Key('kbSet-discount')));
    await settle(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(find.text('Ctrl + M'), findsWidgets);
    await tester.tap(find.byKey(const Key('kbRecordSave')));
    await settle(tester);
    expect(s.ui.shortcuts.of(PosAction.discount)!.label, 'Ctrl + M');

    // A key already used: refused in the dialog.
    await tester.tap(find.byKey(const Key('kbSet-discount')));
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await settle(tester);
    expect(tester.widget<FilledButton>(find.byKey(const Key('kbRecordSave'))).onPressed, isNull);
    await tester.runAsync(() => s.db.close());
  });
}

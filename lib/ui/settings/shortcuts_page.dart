import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../common.dart';
import '../design/design.dart';
import '../sales/sale_page.dart' show posActionIcon;
import '../services_scope.dart';
import '../shortcuts/shortcuts.dart';
import '../theme.dart';

/// Settings → Keyboard shortcuts: change, record, turn off, reset, import
/// and export the cashier's shortcuts.
class ShortcutsPage extends StatefulWidget {
  const ShortcutsPage({super.key});

  @override
  State<ShortcutsPage> createState() => _ShortcutsPageState();
}

class _ShortcutsPageState extends State<ShortcutsPage> {
  late final ShortcutsController ctrl = ServicesScope.of(context).ui.shortcuts;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    ServicesScope.of(context).ui.ensureLoaded().then((_) {
      if (mounted) setState(() {});
    });
  }

  String _problem(ComboCheck c) {
    final t = context.t;
    return switch (c.problem) {
      ComboProblem.reserved => t['kbReserved'],
      ComboProblem.typesText => t['kbTypesText'],
      ComboProblem.usedBy => '${t['kbUsedBy']}: ${t['a_${c.other!.name}']}',
    };
  }

  Future<void> _record(PosAction a) async {
    final combo = await showDialog<KeyCombo>(
      context: context,
      builder: (d) => _RecordDialog(check: (c) {
        final p = ctrl.check(a, c);
        return p == null ? null : _problem(p);
      }),
    );
    if (combo == null || !mounted) return;
    final p = await ctrl.set(a, combo);
    if (p != null && mounted) context.toast(_problem(p));
  }

  Future<void> _export() async {
    await Clipboard.setData(ClipboardData(text: ctrl.exportJson()));
    if (mounted) context.toast(context.t['kbExported']);
  }

  Future<void> _import() async {
    final t = context.t;
    final text = TextEditingController();
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    if (clip?.text != null && clip!.text!.contains('shortcuts')) text.text = clip.text!;
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(t['kbImport']),
        content: SizedBox(
          width: 480,
          child: TextField(
            key: const Key('kbImportText'),
            controller: text,
            maxLines: 10,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(hintText: t['kbImportHint']),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
          FilledButton(key: const Key('kbImportOk'), onPressed: () => Navigator.pop(d, true), child: Text(t['kbImport'])),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final done = await ctrl.import(text.text);
    if (mounted) context.toast(done ? t['kbImported'] : t['kbImportBad']);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Scaffold(
      appBar: AppBar(title: Text(t['kbShortcuts'])),
      body: ValueListenableBuilder<Map<PosAction, KeyCombo?>>(
        valueListenable: ctrl,
        builder: (context, map, _) => Align(
          alignment: AlignmentDirectional.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(padding: const EdgeInsets.all(Gap.l), children: [
              Text(t['kbTypingNote'], style: TextStyle(color: Brand.muted)),
              const SizedBox(height: Gap.m),
              Wrap(spacing: Gap.s, runSpacing: Gap.s, children: [
                OutlinedButton.icon(
                    key: const Key('kbReset'),
                    onPressed: () async {
                      await ctrl.resetDefaults();
                      if (context.mounted) context.toast(t['kbResetDone']);
                    },
                    icon: const Icon(Icons.restart_alt),
                    label: Text(t['kbReset'])),
                OutlinedButton.icon(
                    key: const Key('kbExport'),
                    onPressed: _export,
                    icon: const Icon(Icons.upload_outlined),
                    label: Text(t['kbExport'])),
                OutlinedButton.icon(
                    key: const Key('kbImport'),
                    onPressed: _import,
                    icon: const Icon(Icons.download_outlined),
                    label: Text(t['kbImport'])),
              ]),
              const SizedBox(height: Gap.m),
              Card(
                child: Column(children: [
                  for (final a in PosAction.values)
                    ListTile(
                      key: Key('kb-${a.name}'),
                      leading: Icon(posActionIcon(a), color: Brand.primary),
                      title: Text(t['a_${a.name}']),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        Switch(
                          key: Key('kbOn-${a.name}'),
                          value: map[a] != null,
                          onChanged: (on) async {
                            if (on) {
                              final d = defaultShortcuts[a];
                              final p = d == null ? null : await ctrl.set(a, d);
                              if (d == null || p != null) await _record(a);
                            } else {
                              await ctrl.set(a, null);
                            }
                          },
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 150,
                          child: OutlinedButton(
                            key: Key('kbSet-${a.name}'),
                            onPressed: () => _record(a),
                            child: Text(map[a]?.label ?? t['kbOff'],
                                textDirection: TextDirection.ltr,
                                style: const TextStyle(fontWeight: FontWeight.w700)),
                          ),
                        ),
                      ]),
                    ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Waits for a key press and returns it as a [KeyCombo].
class _RecordDialog extends StatefulWidget {
  const _RecordDialog({required this.check});

  /// Why this combination cannot be used, or null.
  final String? Function(KeyCombo) check;

  @override
  State<_RecordDialog> createState() => _RecordDialogState();
}

class _RecordDialogState extends State<_RecordDialog> {
  final focus = FocusNode(debugLabel: 'record');
  KeyCombo? combo;
  String? problem;

  static final _modifiers = {
    LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.controlRight, //
    LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.altLeft, LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.metaRight,
    LogicalKeyboardKey.control, LogicalKeyboardKey.shift, LogicalKeyboardKey.alt, LogicalKeyboardKey.meta,
  };

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode n, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.handled;
    if (_modifiers.contains(e.logicalKey)) return KeyEventResult.handled;
    final hw = HardwareKeyboard.instance;
    final c = KeyCombo(e.logicalKey,
        ctrl: hw.isControlPressed || hw.isMetaPressed, shift: hw.isShiftPressed, alt: hw.isAltPressed);
    setState(() {
      combo = c;
      problem = widget.check(c);
    });
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return AlertDialog(
      title: Text(t['kbRecordTitle']),
      content: Focus(
        focusNode: focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(t['kbRecordHint'], style: TextStyle(color: Brand.muted)),
            const SizedBox(height: Gap.l),
            Container(
              key: const Key('kbRecorded'),
              padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 24),
              decoration: BoxDecoration(
                border: Border.all(color: problem == null ? Brand.primary : Brand.danger, width: 2),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(combo?.label ?? '…',
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
            ),
            if (problem != null) ...[
              const SizedBox(height: Gap.s),
              Text(problem!, style: TextStyle(color: Brand.danger), textAlign: TextAlign.center),
            ],
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t['cancel'])),
        FilledButton(
          key: const Key('kbRecordSave'),
          onPressed: combo != null && problem == null ? () => Navigator.pop(context, combo) : null,
          child: Text(t['save']),
        ),
      ],
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/inventory_service.dart';
import '../common.dart';
import '../services_scope.dart';

int? _parseQty(String raw) {
  final s = raw.trim().replaceAllMapped(
      RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x0660}');
  return int.tryParse(s);
}

/// «إدخال / إخراج»: puts units in or takes them out by hand. True when saved.
Future<bool> showStockAdjustDialog(BuildContext context,
    {required String productId, required String productName, required int stock}) async {
  final t = context.t;
  final qty = TextEditingController();
  var out = true;
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, setState) => AlertDialog(
        title: Text('${t['stockInOut']} — $productName'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('${t['stock']}: $stock'),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(t['stockIn']), icon: const Icon(Icons.add)),
              ButtonSegment(value: true, label: Text(t['stockOut']), icon: const Icon(Icons.remove)),
            ],
            selected: {out},
            onSelectionChanged: (v) => setState(() => out = v.first),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('adjustQty'),
            controller: qty,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9٠-٩]'))],
            decoration: InputDecoration(labelText: t['quantity']),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
          FilledButton(
              key: const Key('adjustSave'),
              onPressed: () => Navigator.pop(d, true),
              child: Text(t['save'])),
        ],
      ),
    ),
  );
  final n = _parseQty(qty.text);
  if (ok != true || n == null || n <= 0 || !context.mounted) return false;
  await ServicesScope.of(context).inventory.adjustStock(productId, out ? -n : n);
  if (context.mounted) context.toast(t['saved']);
  return true;
}

/// «جرد فعلي»: the owner types what is really on the shelf; the stock is
/// corrected to it. True when saved.
Future<bool> showCountDialog(BuildContext context,
    {required String productId, required String productName, required int stock}) async {
  final t = context.t;
  final qty = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text('${t['physicalCount']} — $productName'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${t['expectedStock']}: $stock'),
        const SizedBox(height: 12),
        TextField(
          key: const Key('countQty'),
          controller: qty,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9٠-٩]'))],
          decoration: InputDecoration(labelText: t['countedQty']),
        ),
        const SizedBox(height: 8),
        Text(t['countHint'], style: const TextStyle(fontSize: 12)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
        FilledButton(
            key: const Key('countSave'),
            onPressed: () => Navigator.pop(d, true),
            child: Text(t['approveCount'])),
      ],
    ),
  );
  final n = _parseQty(qty.text);
  if (ok != true || n == null || n < 0 || !context.mounted) return false;
  final c = await ServicesScope.of(context).inventory.recordCount(productId, n);
  if (context.mounted) {
    context.toast(switch (c.status) {
      CountStatus.waiting => '${t['countDraftSaved']}: ${c.waitingFor.join('، ')}',
      CountStatus.recount => t['countNeedsRecount'],
      _ => c.delta == 0
          ? t['countMatches']
          : '${t['countApplied']}: ${c.delta > 0 ? '+' : ''}${c.delta}',
    });
  }
  return true;
}

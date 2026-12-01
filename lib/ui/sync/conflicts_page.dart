import 'package:flutter/material.dart';

import '../../sync/sync_store.dart';
import '../common.dart';
import '../services_scope.dart';
import '../theme.dart';

/// Same field changed on the phone and on the computer while apart: shows
/// both values; nothing is replaced until the owner chooses.
class ConflictsPage extends StatefulWidget {
  const ConflictsPage({super.key});

  @override
  State<ConflictsPage> createState() => _ConflictsPageState();
}

class _ConflictsPageState extends State<ConflictsPage> {
  List<OpConflict>? items;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await ServicesScope.of(context).sync.conflicts();
    if (mounted) setState(() => items = r);
  }

  Future<void> _resolve(OpConflict c, bool keepPhone) async {
    final s = ServicesScope.of(context);
    await s.sync.resolveConflict(c.opId, keepPhone: keepPhone);
    await s.client?.syncNow();
    await _load();
  }

  String _show(Object? v) => v == null
      ? '—'
      : v is List
          ? (v.isEmpty ? '—' : v.join('، '))
          : '$v';

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final list = items;
    return Scaffold(
      appBar: AppBar(title: Text(t['conflictsTitle'])),
      body: list == null
          ? const Center(child: CircularProgressIndicator())
          : list.isEmpty
              ? Center(child: Text(t['allSynced'], style: const TextStyle(color: Brand.muted)))
              : ListView(padding: const EdgeInsets.all(16), children: [
                  Text(t['conflictsBanner']),
                  const SizedBox(height: 12),
                  for (final c in list)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Text(c.productName,
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                          for (final f in c.fields.entries) ...[
                            const SizedBox(height: 8),
                            Text(t['f_${f.key}'], style: const TextStyle(color: Brand.muted)),
                            Text('${t['onPhone']}: ${_show(f.value.phone)}'),
                            Text('${t['onComputer']}: ${_show(f.value.computer)}'),
                          ],
                          const SizedBox(height: 10),
                          Wrap(spacing: 8, runSpacing: 8, children: [
                            FilledButton(
                                onPressed: () => _resolve(c, true), child: Text(t['keepPhone'])),
                            OutlinedButton(
                                onPressed: () => _resolve(c, false),
                                child: Text(t['keepComputer'])),
                          ]),
                        ]),
                      ),
                    ),
                ]),
    );
  }
}

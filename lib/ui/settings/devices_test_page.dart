import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../domain/barcode.dart';
import '../../services/print_service.dart';
import '../common.dart';
import '../customer_display.dart';
import '../design/design.dart';
import '../print/print_ui.dart';
import '../scan/beep.dart';
import '../services_scope.dart';
import '../theme.dart';

/// Settings → Devices and printing test: receipt printer (chosen paper),
/// barcode reader (USB / wireless), sound, customer display.
class DevicesTestPage extends StatefulWidget {
  const DevicesTestPage({super.key});

  @override
  State<DevicesTestPage> createState() => _DevicesTestPageState();
}

class _DevicesTestPageState extends State<DevicesTestPage> {
  final scan = TextEditingController();
  final reads = <String>[];
  List<String> promos = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    ServicesScope.of(context).db.readSetting('cd.promos').then((p) {
      if (p == null || !mounted) return;
      try {
        setState(() => promos = [for (final x in jsonDecode(p) as List) '$x']);
      } catch (_) {}
    });
  }

  Future<void> _testPrint() async {
    final t = context.t;
    final services = ServicesScope.of(context);
    final paper = services.ui.paper.value;
    final shop = await services.db.readSetting('shop.name') ?? '';
    final ps = await printService();
    if (!mounted) return;
    final bytes = await ps.invoicePdf(
      shopName: shop.isEmpty ? 'MLK Sync Store' : shop,
      number: 'TEST',
      at: DateTime.now(),
      source: t['devicesTest'],
      lines: [(name: '${t['testPrint']} — ${t['paper_${paper.name}']}', qty: 1, unitPriceCentimes: 0)],
      totalCentimes: 0,
      format: paperFormat(paper),
      lang: context.lang,
    );
    if (mounted) await printPdf(context, bytes, 'test-${paper.name}');
  }

  Future<void> _choosePromos() async {
    final files = await openFiles(acceptedTypeGroups: const [
      XTypeGroup(label: 'images', extensions: ['jpg', 'jpeg', 'png', 'webp'])
    ]);
    if (files.isEmpty || !mounted) return;
    final paths = [for (final f in files) f.path];
    await ServicesScope.of(context).db.writeSetting('cd.promos', jsonEncode(paths));
    setState(() => promos = paths);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final ui = ServicesScope.of(context).ui;
    return Scaffold(
      appBar: AppBar(title: Text(t['devicesTest'])),
      body: ListView(padding: const EdgeInsets.all(Gap.l), children: [
        SectionTitle(t['printing'], icon: Icons.print_outlined),
        Text('${t['paper']}: ${t['paper_${ui.paper.value.name}']}'),
        const SizedBox(height: Gap.s),
        Wrap(spacing: Gap.s, children: [
          FilledButton.icon(
              key: const Key('testPrint'), onPressed: _testPrint, icon: const Icon(Icons.print), label: Text(t['testPrint'])),
        ]),
        const SizedBox(height: Gap.s),
        Text(t['labelPrinterHint'], style: TextStyle(color: Brand.muted)),
        const Divider(height: 32),
        SectionTitle(t['testScanner'], icon: Icons.qr_code_scanner),
        TextField(
          key: const Key('testScan'),
          controller: scan,
          autofocus: true,
          decoration: InputDecoration(prefixIcon: const Icon(Icons.qr_code_scanner), hintText: t['testScanner']),
          onSubmitted: (v) {
            final code = normalizeBarcode(v);
            if (code.isEmpty) return;
            scanFeedback(found: true, enabled: ui.beep.value);
            setState(() => reads.insert(0, code));
            scan.clear();
          },
        ),
        for (final r in reads.take(5))
          ListTile(
            dense: true,
            leading: Icon(Icons.check_circle, color: ActionTone.confirm.color),
            title: Text(r, textDirection: TextDirection.ltr),
            subtitle: Text('${t['testScannerOk']} • ${r.length}'),
          ),
        const SizedBox(height: Gap.s),
        OutlinedButton.icon(
          onPressed: () => scanFeedback(found: true),
          icon: const Icon(Icons.volume_up_outlined),
          label: Text(t['testSound']),
        ),
        const Divider(height: 32),
        SectionTitle(t['a_customerDisplay'], icon: Icons.connected_tv_outlined),
        Text(Platform.isWindows ? t['cdHint'] : t['cdOnlyWindows'], style: TextStyle(color: Brand.muted)),
        const SizedBox(height: Gap.s),
        Wrap(spacing: Gap.s, runSpacing: Gap.s, children: [
          if (Platform.isWindows)
            FilledButton.icon(
              onPressed: () => DisplayFeed.instance.open(),
              icon: const Icon(Icons.open_in_new),
              label: Text(t['a_customerDisplay']),
            ),
          OutlinedButton.icon(
            onPressed: _choosePromos,
            icon: const Icon(Icons.photo_library_outlined),
            label: Text('${t['cdPromo']} (${promos.length})'),
          ),
        ]),
      ]),
    );
  }
}

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../domain/periods.dart';
import '../../l10n/app_localizations.dart';
import '../../sync/protocol.dart';
import '../../sync/sync_client.dart';
import '../common.dart';
import '../inventory/period_picker.dart';
import '../services_scope.dart';
import 'conflicts_page.dart';

/// Message telling the owner what happened and what to do next.
String problemText(AppLocalizations t, SyncProblem p, {String? reason}) {
  if (p == SyncProblem.saleRejected) {
    final r = reason == null ? '' : t['r_$reason'];
    return '${t['p_saleRejected']}: ${r == 'r_$reason' ? reason : r}';
  }
  return t['p_${p.name}'];
}

/// Small status shown in the phone's top bar.
class SyncStatusChip extends StatelessWidget {
  const SyncStatusChip({super.key, required this.client, this.onTap});
  final SyncClient client;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return ValueListenableBuilder<SyncStatus>(
      valueListenable: client.status,
      builder: (context, s, _) {
        if (!s.linked) return const SizedBox.shrink();
        final (IconData icon, Color color, String label) = switch (s.state) {
          LinkState.connected when s.pending > 0 =>
            (Icons.cloud_upload_outlined, Colors.orange.shade800, '${t['pendingSync']} (${s.pending})'),
          LinkState.connected => (Icons.check_circle, Colors.green.shade700, t['connected']),
          LinkState.connecting => (Icons.sync, Colors.blueGrey, t['connecting']),
          _ when s.pending > 0 =>
            (Icons.cloud_off, Colors.orange.shade800, '${t['pendingSync']} (${s.pending})'),
          _ => (Icons.link_off, Colors.red.shade700, t['notConnected']),
        };
        return InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 4),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        );
      },
    );
  }
}

/// Android: «الربط» — scan the computer's QR or type its address and code.
class LinkPhonePage extends StatefulWidget {
  const LinkPhonePage({super.key});

  @override
  State<LinkPhonePage> createState() => _LinkPhonePageState();
}

class _LinkPhonePageState extends State<LinkPhonePage> {
  bool busy = false;
  SyncProblem? pairProblem;

  SyncClient get client => ServicesScope.of(context).client!;

  Future<void> _pair(PairingInfo info) async {
    setState(() {
      busy = true;
      pairProblem = null;
    });
    try {
      final s = await client.pair(info);
      if (!mounted) return;
      if (s.state == LinkState.connected) context.toast(context.t['linkedOk']);
    } on SyncFailure catch (e) {
      if (mounted) setState(() => pairProblem = e.problem);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _scan() async {
    final raw = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const _ScanPage()));
    if (raw == null || !mounted) return;
    final info = PairingInfo.parse(raw);
    if (info == null) {
      setState(() => pairProblem = SyncProblem.invalidQr);
      return;
    }
    await _pair(info);
  }

  Future<void> _manual() async {
    final t = context.t;
    final address = TextEditingController();
    final code = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(t['manualEntry']),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: address,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
                labelText: t['computerAddress'], hintText: '192.168.1.5:47321'),
          ),
          TextField(
            controller: code,
            keyboardType: TextInputType.number,
            maxLength: 6,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(labelText: t['pairingCode']),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(t['cancel'])),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(t['pair'])),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final addr = parseManualAddress(address.text);
    if (addr == null || !RegExp(r'^\d{6}$').hasMatch(code.text.trim())) {
      setState(() => pairProblem = SyncProblem.invalidQr);
      return;
    }
    setState(() {
      busy = true;
      pairProblem = null;
    });
    HubProbe probe;
    try {
      probe = await HubApi.probe(addr.host, addr.port);
    } on SyncFailure catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          pairProblem = e.problem;
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => busy = false);
    // Typed addresses are not trusted until the owner compares the
    // security code with the one on the computer's screen.
    final same = await confirmDialog(context,
        title: t['checkSecurityTitle'],
        body: '${t['checkSecurityBody']}\n\n${shortFingerprint(probe.fingerprint)}',
        ok: t['matches']);
    if (!same || !mounted) return;
    await _pair(PairingInfo(
        hosts: [probe.host],
        port: probe.port,
        code: code.text.trim(),
        fingerprint: probe.fingerprint,
        shopName: probe.shopName));
  }

  Future<void> _unlink(SyncStatus s) async {
    final t = context.t;
    final body = s.pending > 0 ? '${t['unlinkHubBody']}\n\n${t['unlinkHubPending']}' : t['unlinkHubBody'];
    if (await confirmDialog(context, title: t['unlinkHubTitle'], body: body, ok: t['unlink'])) {
      await client.unlink();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return ValueListenableBuilder<SyncStatus>(
      valueListenable: client.status,
      builder: (context, s, _) {
        final linked = s.linked && s.state != LinkState.unpaired;
        return ListView(padding: const EdgeInsets.all(16), children: [
          Text(t['linkPhoneTitle'], style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          if (linked) _statusCard(s) else ...[
            if (s.state == LinkState.unpaired) _problem(problemText(t, SyncProblem.unpaired)),
            Text(t['linkPhoneSteps']),
            const SizedBox(height: 16),
            if (Platform.isAndroid || Platform.isIOS)
              FilledButton.icon(
                onPressed: busy ? null : _scan,
                icon: const Icon(Icons.qr_code_scanner),
                label: Text(t['scanQr']),
              ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: busy ? null : _manual,
              icon: const Icon(Icons.keyboard),
              label: Text(t['manualEntry']),
            ),
          ],
          if (busy) ...[
            const SizedBox(height: 16),
            Row(children: [
              const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 10),
              Text(t['linking']),
            ]),
          ],
          if (pairProblem != null) ...[const SizedBox(height: 16), _problem(problemText(t, pairProblem!))],
        ]);
      },
    );
  }

  Widget _problem(String text) => Card(
        color: Theme.of(context).colorScheme.errorContainer,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.info_outline, color: Theme.of(context).colorScheme.onErrorContainer),
            const SizedBox(width: 8),
            Expanded(
                child: Text(text,
                    style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer))),
          ]),
        ),
      );

  Widget _statusCard(SyncStatus s) {
    final t = context.t;
    final connected = s.state == LinkState.connected;
    final color = connected ? Colors.green.shade700 : Colors.orange.shade800;
    final last = s.lastSyncAt;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(connected ? Icons.check_circle : Icons.cloud_off, color: color, size: 32),
              const SizedBox(width: 10),
              Text(
                  connected
                      ? t['connected']
                      : (s.state == LinkState.connecting ? t['connecting'] : t['notConnected']),
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(color: color)),
            ]),
            const SizedBox(height: 8),
            Text('${t['linkedTo']}: ${s.shopName.isEmpty ? t['shopComputer'] : s.shopName}'),
            const SizedBox(height: 4),
            Text(s.pending == 0
                ? (connected ? t['allSynced'] : '')
                : '${t['pendingSync']}: ${s.pending} ${t['pendingCount']}'),
            if (last != null)
              Text('${t['lastSync']}: ${fmtDate(last)} '
                  '${last.hour.toString().padLeft(2, '0')}:${last.minute.toString().padLeft(2, '0')}'),
          ]),
        ),
      ),
      if (s.problem != null)
        _problem(problemText(t, s.problem!, reason: s.rejectedReason)),
      const SizedBox(height: 8),
      if (s.conflicts > 0)
        Card(
          color: const Color(0xFFFDF1F0),
          child: ListTile(
            leading: const Icon(Icons.warning_amber),
            title: Text('${t['conflictsTitle']} (${s.conflicts})'),
            subtitle: Text(t['conflictsBanner']),
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => const ConflictsPage())),
          ),
        ),
      FilledButton.icon(
        onPressed: () => client.syncNow(),
        icon: const Icon(Icons.sync),
        label: Text(t['syncNow']),
      ),
      const SizedBox(height: 12),
      _PeriodSyncCard(client: client),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: () => _unlink(s),
        icon: const Icon(Icons.link_off),
        label: Text(t['unlink']),
      ),
    ]);
  }
}

/// «مزامنة فترة»: dates in Algiers time, count of waiting operations in
/// the period, then what was confirmed and what is still waiting.
class _PeriodSyncCard extends StatefulWidget {
  const _PeriodSyncCard({required this.client});
  final SyncClient client;

  @override
  State<_PeriodSyncCard> createState() => _PeriodSyncCardState();
}

class _PeriodSyncCardState extends State<_PeriodSyncCard> {
  Period period = PeriodPicker.initial(PeriodKind.custom);
  int? waiting;
  PeriodSyncResult? result;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    _count();
  }

  Future<void> _count() async {
    final p = period;
    final n = await widget.client.store.pendingInPeriod(p);
    if (mounted && p == period) setState(() => waiting = n);
  }

  Future<void> _run() async {
    setState(() {
      busy = true;
      result = null;
    });
    try {
      final r = await widget.client.syncPeriod(period);
      if (mounted) setState(() => result = r);
    } finally {
      if (mounted) setState(() => busy = false);
      await _count();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final r = result;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(t['periodSync'], style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(t['periodSyncHint'], style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 8),
          PeriodPicker(
              value: period,
              onChanged: (p) {
                setState(() {
                  period = p;
                  result = null;
                });
                _count();
              }),
          Text('${t['pendingInPeriod']}: ${waiting ?? '…'}',
              key: const Key('pendingInPeriod'),
              style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            key: const Key('syncPeriod'),
            onPressed: busy ? null : _run,
            icon: busy
                ? const SizedBox(
                    width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.date_range),
            label: Text(t['syncThisPeriod']),
          ),
          if (r != null) ...[
            const SizedBox(height: 8),
            Text('${t['periodSyncDone']}: ${r.confirmed} / ${r.selected}'),
            Text('${t['periodSyncLeft']}: ${r.leftInPeriod} ${t['inPeriod']} • '
                '${r.leftTotal} ${t['total2']}'),
            if (r.problem != null) Text(problemText(t, r.problem!),
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ]),
      ),
    );
  }
}

class _ScanPage extends StatefulWidget {
  const _ScanPage();

  @override
  State<_ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<_ScanPage> {
  bool done = false;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Scaffold(
      appBar: AppBar(title: Text(t['scanQr'])),
      body: Stack(children: [
        MobileScanner(
          onDetect: (capture) {
            if (done) return;
            for (final b in capture.barcodes) {
              final v = b.rawValue;
              if (v != null && v.startsWith('mlksync:')) {
                done = true;
                Navigator.pop(context, v);
                return;
              }
            }
          },
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 24,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(t['scanQrHint'], textAlign: TextAlign.center),
            ),
          ),
        ),
      ]),
    );
  }
}

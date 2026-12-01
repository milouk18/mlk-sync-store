import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../data/database.dart';
import '../../sync/protocol.dart';
import '../../sync/sync_server.dart';
import '../common.dart';
import '../services_scope.dart';
import '../theme.dart';

/// Windows: «ربط هاتف» — QR code, manual address + code, paired phones.
class LinkHubPage extends StatefulWidget {
  const LinkHubPage({super.key});

  @override
  State<LinkHubPage> createState() => _LinkHubPageState();
}

class _LinkHubPageState extends State<LinkHubPage> {
  Timer? _tick;
  List<String>? _hosts;
  List<PairedDevice> _devices = [];
  SyncServer? _hub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hub == null) {
      _hub = ServicesScope.of(context).hub;
      _hub?.changes.addListener(_reload);
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
      _reload();
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _hub?.changes.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final hub = _hub;
    if (hub == null) return;
    final hosts = await lanAddresses();
    final devices = await hub.devices();
    if (mounted) {
      setState(() {
        _hosts = hosts;
        _devices = devices;
      });
    }
  }

  Future<void> _unlink(PairedDevice d) async {
    final t = context.t;
    if (await confirmDialog(context,
        title: t['unlinkPhoneTitle'], body: '${d.name}\n\n${t['unlinkPhoneBody']}', ok: t['unlink'])) {
      await _hub!.unlink(d.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final hub = _hub;
    Widget body;
    if (hub == null) {
      body = Text(t['comingSoon']);
    } else if (hub.startError != null) {
      body = _Notice(
        icon: Icons.error_outline,
        color: Theme.of(context).colorScheme.error,
        text: '${t['hubFailed']}\n${hub.startError}',
        action: FilledButton(onPressed: hub.startSafely, child: Text(t['retry'])),
      );
    } else if (!hub.running || _hosts == null) {
      body = _Notice(
          icon: Icons.hourglass_top, color: Brand.primary, text: t['hubStarting'], busy: true);
    } else if (_hosts!.isEmpty) {
      body = _Notice(
        icon: Icons.wifi_off,
        color: Theme.of(context).colorScheme.error,
        text: t['noLanAddress'],
        action: OutlinedButton(onPressed: _reload, child: Text(t['retry'])),
      );
    } else {
      body = _pairingCard(hub);
    }

    return ListView(padding: const EdgeInsets.all(20), children: [
      Text(t['linkHubTitle'], style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 16),
      Wrap(spacing: 20, runSpacing: 20, crossAxisAlignment: WrapCrossAlignment.start, children: [
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: body),
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: _devicesCard()),
      ]),
    ]);
  }

  Widget _pairingCard(SyncServer hub) {
    final t = context.t;
    final code = hub.currentCode();
    final left = code.expiresAt.difference(DateTime.now());
    final mmss = '${left.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')}';
    final info = PairingInfo(
        hosts: _hosts!, port: hub.boundPort, code: code.code, fingerprint: hub.fingerprint);
    final mono = Theme.of(context).textTheme.titleMedium?.copyWith(
        fontFeatures: const [FontFeature.tabularFigures()], fontWeight: FontWeight.w700);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t['linkHubSteps']),
          const SizedBox(height: 16),
          Center(
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.all(12),
              child: QrImageView(data: info.toUri(), size: 240, backgroundColor: Colors.white),
            ),
          ),
          const SizedBox(height: 16),
          Row(children: [
            Text('${t['pairingCode']}: ', style: Theme.of(context).textTheme.titleMedium),
            Directionality(
                textDirection: TextDirection.ltr,
                child: Text(code.code,
                    style: mono?.copyWith(fontSize: 28, letterSpacing: 4))),
            const Spacer(),
            Text('${t['codeExpiresIn']} $mmss'),
            IconButton(
                tooltip: t['newCode'],
                onPressed: () => setState(hub.renewCode),
                icon: const Icon(Icons.refresh)),
          ]),
          const Divider(height: 28),
          Text(t['manualEntry'], style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${t['computerAddress']}: '),
            Expanded(
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: SelectableText(
                    _hosts!.map((h) => '$h:${hub.boundPort}').join('\n'),
                    style: mono),
              ),
            ),
          ]),
          const SizedBox(height: 6),
          Row(children: [
            Text('${t['securityCode']}: '),
            Directionality(
                textDirection: TextDirection.ltr,
                child: Text(shortFingerprint(hub.fingerprint), style: mono)),
          ]),
          Text(t['securityCodeHint'], style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          Row(children: [
            const Icon(Icons.shield_outlined, size: 18),
            const SizedBox(width: 6),
            Expanded(child: Text(t['firewallHint'], style: Theme.of(context).textTheme.bodySmall)),
          ]),
        ]),
      ),
    );
  }

  Widget _devicesCard() {
    final t = context.t;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t['pairedPhones'], style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (_devices.isEmpty) Text(t['noPairedPhones']),
          for (final d in _devices)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.smartphone,
                  color: SyncServer.isOnline(d) ? Colors.green.shade700 : Colors.grey),
              title: Text(d.name),
              subtitle: Text(SyncServer.isOnline(d)
                  ? t['connected']
                  : '${t['notConnected']} — ${t['lastSeen']}: ${_when(d.lastSeenAt)}'),
              trailing: TextButton(onPressed: () => _unlink(d), child: Text(t['unlink'])),
            ),
        ]),
      ),
    );
  }
}

String _when(DateTime? d) => d == null
    ? '—'
    : '${fmtDate(d)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

class _Notice extends StatelessWidget {
  const _Notice(
      {required this.icon, required this.color, required this.text, this.action, this.busy = false});
  final IconData icon;
  final Color color;
  final String text;
  final Widget? action;
  final bool busy;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              busy
                  ? const SizedBox(
                      width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(icon, color: color),
              const SizedBox(width: 10),
              Expanded(child: Text(text)),
            ]),
            if (action != null) ...[const SizedBox(height: 12), action!],
          ]),
        ),
      );
}

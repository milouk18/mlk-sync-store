/// Second screen for the customer (Windows): shop name, products bought,
/// quantities, prices, discounts, total, paid and change, a welcome / thank
/// you message, and promotion pictures when nobody is buying.
///
/// It runs as a second window of the app (`--customer-display`) that never
/// opens the shop's database: the cashier screen writes only what the
/// customer may see (no purchase prices, no profits) to a small file that
/// the display reads several times a second.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../domain/money.dart';
import 'window_mode.dart';

class DisplayLine {
  const DisplayLine(this.name, this.qty, this.unitCentimes, this.discountCentimes, this.totalCentimes);
  final String name;
  final int qty;
  final int unitCentimes;
  final int discountCentimes;
  final int totalCentimes;

  Map<String, Object?> toJson() => {'n': name, 'q': qty, 'u': unitCentimes, 'd': discountCentimes, 't': totalCentimes};

  static DisplayLine fromJson(Map j) => DisplayLine('${j['n']}', (j['q'] as num).toInt(), (j['u'] as num).toInt(),
      (j['d'] as num? ?? 0).toInt(), (j['t'] as num).toInt());
}

/// Everything the customer display shows — and nothing else.
class DisplayState {
  const DisplayState({
    this.lang = 'ar',
    this.shop = '',
    this.lines = const [],
    this.totalCentimes = 0,
    this.paidCentimes,
    this.changeCentimes = 0,
    this.thanks = false,
    this.promos = const [],
  });

  final String lang;
  final String shop;
  final List<DisplayLine> lines;
  final int totalCentimes;
  final int? paidCentimes;
  final int changeCentimes;

  /// Just paid: «thank you» with the change.
  final bool thanks;

  /// Pictures shown in turn when nobody is buying.
  final List<String> promos;

  Map<String, Object?> toJson() => {
        'lang': lang,
        'shop': shop,
        'lines': [for (final l in lines) l.toJson()],
        'total': totalCentimes,
        'paid': paidCentimes,
        'change': changeCentimes,
        'thanks': thanks,
        'promos': promos,
      };

  static DisplayState fromJson(Map j) => DisplayState(
        lang: '${j['lang'] ?? 'ar'}',
        shop: '${j['shop'] ?? ''}',
        lines: [for (final l in (j['lines'] as List? ?? const [])) DisplayLine.fromJson(l as Map)],
        totalCentimes: (j['total'] as num? ?? 0).toInt(),
        paidCentimes: (j['paid'] as num?)?.toInt(),
        changeCentimes: (j['change'] as num? ?? 0).toInt(),
        thanks: j['thanks'] == true,
        promos: [for (final p in (j['promos'] as List? ?? const [])) '$p'],
      );
}

Future<File> displayFile() async {
  final dir = await getApplicationSupportDirectory();
  return File('${dir.path}${Platform.pathSeparator}customer_display.json');
}

/// Writes the customer display file (cashier side), at most every 150 ms.
class DisplayFeed {
  DisplayFeed._();
  static final instance = DisplayFeed._();

  bool active = false;
  DisplayState? _pending;
  Timer? _timer;

  void publish(DisplayState s) {
    if (!active) return;
    _pending = s;
    _timer ??= Timer(const Duration(milliseconds: 150), () async {
      _timer = null;
      final p = _pending;
      if (p == null) return;
      try {
        final f = await displayFile();
        final tmp = File('${f.path}.tmp');
        await tmp.writeAsString(jsonEncode(p.toJson()), flush: true);
        await tmp.rename(f.path);
      } catch (_) {}
    });
  }

  /// Opens the display window (Windows). False elsewhere.
  Future<bool> open() async {
    if (!Platform.isWindows) return false;
    active = true;
    await Process.start(Platform.resolvedExecutable, ['--customer-display'], mode: ProcessStartMode.detached);
    return true;
  }
}

/// The display window's app.
class CustomerDisplayApp extends StatefulWidget {
  const CustomerDisplayApp({super.key});

  @override
  State<CustomerDisplayApp> createState() => _CustomerDisplayAppState();
}

class _CustomerDisplayAppState extends State<CustomerDisplayApp> {
  DisplayState state = const DisplayState();
  Timer? poll, slide;
  int promo = 0;
  String _last = '';
  bool full = false;

  @override
  void initState() {
    super.initState();
    setWindowTitle('MLK — Customer');
    poll = Timer.periodic(const Duration(milliseconds: 300), (_) => _read());
    slide = Timer.periodic(const Duration(seconds: 6), (_) {
      if (state.lines.isEmpty && state.promos.isNotEmpty) setState(() => promo = (promo + 1) % state.promos.length);
    });
    _read();
  }

  Future<void> _read() async {
    try {
      final text = await (await displayFile()).readAsString();
      if (text == _last) return;
      _last = text;
      final s = DisplayState.fromJson(jsonDecode(text) as Map);
      if (mounted) setState(() => state = s);
    } catch (_) {}
  }

  @override
  void dispose() {
    poll?.cancel();
    slide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rtl = state.lang == 'ar';
    String tr(String ar, String fr, String en) => rtl ? ar : (state.lang == 'en' ? en : fr);
    String dzd(int c) => formatDzd(c, state.lang);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Directionality(
        textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.f11): () {
              full = !full;
              setRealFullScreen(full);
            },
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              backgroundColor: const Color(0xFF0E1A16),
              body: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(state.shop.isEmpty ? 'MLK Sync Store' : state.shop,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 40, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 16),
                  Expanded(child: _body(tr, dzd)),
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(color: const Color(0xFF1E8E3E), borderRadius: BorderRadius.circular(20)),
                    child: Row(children: [
                      Text(tr('المجموع', 'Total', 'Total'),
                          style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w700)),
                      const Spacer(),
                      Text(dzd(state.totalCentimes),
                          style: const TextStyle(color: Colors.white, fontSize: 64, fontWeight: FontWeight.w900)),
                    ]),
                  ),
                  if (state.paidCentimes != null) ...[
                    const SizedBox(height: 12),
                    Row(children: [
                      Text('${tr('المدفوع', 'Payé', 'Paid')}: ${dzd(state.paidCentimes!)}',
                          style: const TextStyle(color: Colors.white70, fontSize: 28)),
                      const Spacer(),
                      if (state.changeCentimes > 0)
                        Text('${tr('الباقي لكم', 'À rendre', 'Change')}: ${dzd(state.changeCentimes)}',
                            style: const TextStyle(color: Color(0xFF7BE0A0), fontSize: 34, fontWeight: FontWeight.w800)),
                    ]),
                  ],
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(String Function(String, String, String) tr, String Function(int) dzd) {
    if (state.thanks) {
      return Center(
          child: Text(tr('شكرًا لزيارتكم', 'Merci de votre visite', 'Thank you for your visit'),
              style: const TextStyle(color: Colors.white, fontSize: 56, fontWeight: FontWeight.w800)));
    }
    if (state.lines.isEmpty) {
      if (state.promos.isNotEmpty) {
        final path = state.promos[promo % state.promos.length];
        return ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Image.file(File(path), fit: BoxFit.contain, errorBuilder: (_, __, ___) => const SizedBox()),
        );
      }
      return Center(
          child: Text(tr('مرحبًا بكم', 'Bienvenue', 'Welcome'),
              style: const TextStyle(color: Colors.white, fontSize: 64, fontWeight: FontWeight.w800)));
    }
    const style = TextStyle(color: Colors.white, fontSize: 26);
    return ListView(children: [
      for (final l in state.lines.reversed)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Colors.white12))),
          child: Row(children: [
            Expanded(child: Text(l.name, style: style.copyWith(fontWeight: FontWeight.w700))),
            Text('${l.qty} × ${dzd(l.unitCentimes)}', style: style.copyWith(color: Colors.white70)),
            if (l.discountCentimes > 0)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 16),
                child: Text('−${dzd(l.discountCentimes)}', style: style.copyWith(color: const Color(0xFFFFB74D))),
              ),
            SizedBox(width: 220, child: Text(dzd(l.totalCentimes), textAlign: TextAlign.end, style: style)),
          ]),
        ),
    ]);
  }
}

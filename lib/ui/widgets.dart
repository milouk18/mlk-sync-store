import 'dart:math';

import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/i18n.dart';

/// خلفية البرنامج القابلة للتخصيص
class AppBackground extends StatelessWidget {
  final Widget child;
  const AppBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final cs = Theme.of(context).colorScheme;
    return CustomPaint(
      painter: BgPainter(s.backgroundIndex, cs.primary, cs.tertiary, cs.surface),
      child: child,
    );
  }
}

class BgPainter extends CustomPainter {
  final int style;
  final Color primary;
  final Color tertiary;
  final Color surface;
  BgPainter(this.style, this.primary, this.tertiary, this.surface);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = surface);
    switch (style) {
      case 1:
        canvas.drawRect(
            rect,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [primary.withValues(alpha: 0.14), surface],
              ).createShader(rect));
      case 2:
        canvas.drawRect(
            rect,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  primary.withValues(alpha: 0.16),
                  surface,
                  tertiary.withValues(alpha: 0.14),
                ],
              ).createShader(rect));
      case 3:
        final paint = Paint()..color = primary.withValues(alpha: 0.13);
        for (double x = 12; x < size.width; x += 26) {
          for (double y = 12; y < size.height; y += 26) {
            canvas.drawCircle(Offset(x, y), 1.8, paint);
          }
        }
      case 4:
        for (var i = 0; i < 3; i++) {
          final path = Path();
          final base = size.height * (0.72 + i * 0.09);
          path.moveTo(0, base);
          for (double x = 0; x <= size.width; x += 8) {
            path.lineTo(x, base + sin(x / (90 + i * 30) + i) * (18 + i * 6));
          }
          path
            ..lineTo(size.width, size.height)
            ..lineTo(0, size.height)
            ..close();
          canvas.drawPath(
              path, Paint()..color = primary.withValues(alpha: 0.06 + i * 0.03));
        }
      case 5:
        final p1 = Paint()..color = primary.withValues(alpha: 0.10);
        final p2 = Paint()..color = tertiary.withValues(alpha: 0.10);
        canvas.drawCircle(Offset(size.width * 0.05, size.height * 0.1),
            size.shortestSide * 0.35, p1);
        canvas.drawCircle(Offset(size.width * 0.95, size.height * 0.9),
            size.shortestSide * 0.45, p2);
        canvas.drawCircle(Offset(size.width * 0.8, size.height * 0.15),
            size.shortestSide * 0.12, p1);
      default:
        break;
    }
  }

  @override
  bool shouldRepaint(BgPainter old) =>
      old.style != style ||
      old.primary != primary ||
      old.surface != surface ||
      old.tertiary != tertiary;
}

/// شعار MLK Sync Store
class MlkLogo extends StatelessWidget {
  final double size;
  const MlkLogo({super.key, this.size = 44});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [cs.primary, cs.tertiary],
        ),
        boxShadow: [
          BoxShadow(
              color: cs.primary.withValues(alpha: 0.35),
              blurRadius: 10,
              offset: const Offset(0, 4)),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.sync, color: Colors.white.withValues(alpha: 0.25), size: size * 0.9),
          Text('MLK',
              style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                  fontSize: size * 0.3,
                  letterSpacing: 0.5)),
        ],
      ),
    );
  }
}

/// عنوان الصفحة
class PageHeader extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  const PageHeader({super.key, required this.title, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(title,
                style: Theme.of(context)
                    .textTheme
                    .headlineSmall
                    ?.copyWith(fontWeight: FontWeight.bold)),
          ),
          ...actions,
        ],
      ),
    );
  }
}

class EmptyView extends StatelessWidget {
  final IconData icon;
  const EmptyView({super.key, this.icon = Icons.inbox_outlined});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 64, color: cs.outline),
          const SizedBox(height: 8),
          Text(tr('no_data'), style: TextStyle(color: cs.outline)),
        ],
      ),
    );
  }
}

Future<bool> confirmDelete(BuildContext context) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr('delete')),
      content: Text(tr('confirm_delete')),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c, false), child: Text(tr('cancel'))),
        FilledButton(
            onPressed: () => Navigator.pop(c, true), child: Text(tr('delete'))),
      ],
    ),
  );
  return r ?? false;
}

void toast(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));
}

double parseNum(String s) =>
    double.tryParse(s.trim().replaceAll(',', '.')) ?? 0;

String numText(double v) =>
    v == v.roundToDouble() ? v.toInt().toString() : v.toString();

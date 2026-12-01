import 'dart:io';

import 'package:flutter/material.dart';

import '../data/database.dart';
import 'theme.dart';

/// Ready-made backgrounds behind the app's screens.
enum BackgroundKind { none, mint, sand, sky, dusk, pattern, image }

/// How the app looks (Settings → Appearance). Saved in the `settings` table.
@immutable
class Appearance {
  const Appearance({
    this.mode = ThemeMode.light,
    this.paletteId = 'green',
    this.background = BackgroundKind.none,
    this.imagePath,
    this.imageDim = 0.55,
    this.textScale = 1.0,
  });

  final ThemeMode mode;
  final String paletteId;
  final BackgroundKind background;

  /// Copy of the chosen picture, inside the app's own folder.
  final String? imagePath;

  /// 0…0.9: how much the picture is covered, so text stays readable.
  final double imageDim;

  /// 0.9, 1.0, 1.15 or 1.3.
  final double textScale;

  AccentPalette get palette => AccentPalette.byId(paletteId);

  Appearance copyWith({
    ThemeMode? mode,
    String? paletteId,
    BackgroundKind? background,
    String? imagePath,
    double? imageDim,
    double? textScale,
  }) =>
      Appearance(
        mode: mode ?? this.mode,
        paletteId: paletteId ?? this.paletteId,
        background: background ?? this.background,
        imagePath: imagePath ?? this.imagePath,
        imageDim: imageDim ?? this.imageDim,
        textScale: textScale ?? this.textScale,
      );

  @override
  bool operator ==(Object other) =>
      other is Appearance &&
      other.mode == mode &&
      other.paletteId == paletteId &&
      other.background == background &&
      other.imagePath == imagePath &&
      other.imageDim == imageDim &&
      other.textScale == textScale;

  @override
  int get hashCode =>
      Object.hash(mode, paletteId, background, imagePath, imageDim, textScale);
}

/// The app's look, loaded at start and saved on every change.
class AppearanceController extends ValueNotifier<Appearance> {
  AppearanceController({AppDatabase? db, Appearance initial = const Appearance()})
      : _db = db,
        super(initial);

  final AppDatabase? _db;

  static const _mode = 'appearance.mode',
      _palette = 'appearance.palette',
      _bg = 'appearance.background',
      _image = 'appearance.image',
      _dim = 'appearance.dim',
      _scale = 'appearance.textScale';

  static Future<AppearanceController> load(AppDatabase db) async {
    T pick<T extends Enum>(List<T> values, String? name, T fallback) =>
        values.firstWhere((v) => v.name == name, orElse: () => fallback);
    final image = await db.readSetting(_image);
    var bg = pick(BackgroundKind.values, await db.readSetting(_bg), BackgroundKind.none);
    // The picture was removed from the device: back to no background.
    if (bg == BackgroundKind.image && (image == null || !File(image).existsSync())) {
      bg = BackgroundKind.none;
    }
    return AppearanceController(
      db: db,
      initial: Appearance(
        mode: pick(ThemeMode.values, await db.readSetting(_mode), ThemeMode.light),
        paletteId: AccentPalette.byId(await db.readSetting(_palette)).id,
        background: bg,
        imagePath: image,
        imageDim: (double.tryParse(await db.readSetting(_dim) ?? '') ?? 0.55).clamp(0.0, 0.9),
        textScale: (double.tryParse(await db.readSetting(_scale) ?? '') ?? 1.0).clamp(0.8, 1.4),
      ),
    );
  }

  @override
  set value(Appearance a) {
    if (a == value) return;
    super.value = a;
    final db = _db;
    if (db == null) return;
    db.writeSetting(_mode, a.mode.name);
    db.writeSetting(_palette, a.paletteId);
    db.writeSetting(_bg, a.background.name);
    if (a.imagePath != null) db.writeSetting(_image, a.imagePath!);
    db.writeSetting(_dim, a.imageDim.toStringAsFixed(2));
    db.writeSetting(_scale, a.textScale.toStringAsFixed(2));
  }

  void update(Appearance Function(Appearance a) change) => value = change(value);
}

/// Colors of a ready-made background, light and dark.
List<Color> backgroundColors(BackgroundKind kind, Brightness b) {
  final light = b == Brightness.light;
  return switch (kind) {
    BackgroundKind.mint => light
        ? const [Color(0xFFE9F6F0), Color(0xFFF7FBF9), Color(0xFFE3F1EA)]
        : const [Color(0xFF0E1F19), Color(0xFF111816), Color(0xFF0B2219)],
    BackgroundKind.sand => light
        ? const [Color(0xFFFBF3E4), Color(0xFFFFFBF4), Color(0xFFF5E9D3)]
        : const [Color(0xFF221B12), Color(0xFF16130F), Color(0xFF2A2013)],
    BackgroundKind.sky => light
        ? const [Color(0xFFE6F0FB), Color(0xFFF7FAFE), Color(0xFFDDEAF8)]
        : const [Color(0xFF0F1A2A), Color(0xFF0E141D), Color(0xFF14223A)],
    BackgroundKind.dusk => light
        ? const [Color(0xFFF1E9F7), Color(0xFFFBF7FD), Color(0xFFFBE9E4)]
        : const [Color(0xFF1C1427), Color(0xFF15111B), Color(0xFF2A1720)],
    _ => light
        ? const [Color(0xFFF6F8F7), Color(0xFFF6F8F7)]
        : const [Color(0xFF0F1513), Color(0xFF0F1513)],
  };
}

/// Paints the chosen background behind [child].
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.appearance, required this.child});

  final Appearance appearance;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final kind = appearance.background;
    if (kind == BackgroundKind.none) {
      return ColoredBox(color: Brand.ground, child: child);
    }
    Widget layer;
    if (kind == BackgroundKind.image && appearance.imagePath != null) {
      final scrim = (b == Brightness.light ? Colors.white : Colors.black)
          .withValues(alpha: appearance.imageDim);
      layer = Stack(fit: StackFit.expand, children: [
        Image.file(File(appearance.imagePath!),
            fit: BoxFit.cover,
            errorBuilder: (context, error, stack) => ColoredBox(color: Brand.ground)),
        ColoredBox(color: scrim),
      ]);
    } else if (kind == BackgroundKind.pattern) {
      layer = CustomPaint(
        painter: PatternPainter(
            ground: Brand.ground, line: Brand.primary.withValues(alpha: 0.07)),
      );
    } else {
      layer = DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: AlignmentDirectional.topStart,
            end: AlignmentDirectional.bottomEnd,
            colors: backgroundColors(kind, b),
          ),
        ),
      );
    }
    return Stack(fit: StackFit.expand, children: [
      Positioned.fill(child: IgnorePointer(child: layer)),
      child,
    ]);
  }
}

/// A quiet eight-pointed star lattice, in the color of the palette.
class PatternPainter extends CustomPainter {
  const PatternPainter({required this.ground, required this.line});
  final Color ground;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = ground);
    final p = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    const step = 56.0, r = 14.0;
    for (var y = 0.0; y < size.height + step; y += step) {
      for (var x = 0.0; x < size.width + step; x += step) {
        final c = Offset(x, y);
        canvas.drawRect(Rect.fromCenter(center: c, width: r * 2, height: r * 2), p);
        canvas.save();
        canvas.translate(c.dx, c.dy);
        canvas.rotate(0.785398); // 45°
        canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: r * 2, height: r * 2), p);
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(PatternPainter old) => old.ground != ground || old.line != line;
}

import 'package:flutter/material.dart';

/// One of the color sets the shop can choose (Settings → Appearance).
class AccentPalette {
  const AccentPalette(this.id, this.primary, this.primaryOnDark);

  /// Saved in the settings table.
  final String id;

  /// Main color on a light background (buttons, highlights, logo).
  final Color primary;

  /// Same color, lighter, used on a dark background.
  final Color primaryOnDark;

  static const green = AccentPalette('green', Color(0xFF0B6E4F), Color(0xFF3FB68B));
  static const all = <AccentPalette>[
    green,
    AccentPalette('blue', Color(0xFF1F5FAD), Color(0xFF6A9FE0)),
    AccentPalette('teal', Color(0xFF00737A), Color(0xFF3CB4BB)),
    AccentPalette('purple', Color(0xFF5B3E96), Color(0xFF9F86D6)),
    AccentPalette('maroon', Color(0xFF8C2F39), Color(0xFFD9707B)),
    AccentPalette('orange', Color(0xFFB4530A), Color(0xFFF0954D)),
    AccentPalette('slate', Color(0xFF37474F), Color(0xFF90A4AE)),
  ];

  static AccentPalette byId(String? id) =>
      all.firstWhere((p) => p.id == id, orElse: () => green);
}

/// Brand colors (design canvas, 30 Nov 2026). The first group follows the
/// chosen palette and the light/dark mode ([Brand.configure]); the second
/// group never changes.
abstract final class Brand {
  static Color primary = AccentPalette.green.primary;
  static Color ground = const Color(0xFFF6F8F7);
  static Color surface = Colors.white;
  static Color muted = const Color(0xFF5B6B64);
  static Color border = const Color(0xFFDCE4E0);

  static const accent = Color(0xFFE8A33D); // كهرماني
  static const ink = Color(0xFF10201A); // حبر داكن
  static const sidebarText = Color(0xFFC9D4CF);
  static const danger = Color(0xFFB3261E);

  static String _configured = 'green/light';

  /// Sets the changing colors; returns true when they changed.
  static bool configure(AccentPalette palette, Brightness brightness) {
    final key = '${palette.id}/${brightness.name}';
    if (key == _configured) return false;
    _configured = key;
    final light = brightness == Brightness.light;
    primary = light ? palette.primary : palette.primaryOnDark;
    ground = light ? const Color(0xFFF6F8F7) : const Color(0xFF0F1513);
    surface = light ? Colors.white : const Color(0xFF1A2320);
    muted = light ? const Color(0xFF5B6B64) : const Color(0xFF9DB0A7);
    border = light ? const Color(0xFFDCE4E0) : const Color(0xFF2F3C37);
    return true;
  }
}

ThemeData buildTheme(Brightness brightness,
    {String? fontFamily, AccentPalette palette = AccentPalette.green}) {
  final light = brightness == Brightness.light;
  final primary = light ? palette.primary : palette.primaryOnDark;
  final base = ColorScheme.fromSeed(seedColor: palette.primary, brightness: brightness);
  final scheme = light
      ? base.copyWith(
          primary: primary,
          onPrimary: Colors.white,
          secondary: Brand.accent,
          onSecondary: Brand.ink,
          error: Brand.danger,
          surface: Colors.white,
          onSurface: Brand.ink,
          outlineVariant: const Color(0xFFDCE4E0),
        )
      : base.copyWith(
          primary: primary,
          onPrimary: Brand.ink,
          secondary: Brand.accent,
          onSecondary: Brand.ink,
          surface: const Color(0xFF1A2320),
          outlineVariant: const Color(0xFF2F3C37),
        );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: fontFamily,
    colorScheme: scheme,
    scaffoldBackgroundColor: light ? const Color(0xFFF6F8F7) : const Color(0xFF0F1513),
    cardTheme: CardThemeData(
      color: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: light ? 0.5 : 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(44, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
  );
}

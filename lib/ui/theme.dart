import 'package:flutter/material.dart';

/// Approved brand colors (design canvas, 30 Nov 2026).
abstract final class Brand {
  static const primary = Color(0xFF0B6E4F); // أخضر هادئ
  static const accent = Color(0xFFE8A33D); // كهرماني
  static const ink = Color(0xFF10201A); // حبر داكن
  static const ground = Color(0xFFF6F8F7);
  static const muted = Color(0xFF5B6B64);
  static const border = Color(0xFFDCE4E0);
  static const sidebarText = Color(0xFFC9D4CF);
  static const danger = Color(0xFFB3261E);
}

ThemeData buildTheme(Brightness brightness, {String? fontFamily}) {
  final light = brightness == Brightness.light;
  final base = ColorScheme.fromSeed(
    seedColor: Brand.primary,
    brightness: brightness,
  );
  final scheme = light
      ? base.copyWith(
          primary: Brand.primary,
          onPrimary: Colors.white,
          secondary: Brand.accent,
          onSecondary: Brand.ink,
          error: Brand.danger,
          surface: Colors.white,
          onSurface: Brand.ink,
          outlineVariant: Brand.border,
        )
      : base.copyWith(secondary: Brand.accent, onSecondary: Brand.ink);

  return ThemeData(
    useMaterial3: true,
    fontFamily: fontFamily,
    colorScheme: scheme,
    scaffoldBackgroundColor: light ? Brand.ground : null,
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: light ? Colors.white : null,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: light ? Brand.border : scheme.outline),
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

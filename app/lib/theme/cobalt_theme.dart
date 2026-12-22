import 'package:flutter/material.dart';
import 'cobalt_tokens.dart';

/// Typography and Material ThemeData for the Cobalt Instrument UI.
class CobaltText {
  CobaltText._();

  static const List<FontFeature> _tabular = [FontFeature.tabularFigures()];

  static TextStyle mono({
    double size = 12,
    FontWeight weight = FontWeight.w500,
    Color color = CobaltColors.textPrimary,
    double? height,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: 'monospace',
      fontSize: size,
      fontWeight: weight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
      fontFeatures: _tabular,
    );
  }

  static TextStyle ui({
    double size = 12,
    FontWeight weight = FontWeight.w500,
    Color color = CobaltColors.textPrimary,
    double? height,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontSize: size,
      fontWeight: weight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
    );
  }

  static TextStyle eyebrow({
    Color color = CobaltColors.textMuted,
    double size = 11,
  }) {
    return TextStyle(
      fontSize: size,
      fontWeight: FontWeight.w500,
      letterSpacing: 1.0,
      color: color,
    );
  }
}

ThemeData buildCobaltTheme() {
  final base = ThemeData.dark(useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: CobaltColors.canvas,
    canvasColor: CobaltColors.canvas,
    colorScheme: const ColorScheme.dark(
      surface: CobaltColors.surface,
      primary: CobaltColors.planned,
      secondary: CobaltColors.remote,
      tertiary: CobaltColors.office,
      error: CobaltColors.danger,
      onSurface: CobaltColors.textPrimary,
    ),
    dividerColor: CobaltColors.hairline,
    splashColor: Colors.white.withValues(alpha: 0.05),
    highlightColor: Colors.white.withValues(alpha: 0.03),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: CobaltColors.surface,
      modalBackgroundColor: CobaltColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(CobaltRadii.xxl),
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: CobaltColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(CobaltRadii.xl),
        side: const BorderSide(color: CobaltColors.hairline),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: CobaltColors.elevated.withValues(alpha: 0.85),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(CobaltRadii.md),
        borderSide: const BorderSide(color: CobaltColors.hairline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(CobaltRadii.md),
        borderSide: const BorderSide(color: CobaltColors.hairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(CobaltRadii.md),
        borderSide: const BorderSide(color: CobaltColors.planned),
      ),
      hintStyle: const TextStyle(color: CobaltColors.textDim, fontSize: 12),
      labelStyle: const TextStyle(color: CobaltColors.textMuted, fontSize: 11),
    ),
    textTheme: base.textTheme.apply(
      bodyColor: CobaltColors.textPrimary,
      displayColor: CobaltColors.textPrimary,
    ),
  );
}

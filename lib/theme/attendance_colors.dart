import 'package:flutter/material.dart';

/// Shared theme-aware color tokens for Attendance cards across the app.
///
/// Ensures high contrast, crisp surface separation, and clean tonal washes
/// across all light themes (Default, Linen, Sage, Chalk, Petal, Chrome, and
/// custom seed themes) while preserving dark-mode appearance.
class AttendanceColors {
  const AttendanceColors._();

  static bool isDark(ColorScheme cs) => cs.brightness == Brightness.dark;

  /// Safe / on-track green (> 75% or above target).
  static Color safe(ColorScheme cs) =>
      isDark(cs) ? const Color(0xFF10B981) : const Color(0xFF047857);

  /// Recoverable / warning amber (65% - 75%).
  static Color warning(ColorScheme cs) =>
      isDark(cs) ? const Color(0xFFF59E0B) : const Color(0xFFB45309);

  /// Critical / danger red (< 65% or error state).
  static Color critical(ColorScheme cs) =>
      isDark(cs) ? const Color(0xFFEF4444) : const Color(0xFFC81E1E);

  /// 3-tier status color for attendance percentage cards.
  static Color statusForPercentage(
    ColorScheme cs,
    double value, {
    bool coloredMode = true,
    Color? fallback,
  }) {
    if (value <= 0) {
      return fallback ?? cs.primary;
    }
    if (!coloredMode) {
      return fallback ?? cs.primary;
    }
    if (value < 65) return critical(cs);
    if (value <= 75) return warning(cs);
    return safe(cs);
  }

  /// 4-tier status color used by Home Attendance Card variants.
  static Color tierColor(
    ColorScheme cs,
    double? pct, {
    double targetRatio = 0.75,
    bool colorByPercentage = true,
  }) {
    if (!colorByPercentage || pct == null || pct <= 0) {
      return cs.primary;
    }
    final dark = isDark(cs);
    final target = (targetRatio * 100).roundToDouble();
    if (pct >= target) {
      return dark ? const Color(0xFF34D399) : const Color(0xFF047857);
    }
    if (pct >= target - 5) {
      return dark ? const Color(0xFFFACC15) : const Color(0xFFA16207);
    }
    if (pct >= target - 10) {
      return dark ? const Color(0xFFFB923C) : const Color(0xFFC2410C);
    }
    return dark ? const Color(0xFFF87171) : const Color(0xFFC81E1E);
  }

  /// Luminous card background in light mode (prevents muddy pastel clash
  /// when semantic badges or gradients are layered on tinted themes), while
  /// keeping dark-mode card surfaces unchanged.
  static Color cardSurface(ColorScheme cs, {Color? darkSurface}) {
    if (isDark(cs)) {
      return darkSurface ?? cs.surfaceContainer;
    }
    return Color.lerp(cs.surfaceContainerLowest, cs.surfaceContainer, 0.36)!;
  }

  /// Crisp hairline border for attendance cards.
  static Color cardBorderColor(
    ColorScheme cs, {
    bool isClassic = true,
    Color? customBorder,
  }) {
    final base = customBorder ?? cs.outlineVariant;
    if (isDark(cs)) {
      return base.withValues(alpha: isClassic ? 0.35 : 0.18);
    }
    return base.withValues(alpha: isClassic ? 0.45 : 0.32);
  }

  /// Subtle ambient elevation shadow for light-mode cards.
  static List<BoxShadow> cardShadow(ColorScheme cs) {
    if (isDark(cs)) return const <BoxShadow>[];
    return [
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.035),
        blurRadius: 12,
        offset: const Offset(0, 4),
        spreadRadius: -2,
      ),
    ];
  }

  /// Clean, un-muddied pill / icon container background.
  /// In light mode, blends over [cs.surfaceContainerLowest] so semantic tints
  /// stay pure regardless of the underlying theme hue.
  static Color badgeFill(
    ColorScheme cs,
    Color accent, {
    double darkAlpha = 0.14,
    double lightAlpha = 0.11,
  }) {
    if (isDark(cs)) {
      return accent.withValues(alpha: darkAlpha);
    }
    return Color.alphaBlend(
      accent.withValues(alpha: lightAlpha),
      cs.surfaceContainerLowest,
    );
  }

  /// Progress bar track color with clear contrast against [cardSurface].
  static Color progressTrack(
    ColorScheme cs,
    Color accent, {
    bool isClassic = true,
    Color? darkTrack,
  }) {
    if (isDark(cs)) {
      return darkTrack ??
          (isClassic ? cs.surfaceContainerLowest : cs.surfaceContainerHighest);
    }
    final neutralTrack = Color.lerp(
      cs.surfaceContainerLowest,
      cs.surfaceContainerHigh,
      0.52,
    )!;
    return Color.alphaBlend(accent.withValues(alpha: 0.10), neutralTrack);
  }

  /// Hero card gradient stops.
  /// In light mode, uses opaque luminous stops so the gradient never bleeds
  /// unevenly into the scaffold or turns muddy across hue pairs.
  static List<Color> heroGradientColors(
    ColorScheme cs,
    Color accent, {
    Color? darkStart,
  }) {
    if (isDark(cs)) {
      return [
        darkStart ?? cs.surfaceContainer,
        accent.withValues(alpha: 0.18),
      ];
    }
    return [
      Color.lerp(cs.surfaceContainerLowest, cs.surfaceContainer, 0.30)!,
      Color.alphaBlend(
        accent.withValues(alpha: 0.11),
        cs.surfaceContainerLowest,
      ),
    ];
  }

  /// Hero card border color harmonized with the hero accent in light mode.
  static Color heroBorderColor(
    ColorScheme cs,
    Color accent, {
    Color? darkBorder,
  }) {
    if (isDark(cs)) {
      return (darkBorder ?? cs.outlineVariant).withValues(alpha: 0.8);
    }
    return Color.lerp(
      cs.outlineVariant.withValues(alpha: 0.55),
      accent.withValues(alpha: 0.40),
      0.45,
    )!;
  }
}

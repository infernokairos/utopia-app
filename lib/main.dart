import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:app_links/app_links.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;
import 'package:shared_preferences/shared_preferences.dart';
import 'firebase_options.dart';

import 'providers/delve_controller.dart';
import 'services/appearance_prefs.dart';
import 'services/attendance_card_tip_service.dart';
import 'services/cache_service.dart';
import 'services/chat_service.dart';
import 'services/do_you_know_service.dart';
import 'services/notification_service.dart';
import 'services/platform_support.dart';
import 'screens/app_shell.dart';
import 'screens/delve/delve_shell.dart';
import 'screens/focus_screen.dart';
import 'screens/join_class_screen.dart';
import 'screens/login_screen.dart';
import 'screens/suspended_account_screen.dart';
import 'services/focus_supabase_service.dart';
import 'services/moderation_service.dart';
import 'services/quick_auth_service.dart';
import 'services/role_service.dart';

import 'screens/academic_resource_detail_screen.dart';
import 'screens/event_details_screen.dart';
import 'services/academics_service.dart';
import 'widgets/m3_expressive_shape_loader.dart';
import 'services/event_service.dart';
import 'theme/m3_expressive_theme.dart';
import 'widgets/app_motion.dart';
import 'widgets/home_attendance_cards.dart';
import 'widgets/post_login_handoff.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
late final Future<AppInitializationState> appInitialization;
SupabaseClient get supabase => Supabase.instance.client;

class AppInitializationState {
  const AppInitializationState({
    required this.firebaseReady,
    this.blockingMessage,
  });

  final bool firebaseReady;
  final String? blockingMessage;
}

class AppTheme {
  const AppTheme({
    required this.key,
    required this.accentId,
    required this.label,
    required this.description,
    required this.colorScheme,
    required this.mermaidPrimary,
    required this.mermaidBackground,
    required this.mermaidLine,
  });

  final String key;
  final String accentId;
  final String label;
  final String description;
  final ColorScheme colorScheme;
  final String mermaidPrimary;
  final String mermaidBackground;
  final String mermaidLine;

  factory AppTheme.fromSeed({
    required String key,
    required String accentId,
    required String label,
    required String description,
    required Color seedColor,
    required Brightness brightness,
    DynamicSchemeVariant variant = DynamicSchemeVariant.tonalSpot,
  }) {
    final base = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: brightness,
      dynamicSchemeVariant: variant,
    );
    final cs = _enhanceContrast(
      base,
      isNeutral: variant == DynamicSchemeVariant.neutral,
    );
    String toHex(Color c) {
      final rgb = c.toARGB32() & 0x00FFFFFF;
      return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
    }

    return AppTheme(
      key: key,
      accentId: accentId,
      label: label,
      description: description,
      colorScheme: cs,
      mermaidPrimary: toHex(cs.primary),
      mermaidBackground: toHex(cs.surfaceContainer),
      mermaidLine: toHex(cs.onSurface),
    );
  }

  static Color _shiftHsl(
    Color color, {
    double? lightness,
    double? minLightness,
    double? maxLightness,
    double satBoost = 0.0,
    double? maxSat,
  }) {
    final hsl = HSLColor.fromColor(color);
    var s = hsl.saturation;
    if (satBoost > 0 && s > 0.05) {
      s = (s + (1.0 - s) * satBoost).clamp(0.0, maxSat ?? 0.94);
    } else if (maxSat != null && s > maxSat) {
      s = maxSat;
    }
    var l = lightness ?? hsl.lightness;
    if (minLightness != null && l < minLightness) l = minLightness;
    if (maxLightness != null && l > maxLightness) l = maxLightness;
    return hsl
        .withSaturation(s.clamp(0.0, 1.0))
        .withLightness(l.clamp(0.0, 1.0))
        .toColor();
  }

  static double _contrastRatio(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
  }

  static Color _ensureContrastOn(
    Color fg,
    Color bg, {
    required double minRatio,
    required bool lighten,
  }) {
    var hsl = HSLColor.fromColor(fg);
    for (var i = 0; i < 24; i++) {
      final candidate = hsl.toColor();
      if (_contrastRatio(candidate, bg) >= minRatio) {
        return candidate;
      }
      final nextL = lighten
          ? (hsl.lightness + 0.03).clamp(0.0, 0.98)
          : (hsl.lightness - 0.03).clamp(0.06, 1.0);
      if (nextL == hsl.lightness) break;
      hsl = hsl.withLightness(nextL);
    }
    return hsl.toColor();
  }

  static Color _onColorFor(Color bg, {required double satCap}) {
    final darkCandidate = _shiftHsl(bg, lightness: 0.08, maxSat: satCap);
    final lightCandidate = _shiftHsl(bg, lightness: 0.97, maxSat: 0.14);
    return _contrastRatio(darkCandidate, bg) >=
            _contrastRatio(lightCandidate, bg)
        ? darkCandidate
        : lightCandidate;
  }

  static ColorScheme _enhanceContrast(
    ColorScheme cs, {
    required bool isNeutral,
  }) {
    if (cs.brightness == Brightness.dark) {
      final primaryBoost = isNeutral ? 0.0 : 0.22;
      final secondaryBoost = isNeutral ? 0.0 : 0.14;
      final tertiaryBoost = isNeutral ? 0.0 : 0.18;

      final cardSurface = _shiftHsl(
        cs.surfaceContainer,
        lightness: 0.128,
        maxSat: 0.22,
      );
      final primary = _ensureContrastOn(
        _shiftHsl(
          cs.primary,
          satBoost: primaryBoost,
          minLightness: 0.67,
          maxLightness: 0.77,
          maxSat: isNeutral ? 0.26 : 0.92,
        ),
        cardSurface,
        minRatio: 5.5,
        lighten: true,
      );
      final secondary = _ensureContrastOn(
        _shiftHsl(
          cs.secondary,
          satBoost: secondaryBoost,
          minLightness: 0.71,
          maxLightness: 0.80,
          maxSat: isNeutral ? 0.20 : 0.72,
        ),
        cardSurface,
        minRatio: 4.8,
        lighten: true,
      );
      final tertiary = _ensureContrastOn(
        _shiftHsl(
          cs.tertiary,
          satBoost: tertiaryBoost,
          minLightness: 0.69,
          maxLightness: 0.79,
          maxSat: isNeutral ? 0.24 : 0.85,
        ),
        cardSurface,
        minRatio: 4.8,
        lighten: true,
      );

      final primaryContainer = _shiftHsl(
        cs.primaryContainer,
        satBoost: primaryBoost,
        lightness: 0.255,
        maxSat: isNeutral ? 0.22 : 0.85,
      );
      final secondaryContainer = _shiftHsl(
        cs.secondaryContainer,
        satBoost: secondaryBoost,
        lightness: 0.205,
        maxSat: isNeutral ? 0.18 : 0.58,
      );
      final tertiaryContainer = _shiftHsl(
        cs.tertiaryContainer,
        satBoost: tertiaryBoost,
        lightness: 0.24,
        maxSat: isNeutral ? 0.20 : 0.75,
      );

      return cs.copyWith(
        primary: primary,
        onPrimary: _onColorFor(primary, satCap: 0.65),
        primaryContainer: primaryContainer,
        onPrimaryContainer: _ensureContrastOn(
          _shiftHsl(
            cs.onPrimaryContainer,
            satBoost: isNeutral ? 0.0 : 0.10,
            lightness: 0.94,
            maxSat: 0.90,
          ),
          primaryContainer,
          minRatio: 5.5,
          lighten: true,
        ),
        secondary: secondary,
        onSecondary: _onColorFor(secondary, satCap: 0.50),
        secondaryContainer: secondaryContainer,
        onSecondaryContainer: _ensureContrastOn(
          _shiftHsl(
            cs.onSecondaryContainer,
            lightness: 0.92,
            maxSat: 0.70,
          ),
          secondaryContainer,
          minRatio: 5.0,
          lighten: true,
        ),
        tertiary: tertiary,
        onTertiary: _onColorFor(tertiary, satCap: 0.55),
        tertiaryContainer: tertiaryContainer,
        onTertiaryContainer: _ensureContrastOn(
          _shiftHsl(
            cs.onTertiaryContainer,
            lightness: 0.92,
            maxSat: 0.80,
          ),
          tertiaryContainer,
          minRatio: 5.0,
          lighten: true,
        ),
        error: _shiftHsl(
          cs.error,
          satBoost: 0.12,
          minLightness: 0.73,
          maxLightness: 0.80,
        ),
        errorContainer: _shiftHsl(
          cs.errorContainer,
          satBoost: 0.10,
          lightness: 0.25,
        ),
        onErrorContainer: _shiftHsl(cs.onErrorContainer, lightness: 0.94),
        surface: _shiftHsl(cs.surface, lightness: 0.050, maxSat: 0.22),
        onSurface: _shiftHsl(cs.onSurface, lightness: 0.955, maxSat: 0.10),
        onSurfaceVariant: _shiftHsl(
          cs.onSurfaceVariant,
          lightness: 0.745,
          maxSat: 0.16,
        ),
        surfaceDim: _shiftHsl(cs.surfaceDim, lightness: 0.042, maxSat: 0.22),
        surfaceBright: _shiftHsl(
          cs.surfaceBright,
          lightness: 0.255,
          maxSat: 0.22,
        ),
        surfaceContainerLowest: _shiftHsl(
          cs.surfaceContainerLowest,
          lightness: 0.030,
          maxSat: 0.22,
        ),
        surfaceContainerLow: _shiftHsl(
          cs.surfaceContainerLow,
          lightness: 0.074,
          maxSat: 0.22,
        ),
        surfaceContainer: cardSurface,
        surfaceContainerHigh: _shiftHsl(
          cs.surfaceContainerHigh,
          lightness: 0.172,
          maxSat: 0.22,
        ),
        surfaceContainerHighest: _shiftHsl(
          cs.surfaceContainerHighest,
          lightness: 0.220,
          maxSat: 0.22,
        ),
        outline: _shiftHsl(cs.outline, lightness: 0.60, maxSat: 0.18),
        outlineVariant: _shiftHsl(
          cs.outlineVariant,
          lightness: 0.32,
          maxSat: 0.20,
        ),
      );
    }

    final primaryBoost = isNeutral ? 0.0 : 0.14;
    final secondaryBoost = isNeutral ? 0.0 : 0.10;
    final tertiaryBoost = isNeutral ? 0.0 : 0.12;

    final cardSurface = _shiftHsl(
      cs.surfaceContainer,
      lightness: 0.916,
      maxSat: 0.22,
    );
    final primary = _ensureContrastOn(
      _shiftHsl(
        cs.primary,
        satBoost: primaryBoost,
        minLightness: 0.30,
        maxLightness: 0.40,
        maxSat: isNeutral ? 0.26 : 0.90,
      ),
      cardSurface,
      minRatio: 4.8,
      lighten: false,
    );
    final secondary = _ensureContrastOn(
      _shiftHsl(
        cs.secondary,
        satBoost: secondaryBoost,
        minLightness: 0.32,
        maxLightness: 0.42,
        maxSat: isNeutral ? 0.20 : 0.70,
      ),
      cardSurface,
      minRatio: 4.6,
      lighten: false,
    );
    final tertiary = _ensureContrastOn(
      _shiftHsl(
        cs.tertiary,
        satBoost: tertiaryBoost,
        minLightness: 0.31,
        maxLightness: 0.41,
        maxSat: isNeutral ? 0.22 : 0.82,
      ),
      cardSurface,
      minRatio: 4.6,
      lighten: false,
    );

    final primaryContainer = _shiftHsl(
      cs.primaryContainer,
      satBoost: isNeutral ? 0.0 : 0.12,
      lightness: 0.865,
      maxSat: isNeutral ? 0.20 : 0.85,
    );
    final secondaryContainer = _shiftHsl(
      cs.secondaryContainer,
      satBoost: isNeutral ? 0.0 : 0.08,
      lightness: 0.875,
      maxSat: isNeutral ? 0.18 : 0.60,
    );
    final tertiaryContainer = _shiftHsl(
      cs.tertiaryContainer,
      satBoost: isNeutral ? 0.0 : 0.10,
      lightness: 0.87,
      maxSat: isNeutral ? 0.20 : 0.72,
    );

    return cs.copyWith(
      primary: primary,
      onPrimary: _onColorFor(primary, satCap: 0.55),
      primaryContainer: primaryContainer,
      onPrimaryContainer: _ensureContrastOn(
        _shiftHsl(
          cs.onPrimaryContainer,
          lightness: 0.14,
          maxSat: 0.75,
        ),
        primaryContainer,
        minRatio: 5.5,
        lighten: false,
      ),
      secondary: secondary,
      onSecondary: _onColorFor(secondary, satCap: 0.45),
      secondaryContainer: secondaryContainer,
      onSecondaryContainer: _ensureContrastOn(
        _shiftHsl(
          cs.onSecondaryContainer,
          lightness: 0.15,
          maxSat: 0.65,
        ),
        secondaryContainer,
        minRatio: 5.0,
        lighten: false,
      ),
      tertiary: tertiary,
      onTertiary: _onColorFor(tertiary, satCap: 0.50),
      tertiaryContainer: tertiaryContainer,
      onTertiaryContainer: _ensureContrastOn(
        _shiftHsl(
          cs.onTertiaryContainer,
          lightness: 0.15,
          maxSat: 0.70,
        ),
        tertiaryContainer,
        minRatio: 5.0,
        lighten: false,
      ),
      surface: _shiftHsl(cs.surface, lightness: 0.975, maxSat: 0.22),
      onSurface: _shiftHsl(cs.onSurface, lightness: 0.095, maxSat: 0.14),
      onSurfaceVariant: _shiftHsl(
        cs.onSurfaceVariant,
        lightness: 0.305,
        maxSat: 0.18,
      ),
      surfaceDim: _shiftHsl(cs.surfaceDim, lightness: 0.865, maxSat: 0.22),
      surfaceBright: const Color(0xFFFFFFFF),
      surfaceContainerLowest: const Color(0xFFFFFFFF),
      surfaceContainerLow: _shiftHsl(
        cs.surfaceContainerLow,
        lightness: 0.950,
        maxSat: 0.22,
      ),
      surfaceContainer: cardSurface,
      surfaceContainerHigh: _shiftHsl(
        cs.surfaceContainerHigh,
        lightness: 0.880,
        maxSat: 0.22,
      ),
      surfaceContainerHighest: _shiftHsl(
        cs.surfaceContainerHighest,
        lightness: 0.842,
        maxSat: 0.22,
      ),
      outline: _shiftHsl(cs.outline, lightness: 0.44, maxSat: 0.18),
      outlineVariant: _shiftHsl(
        cs.outlineVariant,
        lightness: 0.735,
        maxSat: 0.20,
      ),
    );
  }

  bool get isDark => colorScheme.brightness == Brightness.dark;
  Color get bg => colorScheme.surfaceContainerLowest;
  Color get surface => colorScheme.surfaceContainerLow;
  Color get card => colorScheme.surfaceContainer;
  Color get border => colorScheme.outlineVariant;
  Color get text => colorScheme.onSurface;
  Color get sub => colorScheme.onSurfaceVariant;
  Color get dim => colorScheme.outline;
  Color get primary => colorScheme.primary;
  Color get teal => colorScheme.tertiary;
  Color get red => colorScheme.error;
  Color get green => isDark ? const Color(0xFF66DBA4) : const Color(0xFF006C45);
  Color get peach => colorScheme.tertiary;
  Color get blue => isDark ? const Color(0xFF82CFFF) : const Color(0xFF006594);
  Color get gold => isDark ? const Color(0xFFE7C349) : const Color(0xFF715C00);
  Color get sky => isDark ? const Color(0xFFA4CDDE) : const Color(0xFF3C6473);
  Color get lavender => colorScheme.primary;
  Color get gray => colorScheme.onSurfaceVariant;

  Color get mdH1 => colorScheme.onSurface;
  Color get mdH2 => colorScheme.onSurface;
  Color get mdH3 => colorScheme.onSurfaceVariant;
  Color get mdBold => colorScheme.primary;
  Color get mdItalic => colorScheme.tertiary;
  Color get mdCode => colorScheme.primary;
  Color get mdLink => colorScheme.primary;
  Color get mdBlockquote => colorScheme.onSurfaceVariant;
  Color get mdDel => colorScheme.outline;
}

// ─────────────────────────────────────────────────────────────────────────────
// Exact Interceptor Material 3 Token Themes (5 accents × Dark & Light)
// ─────────────────────────────────────────────────────────────────────────────

const _interceptorDefaultDark = AppTheme(
  key: 'interceptor-default-dark',
  accentId: 'default',
  label: 'Default',
  description: 'Canonical Material 3 dark',
  mermaidPrimary: '#D0BCFF',
  mermaidBackground: '#201D29',
  mermaidLine: '#F4EFF9',
  colorScheme: ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFFD0BCFF),
    onPrimary: Color(0xFF2A1163),
    primaryContainer: Color(0xFF563B99),
    onPrimaryContainer: Color(0xFFF3EBFF),
    secondary: Color(0xFFD4C8E8),
    onSecondary: Color(0xFF2C243C),
    secondaryContainer: Color(0xFF433B57),
    onSecondaryContainer: Color(0xFFEEE6FC),
    tertiary: Color(0xFFF6B9CC),
    onTertiary: Color(0xFF461D2B),
    tertiaryContainer: Color(0xFF6E3D4F),
    onTertiaryContainer: Color(0xFFFFE0EA),
    error: Color(0xFFF4B4B0),
    onError: Color(0xFF58100C),
    errorContainer: Color(0xFF8C1D18),
    onErrorContainer: Color(0xFFFCE4E2),
    surface: Color(0xFF0E0C13),
    onSurface: Color(0xFFF4EFF9),
    onSurfaceVariant: Color(0xFFC5BDD1),
    surfaceDim: Color(0xFF0B0A10),
    surfaceBright: Color(0xFF3E384D),
    surfaceContainerLowest: Color(0xFF08070B),
    surfaceContainerLow: Color(0xFF14121B),
    surfaceContainer: Color(0xFF201D29),
    surfaceContainerHigh: Color(0xFF2B2737),
    surfaceContainerHighest: Color(0xFF373245),
    outline: Color(0xFFA098AE),
    outlineVariant: Color(0xFF564F65),
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: Color(0xFFF4EFF9),
    onInverseSurface: Color(0xFF2E2C33),
    inversePrimary: Color(0xFF5D42A1),
  ),
);

const _interceptorDefaultLight = AppTheme(
  key: 'interceptor-default-light',
  accentId: 'default',
  label: 'Default',
  description: 'Canonical Material 3 light',
  mermaidPrimary: '#5D42A1',
  mermaidBackground: '#EAE1F3',
  mermaidLine: '#17141D',
  colorScheme: ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF5D42A1),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFE6D6FF),
    onPrimaryContainer: Color(0xFF1D0056),
    secondary: Color(0xFF5D546E),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFE5DAF6),
    onSecondaryContainer: Color(0xFF1B1629),
    tertiary: Color(0xFF7B4B5C),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFFFD6E3),
    onTertiaryContainer: Color(0xFF300D1B),
    error: Color(0xFFB3261E),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFF9DEDC),
    onErrorContainer: Color(0xFF410E0B),
    surface: Color(0xFFFCF9FF),
    onSurface: Color(0xFF17141D),
    onSurfaceVariant: Color(0xFF494354),
    surfaceDim: Color(0xFFD7CEE6),
    surfaceBright: Color(0xFFFFFFFF),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFF3EDF9),
    surfaceContainer: Color(0xFFEAE1F3),
    surfaceContainerHigh: Color(0xFFE1D6ED),
    surfaceContainerHighest: Color(0xFFD7CBE6),
    outline: Color(0xFF746E80),
    outlineVariant: Color(0xFFC0B6CE),
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: Color(0xFF2E2C33),
    onInverseSurface: Color(0xFFF4EFF4),
    inversePrimary: Color(0xFFD0BCFF),
  ),
);

const _interceptorEmeraldDark = AppTheme(
  key: 'interceptor-emerald-dark',
  accentId: 'emerald',
  label: 'Emerald Forest',
  description: 'Organic botanical dark',
  mermaidPrimary: '#66DBA4',
  mermaidBackground: '#162A1F',
  mermaidLine: '#E0EBE3',
  colorScheme: ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFF66DBA4),
    onPrimary: Color(0xFF003822),
    primaryContainer: Color(0xFF005234),
    onPrimaryContainer: Color(0xFF84F8BF),
    secondary: Color(0xFFB3CCBB),
    onSecondary: Color(0xFF1F3529),
    secondaryContainer: Color(0xFF354C3E),
    onSecondaryContainer: Color(0xFFCFE8D7),
    tertiary: Color(0xFFA4CDDE),
    onTertiary: Color(0xFF063543),
    tertiaryContainer: Color(0xFF234C5A),
    onTertiaryContainer: Color(0xFFC0E9FA),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    errorContainer: Color(0xFF93000A),
    onErrorContainer: Color(0xFFFFDAD6),
    surface: Color(0xFF09160F),
    onSurface: Color(0xFFE0EBE3),
    onSurfaceVariant: Color(0xFFBFC9C1),
    surfaceDim: Color(0xFF09160F),
    surfaceBright: Color(0xFF334338),
    surfaceContainerLowest: Color(0xFF050E09),
    surfaceContainerLow: Color(0xFF102017),
    surfaceContainer: Color(0xFF162A1F),
    surfaceContainerHigh: Color(0xFF1E3527),
    surfaceContainerHighest: Color(0xFF284132),
    outline: Color(0xFF8A938C),
    outlineVariant: Color(0xFF404943),
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: Color(0xFFE0EBE3),
    onInverseSurface: Color(0xFF2B332D),
    inversePrimary: Color(0xFF006C45),
  ),
);

const _interceptorEmeraldLight = AppTheme(
  key: 'interceptor-emerald-light',
  accentId: 'emerald',
  label: 'Emerald Forest',
  description: 'Organic botanical light',
  mermaidPrimary: '#006C45',
  mermaidBackground: '#E4EFE7',
  mermaidLine: '#161D18',
  colorScheme: ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF006C45),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFF84F8BF),
    onPrimaryContainer: Color(0xFF002113),
    secondary: Color(0xFF4C6354),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFCFE8D7),
    onSecondaryContainer: Color(0xFF092014),
    tertiary: Color(0xFF3C6473),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFC0E9FA),
    onTertiaryContainer: Color(0xFF001F29),
    error: Color(0xFFBA1A1A),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFFDAD6),
    onErrorContainer: Color(0xFF410002),
    surface: Color(0xFFF4FAF5),
    onSurface: Color(0xFF161D18),
    onSurfaceVariant: Color(0xFF404943),
    surfaceDim: Color(0xFFD5E1D9),
    surfaceBright: Color(0xFFF4FAF5),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFECF5EE),
    surfaceContainer: Color(0xFFE4EFE7),
    surfaceContainerHigh: Color(0xFFDDE8E0),
    surfaceContainerHighest: Color(0xFFD5E1D9),
    outline: Color(0xFF707972),
    outlineVariant: Color(0xFFBFC9C1),
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: Color(0xFF2B332D),
    onInverseSurface: Color(0xFFECF3EC),
    inversePrimary: Color(0xFF66DBA4),
  ),
);

const _interceptorCrimsonDark = AppTheme(
  key: 'interceptor-crimson-dark',
  accentId: 'crimson',
  label: 'Crimson Bloom',
  description: 'Expressive magenta dark',
  mermaidPrimary: '#FFB1C8',
  mermaidBackground: '#2D1220',
  mermaidLine: '#FCE9EE',
  colorScheme: ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFFFFB1C8),
    onPrimary: Color(0xFF5E1133),
    primaryContainer: Color(0xFF7B2949),
    onPrimaryContainer: Color(0xFFFFD9E2),
    secondary: Color(0xFFE5BDC6),
    onSecondary: Color(0xFF432931),
    secondaryContainer: Color(0xFF5C3F47),
    onSecondaryContainer: Color(0xFFFFD9E2),
    tertiary: Color(0xFFF4B79E),
    onTertiary: Color(0xFF4B2717),
    tertiaryContainer: Color(0xFF653D2B),
    onTertiaryContainer: Color(0xFFFFDBCE),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    errorContainer: Color(0xFF93000A),
    onErrorContainer: Color(0xFFFFDAD6),
    surface: Color(0xFF1A0812),
    onSurface: Color(0xFFFCE9EE),
    onSurfaceVariant: Color(0xFFD5C1C6),
    surfaceDim: Color(0xFF1A0812),
    surfaceBright: Color(0xFF431D2E),
    surfaceContainerLowest: Color(0xFF12030B),
    surfaceContainerLow: Color(0xFF230D19),
    surfaceContainer: Color(0xFF2D1220),
    surfaceContainerHigh: Color(0xFF381829),
    surfaceContainerHighest: Color(0xFF451F33),
    outline: Color(0xFF9E8C91),
    outlineVariant: Color(0xFF524347),
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: Color(0xFFFCE9EE),
    onInverseSurface: Color(0xFF38292D),
    inversePrimary: Color(0xFF984061),
  ),
);

const _interceptorCrimsonLight = AppTheme(
  key: 'interceptor-crimson-light',
  accentId: 'crimson',
  label: 'Crimson Bloom',
  description: 'Expressive magenta light',
  mermaidPrimary: '#984061',
  mermaidBackground: '#F9E8EC',
  mermaidLine: '#22191C',
  colorScheme: ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF984061),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFFFD9E2),
    onPrimaryContainer: Color(0xFF3E001D),
    secondary: Color(0xFF74565F),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFFFD9E2),
    onSecondaryContainer: Color(0xFF2B151C),
    tertiary: Color(0xFF805642),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFFFDBCE),
    onTertiaryContainer: Color(0xFF321406),
    error: Color(0xFFBA1A1A),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFFDAD6),
    onErrorContainer: Color(0xFF410002),
    surface: Color(0xFFFFF8F8),
    onSurface: Color(0xFF22191C),
    onSurfaceVariant: Color(0xFF524347),
    surfaceDim: Color(0xFFEED9DF),
    surfaceBright: Color(0xFFFFF8F8),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFFDF0F2),
    surfaceContainer: Color(0xFFF9E8EC),
    surfaceContainerHigh: Color(0xFFF4E0E5),
    surfaceContainerHighest: Color(0xFFEED9DF),
    outline: Color(0xFF847377),
    outlineVariant: Color(0xFFD5C1C6),
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: Color(0xFF38292D),
    onInverseSurface: Color(0xFFFAEEF1),
    inversePrimary: Color(0xFFFFB1C8),
  ),
);

const _interceptorAmberDark = AppTheme(
  key: 'interceptor-amber-dark',
  accentId: 'amber',
  label: 'Solar Amber',
  description: 'Warm honey ochre dark',
  mermaidPrimary: '#E7C349',
  mermaidBackground: '#282213',
  mermaidLine: '#EBE6D9',
  colorScheme: ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFFE7C349),
    onPrimary: Color(0xFF3C2F00),
    primaryContainer: Color(0xFF574500),
    onPrimaryContainer: Color(0xFFFFE171),
    secondary: Color(0xFFD2C6A1),
    onSecondary: Color(0xFF373016),
    secondaryContainer: Color(0xFF4E462A),
    onSecondaryContainer: Color(0xFFEFE2BC),
    tertiary: Color(0xFFA9D0B4),
    onTertiary: Color(0xFF143724),
    tertiaryContainer: Color(0xFF2C4E39),
    onTertiaryContainer: Color(0xFFC5ECCF),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    errorContainer: Color(0xFF93000A),
    onErrorContainer: Color(0xFFFFDAD6),
    surface: Color(0xFF161208),
    onSurface: Color(0xFFEBE6D9),
    onSurfaceVariant: Color(0xFFCBC6B4),
    surfaceDim: Color(0xFF161208),
    surfaceBright: Color(0xFF3F3725),
    surfaceContainerLowest: Color(0xFF0F0C04),
    surfaceContainerLow: Color(0xFF1F1A0D),
    surfaceContainer: Color(0xFF282213),
    surfaceContainerHigh: Color(0xFF332C1B),
    surfaceContainerHighest: Color(0xFF3F3725),
    outline: Color(0xFF959080),
    outlineVariant: Color(0xFF4A4639),
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: Color(0xFFEBE6D9),
    onInverseSurface: Color(0xFF333027),
    inversePrimary: Color(0xFF715C00),
  ),
);

const _interceptorAmberLight = AppTheme(
  key: 'interceptor-amber-light',
  accentId: 'amber',
  label: 'Solar Amber',
  description: 'Warm honey ochre light',
  mermaidPrimary: '#715C00',
  mermaidBackground: '#F4F0E4',
  mermaidLine: '#1E1C15',
  colorScheme: ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF715C00),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFFFE171),
    onPrimaryContainer: Color(0xFF221B00),
    secondary: Color(0xFF665E40),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFEFE2BC),
    onSecondaryContainer: Color(0xFF211B04),
    tertiary: Color(0xFF436650),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFC5ECCF),
    onTertiaryContainer: Color(0xFF002110),
    error: Color(0xFFBA1A1A),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFFDAD6),
    onErrorContainer: Color(0xFF410002),
    surface: Color(0xFFFFFDF6),
    onSurface: Color(0xFF1E1C15),
    onSurfaceVariant: Color(0xFF4A4639),
    surfaceDim: Color(0xFFE9E4D9),
    surfaceBright: Color(0xFFFFFDF6),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFFAF6EB),
    surfaceContainer: Color(0xFFF4F0E4),
    surfaceContainerHigh: Color(0xFFEFEADF),
    surfaceContainerHighest: Color(0xFFE9E4D9),
    outline: Color(0xFF7B7768),
    outlineVariant: Color(0xFFCBC6B4),
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: Color(0xFF333027),
    onInverseSurface: Color(0xFFF7F2E6),
    inversePrimary: Color(0xFFE7C349),
  ),
);

const _interceptorCobaltDark = AppTheme(
  key: 'interceptor-cobalt-dark',
  accentId: 'cobalt',
  label: 'Electric Cobalt',
  description: 'High-tech oceanic dark',
  mermaidPrimary: '#82CFFF',
  mermaidBackground: '#122035',
  mermaidLine: '#DEE4EB',
  colorScheme: ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFF82CFFF),
    onPrimary: Color(0xFF00344F),
    primaryContainer: Color(0xFF004C71),
    onPrimaryContainer: Color(0xFFC8E6FF),
    secondary: Color(0xFFB6C9D8),
    onSecondary: Color(0xFF20333E),
    secondaryContainer: Color(0xFF374955),
    onSecondaryContainer: Color(0xFFD1E5F4),
    tertiary: Color(0xFFCEBEE3),
    onTertiary: Color(0xFF352B46),
    tertiaryContainer: Color(0xFF4C415E),
    onTertiaryContainer: Color(0xFFEADDFE),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    errorContainer: Color(0xFF93000A),
    onErrorContainer: Color(0xFFFFDAD6),
    surface: Color(0xFF070E18),
    onSurface: Color(0xFFDEE4EB),
    onSurfaceVariant: Color(0xFFC0C8CF),
    surfaceDim: Color(0xFF070E18),
    surfaceBright: Color(0xFF2B3A4F),
    surfaceContainerLowest: Color(0xFF03070E),
    surfaceContainerLow: Color(0xFF0C1625),
    surfaceContainer: Color(0xFF122035),
    surfaceContainerHigh: Color(0xFF192B44),
    surfaceContainerHighest: Color(0xFF223755),
    outline: Color(0xFF8A9299),
    outlineVariant: Color(0xFF40484F),
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: Color(0xFFDEE4EB),
    onInverseSurface: Color(0xFF28313A),
    inversePrimary: Color(0xFF006594),
  ),
);

const _interceptorCobaltLight = AppTheme(
  key: 'interceptor-cobalt-light',
  accentId: 'cobalt',
  label: 'Electric Cobalt',
  description: 'High-tech oceanic light',
  mermaidPrimary: '#006594',
  mermaidBackground: '#E5EEF4',
  mermaidLine: '#161D22',
  colorScheme: ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF006594),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFC8E6FF),
    onPrimaryContainer: Color(0xFF001E30),
    secondary: Color(0xFF4F616D),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFD1E5F4),
    onSecondaryContainer: Color(0xFF0A1D28),
    tertiary: Color(0xFF645877),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFEADDFE),
    onTertiaryContainer: Color(0xFF201631),
    error: Color(0xFFBA1A1A),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFFDAD6),
    onErrorContainer: Color(0xFF410002),
    surface: Color(0xFFF6FAFE),
    onSurface: Color(0xFF161D22),
    onSurfaceVariant: Color(0xFF40484F),
    surfaceDim: Color(0xFFD7E3EA),
    surfaceBright: Color(0xFFF6FAFE),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFEEF4F9),
    surfaceContainer: Color(0xFFE5EEF4),
    surfaceContainerHigh: Color(0xFFDFE8EF),
    surfaceContainerHighest: Color(0xFFD7E3EA),
    outline: Color(0xFF707880),
    outlineVariant: Color(0xFFC0C8CF),
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: Color(0xFF28313A),
    onInverseSurface: Color(0xFFEDF2F8),
    inversePrimary: Color(0xFF82CFFF),
  ),
);

const _legacyInterceptorThemes = [
  _interceptorEmeraldDark,
  _interceptorCrimsonDark,
  _interceptorAmberDark,
  _interceptorCobaltDark,
  _interceptorEmeraldLight,
  _interceptorCrimsonLight,
  _interceptorAmberLight,
  _interceptorCobaltLight,
];

typedef _ChromePaletteSpec = ({
  String id,
  String label,
  String description,
  Color seed,
  DynamicSchemeVariant variant,
});

const List<_ChromePaletteSpec> _chromePaletteSpecs = [
  (
    id: 'royal-blue',
    label: 'Royal Blue',
    description: 'Vivid Material blue',
    seed: Color(0xFF0B57D0),
    variant: DynamicSchemeVariant.vibrant,
  ),
  (
    id: 'graphite',
    label: 'Graphite',
    description: 'Neutral slate & blue',
    seed: Color(0xFF536B88),
    variant: DynamicSchemeVariant.neutral,
  ),
  (
    id: 'ocean-blue',
    label: 'Ocean Blue',
    description: 'Deep navy slate',
    seed: Color(0xFF1F4E79),
    variant: DynamicSchemeVariant.tonalSpot,
  ),
  (
    id: 'slate',
    label: 'Cool Slate',
    description: 'Muted steel blue',
    seed: Color(0xFF4A5D75),
    variant: DynamicSchemeVariant.tonalSpot,
  ),
  (
    id: 'sage',
    label: 'Eucalyptus',
    description: 'Calm botanical sage',
    seed: Color(0xFF3E5C57),
    variant: DynamicSchemeVariant.tonalSpot,
  ),
  (
    id: 'teal',
    label: 'Deep Teal',
    description: 'Rich ocean teal',
    seed: Color(0xFF006B5E),
    variant: DynamicSchemeVariant.vibrant,
  ),
  (
    id: 'forest',
    label: 'Forest Green',
    description: 'Natural emerald green',
    seed: Color(0xFF2E6B24),
    variant: DynamicSchemeVariant.tonalSpot,
  ),
  (
    id: 'moss',
    label: 'Olive Moss',
    description: 'Soft moss green',
    seed: Color(0xFF516349),
    variant: DynamicSchemeVariant.tonalSpot,
  ),
  (
    id: 'ochre',
    label: 'Solar Ochre',
    description: 'Warm golden ochre',
    seed: Color(0xFF715C00),
    variant: DynamicSchemeVariant.tonalSpot,
  ),
  (
    id: 'terracotta',
    label: 'Terracotta',
    description: 'Warm burnt amber',
    seed: Color(0xFF9E4200),
    variant: DynamicSchemeVariant.vibrant,
  ),
  (
    id: 'espresso',
    label: 'Warm Espresso',
    description: 'Earthy taupe brown',
    seed: Color(0xFF725643),
    variant: DynamicSchemeVariant.tonalSpot,
  ),
  (
    id: 'crimson',
    label: 'Crimson Rose',
    description: 'Deep rose burgundy',
    seed: Color(0xFF98344B),
    variant: DynamicSchemeVariant.tonalSpot,
  ),
  (
    id: 'mauve',
    label: 'Dusty Mauve',
    description: 'Soft plum mauve',
    seed: Color(0xFF6E5359),
    variant: DynamicSchemeVariant.tonalSpot,
  ),
  (
    id: 'orchid',
    label: 'Orchid',
    description: 'Expressive magenta',
    seed: Color(0xFF8B3D7B),
    variant: DynamicSchemeVariant.vibrant,
  ),
];

const _antiqueBlackDark = AppTheme(
  key: 'antique-black-dark',
  accentId: 'antique',
  label: 'Antique Black',
  description: 'Pure black & white monochrome',
  mermaidPrimary: '#FFFFFF',
  mermaidBackground: '#1A1A1A',
  mermaidLine: '#FFFFFF',
  colorScheme: ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFFFFFFFF),
    onPrimary: Color(0xFF000000),
    primaryContainer: Color(0xFF2B2B2B),
    onPrimaryContainer: Color(0xFFFFFFFF),
    secondary: Color(0xFFE0E0E0),
    onSecondary: Color(0xFF000000),
    secondaryContainer: Color(0xFF212121),
    onSecondaryContainer: Color(0xFFF2F2F2),
    tertiary: Color(0xFFC4C4C4),
    onTertiary: Color(0xFF000000),
    tertiaryContainer: Color(0xFF262626),
    onTertiaryContainer: Color(0xFFEBEBEB),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    errorContainer: Color(0xFF93000A),
    onErrorContainer: Color(0xFFFFDAD6),
    surface: Color(0xFF000000),
    onSurface: Color(0xFFFFFFFF),
    onSurfaceVariant: Color(0xFFB8B8B8),
    surfaceDim: Color(0xFF000000),
    surfaceBright: Color(0xFF383838),
    surfaceContainerLowest: Color(0xFF000000),
    surfaceContainerLow: Color(0xFF0D0D0D),
    surfaceContainer: Color(0xFF1A1A1A),
    surfaceContainerHigh: Color(0xFF262626),
    surfaceContainerHighest: Color(0xFF333333),
    outline: Color(0xFF8E8E8E),
    outlineVariant: Color(0xFF3A3A3A),
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: Color(0xFFFFFFFF),
    onInverseSurface: Color(0xFF000000),
    inversePrimary: Color(0xFF000000),
  ),
);

const _antiqueWhiteLight = AppTheme(
  key: 'antique-white-light',
  accentId: 'antique',
  label: 'Antique White',
  description: 'Pure white & black monochrome',
  mermaidPrimary: '#000000',
  mermaidBackground: '#EBEBEB',
  mermaidLine: '#000000',
  colorScheme: ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF000000),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFDFDFDF),
    onPrimaryContainer: Color(0xFF000000),
    secondary: Color(0xFF2B2B2B),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFE6E6E6),
    onSecondaryContainer: Color(0xFF121212),
    tertiary: Color(0xFF454545),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFE0E0E0),
    onTertiaryContainer: Color(0xFF141414),
    error: Color(0xFFBA1A1A),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFFFDAD6),
    onErrorContainer: Color(0xFF410002),
    surface: Color(0xFFFFFFFF),
    onSurface: Color(0xFF000000),
    onSurfaceVariant: Color(0xFF454545),
    surfaceDim: Color(0xFFDCDCDC),
    surfaceBright: Color(0xFFFFFFFF),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFF5F5F5),
    surfaceContainer: Color(0xFFEBEBEB),
    surfaceContainerHigh: Color(0xFFE0E0E0),
    surfaceContainerHighest: Color(0xFFD4D4D4),
    outline: Color(0xFF6E6E6E),
    outlineVariant: Color(0xFFC2C2C2),
    shadow: Colors.black,
    scrim: Colors.black,
    inverseSurface: Color(0xFF121212),
    onInverseSurface: Color(0xFFFFFFFF),
    inversePrimary: Color(0xFFFFFFFF),
  ),
);

List<AppTheme> _buildAppThemes() {
  List<AppTheme> buildForBrightness(bool isDark) {
    final brightness = isDark ? Brightness.dark : Brightness.light;
    final suffix = isDark ? 'dark' : 'light';
    return [
      for (final spec in _chromePaletteSpecs)
        AppTheme.fromSeed(
          key: 'chrome-${spec.id}-$suffix',
          accentId: spec.id,
          label: spec.label,
          description: spec.description,
          seedColor: spec.seed,
          brightness: brightness,
          variant: spec.variant,
        ),
      isDark ? _antiqueBlackDark : _antiqueWhiteLight,
      isDark ? _interceptorDefaultDark : _interceptorDefaultLight,
    ];
  }

  return [...buildForBrightness(true), ...buildForBrightness(false)];
}

final List<AppTheme> appThemes = _buildAppThemes();

final ValueNotifier<AppTheme> appThemeNotifier = ValueNotifier<AppTheme>(
  _interceptorDefaultDark,
);


final ValueNotifier<bool> morningNotifEnabledNotifier = ValueNotifier<bool>(true);
final ValueNotifier<int> appLoadingCounter = ValueNotifier<int>(0);

void _applySystemUiForTheme(AppTheme theme) {
  final isDark = theme.isDark;
  final navBg = (isDark && AppearancePrefs.amoledDarkNotifier.value)
      ? const Color(0xFF000000)
      : theme.bg;
  SystemChrome.setSystemUIOverlayStyle(
    SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: navBg,
      systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
    ),
  );
}

void showAppLoading() {
  appLoadingCounter.value = appLoadingCounter.value + 1;
}

void hideAppLoading() {
  if (appLoadingCounter.value > 0) {
    appLoadingCounter.value = appLoadingCounter.value - 1;
  }
}

class AppLoadingOverlay extends StatelessWidget {
  const AppLoadingOverlay({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: appLoadingCounter,
      builder: (context, count, _) {
        return Stack(
          children: [
            child,
            if (count > 0)
              Positioned.fill(
                child: Container(
                  color: U.bg.withValues(alpha: 0.85),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 30,
                        vertical: 24,
                      ),
                      decoration: BoxDecoration(
                        color: U.surface,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: U.border),
                        boxShadow: [
                          BoxShadow(
                            color: U.primary.withValues(alpha: 0.15),
                            blurRadius: 24,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          M3ExpressiveShapeLoader(
                            size: 64,
                            color: U.primary,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Loading...',
                            style: GoogleFonts.outfit(
                              color: U.text,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class AppAccentStyle {
  const AppAccentStyle({
    required this.key,
    required this.label,
    required this.primary,
  });

  final String key;
  final String label;
  final Color primary;
}

Future<AppInitializationState> _initializeApp() async {
  if (PlatformSupport.isWindows) {
    return const AppInitializationState(
      firebaseReady: false,
      blockingMessage:
          'Windows support is only partially configured. Add a Windows Firebase app and a desktop authentication flow before signing in on Windows.',
    );
  }

  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    if (PlatformSupport.supportsNotifications) {
      NotificationService.registerDelveCallbacks();
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      unawaited(NotificationService.initialize());
    }

    // Cache current user identity for background notification actions
    FirebaseAuth.instance.authStateChanges().listen((user) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (user != null) {
          await prefs.setString('current_user_uid', user.uid);
          if (user.displayName != null && user.displayName!.isNotEmpty) {
            await prefs.setString('current_user_name', user.displayName!);
          }
        }
      } catch (_) {}
    });

    // Initialize global Supabase in the background (used by notes, events, etc.)
    unawaited(() async {
      try {
        final doc = await FirebaseFirestore.instance.collection('config').doc('supabase').get();
        if (doc.exists && doc.data() != null) {
          final data = doc.data()!;
          final url = data['url'] as String?;
          final anonKey = data['anon_key'] as String?;
          if (url != null && anonKey != null) {
            await Supabase.initialize(url: url, anonKey: anonKey);
            debugPrint('Supabase Init: Initialized global Supabase with URL: $url');
          } else {
            debugPrint('Supabase config missing url or anon_key');
          }
        } else {
          debugPrint('Supabase config document not found');
        }
      } catch (e) {
        debugPrint('Failed to initialize Supabase: $e');
      }
    }());

    // Initialize Focus Supabase in the background
    unawaited(FocusSupabaseService().initialize());

    return const AppInitializationState(firebaseReady: true);
  } catch (e) {
    debugPrint('Firebase init error: $e');
    return AppInitializationState(
      firebaseReady: false,
      blockingMessage:
          'Firebase failed to initialize: $e',
    );
  }
}

String? _initialAccentKey;

Future<String?> _loadInitialAccent() async {
  final cached = await CacheService().getAppSetting('theme_accent');
  return cached;
}

Future<void> _loadAppToggleSettings() async {

  final cachedMorning = await CacheService().getAppSetting('morning_notif_enabled');
  if (cachedMorning != null) {
    morningNotifEnabledNotifier.value = cachedMorning == 'true';
  }

  final cachedUniId = await CacheService().getAppSetting('cached_university_id');
  if (cachedUniId != null) {
    U.cachedUniversityId = cachedUniId;
  }
  final cachedUniName = await CacheService().getAppSetting('cached_university_name');
  if (cachedUniName != null) {
    U.cachedUniversityName = cachedUniName;
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize sqflite FFI for desktop platforms
  if (!kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  // Kick off Firebase & backend init immediately in parallel with local prefs
  appInitialization = _initializeApp();

  await Future.wait([
    () async {
      try {
        _initialAccentKey = await _loadInitialAccent();
        U.applyTheme(_initialAccentKey);
      } catch (e) {
        debugPrint('Failed to load initial accent: $e');
      }
    }(),
    () async {
      try {
        await _loadAppToggleSettings();
      } catch (e) {
        debugPrint('Failed to load app toggle settings: $e');
      }
    }(),
    () async {
      try {
        await HomeAttendancePrefs.load();
      } catch (e) {
        debugPrint('Failed to preload attendance card prefs: $e');
      }
    }(),
    () async {
      try {
        await DoYouKnowService.instance.load();
      } catch (e) {
        debugPrint('Failed to preload do you know prefs: $e');
      }
    }(),
    () async {
      try {
        await AttendanceCardTipService.instance.load();
      } catch (e) {
        debugPrint('Failed to preload attendance card tip prefs: $e');
      }
    }(),
    () async {
      try {
        await AppearancePrefs.load();
      } catch (e) {
        debugPrint('Failed to preload appearance prefs: $e');
      }
    }(),
  ]);

  if (!kIsWeb) {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }
  _applySystemUiForTheme(appThemeNotifier.value);
  runApp(const UtopiaApp());
}

class U {
  static String cachedUniversityId = '';
  static String cachedUniversityName = '';
  static final ValueNotifier<int> universityNotifier = ValueNotifier<int>(0);

  static bool get hasSelectedUniversity =>
      cachedUniversityId.trim().isNotEmpty ||
      cachedUniversityName.trim().isNotEmpty;

  static void setCachedUniversity(
    String id,
    String name, {
    bool notify = true,
  }) {
    final cleanId = id.trim();
    final cleanName = name.trim();
    final changed =
        cachedUniversityId != cleanId || cachedUniversityName != cleanName;
    cachedUniversityId = cleanId;
    cachedUniversityName = cleanName;
    if (notify && changed) {
      universityNotifier.value++;
    }
  }

  static void clearCachedUniversity({bool notify = true}) {
    setCachedUniversity('', '', notify: notify);
  }

  static bool get isAditya => isAdityaCollege(cachedUniversityId, cachedUniversityName);

  static bool isAdityaCollege([String? id, String? name]) {
    final checkId = (id ?? cachedUniversityId).trim().toLowerCase();
    final checkName = (name ?? cachedUniversityName).trim().toLowerCase();
    return checkId.contains('aditya') ||
        checkName.contains('aditya') ||
        checkId == 'acet' ||
        checkId == 'aus' ||
        checkId == 'aec' ||
        RegExp(r'\b(acet|aus|aec)\b').hasMatch(checkName);
  }

  static ColorScheme get colorScheme => appThemeNotifier.value.colorScheme;
  static ColorScheme scheme(BuildContext context) => Theme.of(context).colorScheme;

  static Color get bg => appThemeNotifier.value.bg;
  static Color get surface => appThemeNotifier.value.surface;
  static Color get card => appThemeNotifier.value.card;
  static Color get border => appThemeNotifier.value.border;
  static Color get text => appThemeNotifier.value.text;
  static Color get sub => appThemeNotifier.value.sub;
  static Color get dim => appThemeNotifier.value.dim;
  static Color get primary => appThemeNotifier.value.primary;
  static Color get teal => appThemeNotifier.value.teal;
  static Color get red => appThemeNotifier.value.red;
  static Color get green => appThemeNotifier.value.green;
  static Color get peach => appThemeNotifier.value.peach;
  static Color get blue => appThemeNotifier.value.blue;
  static Color get gold => appThemeNotifier.value.gold;
  static Color get sky => appThemeNotifier.value.sky;
  static Color get lavender => appThemeNotifier.value.lavender;
  static Color get gray => appThemeNotifier.value.gray;

  static Color get surfaceContainerLowest => appThemeNotifier.value.colorScheme.surfaceContainerLowest;
  static Color get surfaceContainerLow => appThemeNotifier.value.surface;
  static Color get surfaceContainer => appThemeNotifier.value.card;
  static Color get surfaceContainerHigh => appThemeNotifier.value.colorScheme.surfaceContainerHigh;
  static Color get surfaceContainerHighest => appThemeNotifier.value.colorScheme.surfaceContainerHighest;
  static Color get primaryContainer => appThemeNotifier.value.colorScheme.primaryContainer;
  static Color get onPrimaryContainer => appThemeNotifier.value.colorScheme.onPrimaryContainer;
  static Color get secondaryContainer => appThemeNotifier.value.colorScheme.secondaryContainer;
  static Color get onSecondaryContainer => appThemeNotifier.value.colorScheme.onSecondaryContainer;
  static Color get outlineVariant => appThemeNotifier.value.border;

  static Color getContrastColor(Color background) {
    return ThemeData.estimateBrightnessForColor(background) == Brightness.dark
        ? Colors.white
        : const Color(0xFF11140E);
  }

  static Color get mdH1 => appThemeNotifier.value.mdH1;
  static Color get mdH2 => appThemeNotifier.value.mdH2;
  static Color get mdH3 => appThemeNotifier.value.mdH3;
  static Color get mdBold => appThemeNotifier.value.mdBold;
  static Color get mdItalic => appThemeNotifier.value.mdItalic;
  static Color get mdCode => appThemeNotifier.value.mdCode;
  static Color get mdLink => appThemeNotifier.value.mdLink;
  static Color get mdBlockquote => appThemeNotifier.value.mdBlockquote;
  static Color get mdDel => appThemeNotifier.value.mdDel;

  static String get mermaidPrimary => appThemeNotifier.value.mermaidPrimary;
  static String get mermaidBackground =>
      appThemeNotifier.value.mermaidBackground;
  static String get mermaidLine => appThemeNotifier.value.mermaidLine;

  static String get currentThemeKey => appThemeNotifier.value.key;


  static bool get morningNotifEnabled => morningNotifEnabledNotifier.value;

  static List<AppTheme> themesForBrightness(bool isDark) {
    return appThemes.where((t) => t.isDark == isDark).toList();
  }

  static bool isCustomThemeKey(String? key) {
    return key != null &&
        (key.startsWith('custom-dark-') || key.startsWith('custom-light-'));
  }

  static Color? parseCustomThemeColor(String? key) {
    if (!isCustomThemeKey(key)) return null;
    final rawHex = key!.split('-').last.trim();
    if (rawHex.length != 6 && rawHex.length != 8) return null;
    final parsed = int.tryParse(rawHex, radix: 16);
    if (parsed == null) return null;
    return Color(rawHex.length == 6 ? (0xFF000000 | parsed) : parsed);
  }

  static String customThemeKey(Color color, bool isDark) {
    final rgb = color.toARGB32() & 0x00FFFFFF;
    final hex = rgb.toRadixString(16).padLeft(6, '0').toUpperCase();
    return 'custom-${isDark ? 'dark' : 'light'}-$hex';
  }

  static String counterpartKey(String key, bool targetIsDark) {
    final customColor = parseCustomThemeColor(key);
    if (customColor != null) {
      return customThemeKey(customColor, targetIsDark);
    }
    final current = themeForKey(key);
    for (final theme in [...appThemes, ..._legacyInterceptorThemes]) {
      if (theme.accentId == current.accentId && theme.isDark == targetIsDark) {
        return theme.key;
      }
    }
    return targetIsDark
        ? _interceptorDefaultDark.key
        : _interceptorDefaultLight.key;
  }

  static AppTheme themeForKey(String? key) {
    for (final theme in [...appThemes, ..._legacyInterceptorThemes]) {
      if (theme.key == key) {
        return theme;
      }
    }
    final customColor = parseCustomThemeColor(key);
    if (customColor != null && key != null) {
      final isDark = key.startsWith('custom-dark-');
      final rgb = customColor.toARGB32() & 0x00FFFFFF;
      final hex = '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
      return AppTheme.fromSeed(
        key: key,
        accentId: 'custom',
        label: 'Custom',
        description: hex,
        seedColor: customColor,
        brightness: isDark ? Brightness.dark : Brightness.light,
      );
    }
    return _interceptorDefaultDark;
  }

  static void applyTheme(String? key) {
    final next = themeForKey(key);
    appThemeNotifier.value = next;
    _applySystemUiForTheme(next);
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt('theme_primary_color_value', next.primary.toARGB32());
      } catch (_) {}
    }());
  }

  static AppTheme cycleNextTheme() {
    final current = appThemeNotifier.value;
    final palette = themesForBrightness(current.isDark);
    final idx = palette.indexWhere((t) => t.key == current.key);
    final next = palette[(idx + 1) % palette.length];
    applyTheme(next.key);
    return next;
  }

  static String sanitizeDisplayName(String? name) {
    var clean = (name ?? '').trim();
    if (clean.isEmpty) return 'Student';
    if (clean.contains('@')) {
      final prefix = clean.split('@').first.trim();
      if (prefix.isEmpty) return 'Student';
      clean = prefix.replaceAll('.', ' ').replaceAll('_', ' ');
    }

    final words = clean.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return 'Student';

    // Deduplicate identical consecutive words (e.g. "25B11CE000 25B11CE000" -> "25B11CE000")
    final deduplicated = <String>[];
    for (final word in words) {
      if (deduplicated.isEmpty || deduplicated.last.toLowerCase() != word.toLowerCase()) {
        deduplicated.add(word);
      }
    }

    return deduplicated.map((word) {
      if (RegExp(r'[^\x00-\x7F]').hasMatch(word)) return word;
      if (word.length <= 1) return word.toUpperCase();
      // If it looks like a roll number / alphanumeric ID (e.g. 25B11CE000), keep uppercase
      if (RegExp(r'^\d+[a-zA-Z]+\d+').hasMatch(word)) return word.toUpperCase();
      return word[0].toUpperCase() + word.substring(1);
    }).join(' ');
  }

  static void showSnackBar(
    BuildContext context,
    String message, {
    IconData icon = Icons.check_circle_rounded,
    Color? iconColor,
    Duration duration = const Duration(seconds: 2),
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        behavior: SnackBarBehavior.floating,
        duration: duration,
        content: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF1E222B).withValues(alpha: 0.94)
                    : const Color(0xFFFFFFFF).withValues(alpha: 0.96),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.12)
                      : Colors.black.withValues(alpha: 0.08),
                  width: 0.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
                    blurRadius: 16,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    color: iconColor ?? (isDark ? const Color(0xFF08BB68) : const Color(0xFF059669)),
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      message,
                      style: GoogleFonts.inter(
                        color: isDark ? Colors.white : const Color(0xFF191C16),
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String sanitizeDisplayName(String? name) => U.sanitizeDisplayName(name);

class UtopiaApp extends StatelessWidget {
  const UtopiaApp({super.key});

  static String sanitizeDisplayName(String? name) => U.sanitizeDisplayName(name);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        appThemeNotifier,
        AppearancePrefs.revisionNotifier,
      ]),
      builder: (context, _) {
        final theme = appThemeNotifier.value;
        final amoled = AppearancePrefs.amoledDarkNotifier.value && theme.isDark;
        final colorScheme = amoled
            ? theme.colorScheme.copyWith(
                surfaceContainerLowest: const Color(0xFF000000),
                surfaceDim: const Color(0xFF000000),
                surface: const Color(0xFF050507),
                surfaceContainerLow: const Color(0xFF0B0B0F),
                surfaceContainer: const Color(0xFF121218),
                surfaceContainerHigh: const Color(0xFF1B1B22),
                surfaceContainerHighest: const Color(0xFF25252E),
              )
            : theme.colorScheme;
        final m3Theme = M3ThemeFactory.createThemeData(
          colorScheme: colorScheme,
          text: theme.text,
          sub: theme.sub,
          border: theme.border,
          fontStyle: AppearancePrefs.fontStyleNotifier.value,
        );

        return MaterialApp(
          title: 'UTOPIA',
          debugShowCheckedModeBanner: false,
          navigatorKey: navigatorKey,
          theme: m3Theme,
          themeAnimationDuration: const Duration(milliseconds: 380),
          themeAnimationCurve: Curves.easeOutCubic,
          home: const AppLoadingOverlay(child: AuthGate()),
        );
      },
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});
  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
  final Future<AppInitializationState> _appInit = appInitialization;

  StreamSubscription<Uri>? _linkSub;
  bool _wasLoggedOut = false;
  bool _showLoginHandoff = false;
  String? _syncedThemeUid;
  String? _syncedAppearanceUid;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NotificationService.setAppForeground(true);

    _initDeepLinks();
  }

  @override
  void dispose() {
    _linkSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    NotificationService.setAppForeground(false);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    NotificationService.setAppForeground(state == AppLifecycleState.resumed);
    if (state == AppLifecycleState.resumed) {
      unawaited(() async {
        final init = await _appInit;
        if (init.firebaseReady) {
          await ChatService().touchPresence();
        }
      }());
      if (PlatformSupport.supportsNotifications) {
        unawaited(NotificationService.refreshTokenRegistration());
      }
    }
  }



  void _initDeepLinks() {
    final appLinks = AppLinks();
    appLinks.getInitialLink().then((uri) {
      if (uri != null) _handleLink(uri);
    });
    _linkSub = appLinks.uriLinkStream.listen(_handleLink);
  }

  void _openDelveFromDeepLink({required bool openAddWord, int attempt = 0}) {
    if (openAddWord) {
      DelveController.instance.openNewSlipAndFocus();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final nav = navigatorKey.currentState;
      if (nav == null) {
        if (attempt < 10) {
          _openDelveFromDeepLink(openAddWord: false, attempt: attempt + 1);
        }
        return;
      }
      if (!DelveShell.isOpen) {
        nav.push(MaterialPageRoute(builder: (_) => const DelveShell()));
      }
    });
  }

  void _handleLink(Uri uri) {
    String? classCode;
    String? eventId;
    String? academicId;

    // Handle class join links: https://classes.inferalis.space/join/CODE or utopia://join/CODE
    if (uri.path.startsWith('/join/')) {
      classCode = uri.pathSegments.last;
    } else if (uri.scheme == 'utopia' && uri.host == 'join') {
      classCode = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
    }

    // Handle event links: https://events.inferalis.space/eventID or utopia://event/eventID
    if (uri.host == 'events.inferalis.space' || uri.path.startsWith('/event/')) {
      eventId = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : null;
    } else if (uri.scheme == 'utopia' && uri.host == 'event') {
      eventId = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
    } else if (uri.host == 'events.inferalis.space' && uri.path.isNotEmpty) {
      eventId = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
    }

    // Handle academic resource links: utopia://academic/<resourceId>
    if (uri.scheme == 'utopia' && uri.host == 'academic') {
      academicId = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
    } else if (uri.path.startsWith('/academic/') && uri.pathSegments.length >= 2) {
      academicId = uri.pathSegments.last;
    }

    // Handle Delve home screen widget deep link: utopia://delve/add
    if (uri.scheme == 'utopia' && uri.host == 'delve') {
      final openAddWord =
          uri.pathSegments.isEmpty || uri.pathSegments.first == 'add';
      _openDelveFromDeepLink(openAddWord: openAddWord);
      return;
    }

    if (classCode != null && classCode.isNotEmpty) {
      // Wait for navigator to be ready, then push the join screen
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final nav = navigatorKey.currentState;
        if (nav != null) {
          nav.push(
            MaterialPageRoute(
              builder: (_) => JoinClassScreen(classCode: classCode!),
            ),
          );
        }
      });
    } else if (eventId != null && eventId.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final nav = navigatorKey.currentState;
        if (nav != null) {
          try {
            // Show dynamic feedback/dialog or direct navigation
            final event = await EventService.instance.getEvent(eventId!);
            if (event != null) {
              nav.push(
                MaterialPageRoute(
                  builder: (_) => EventDetailsScreen(event: event),
                ),
              );
            }
          } catch (e) {
            debugPrint('Failed to load deep-linked event: $e');
          }
        }
      });
    } else if (academicId != null && academicId.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final nav = navigatorKey.currentState;
        if (nav != null) {
          try {
            final resource = await AcademicsService.instance.getResourceById(
              academicId!,
            );
            if (resource != null) {
              nav.push(
                MaterialPageRoute(
                  builder: (_) => AcademicResourceDetailScreen(
                    resource: resource,
                    isOfflineMode: false,
                  ),
                ),
              );
            }
          } catch (e) {
            debugPrint('Failed to load deep-linked academic resource: $e');
          }
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AppInitializationState>(
      future: _appInit,
      builder: (context, initSnapshot) {
        Widget child;
        if (initSnapshot.connectionState != ConnectionState.done) {
          child = const SplashScreen(key: ValueKey('splash_init'));
        } else {
          final initState =
              initSnapshot.data ??
              const AppInitializationState(firebaseReady: false);
          if (!initState.firebaseReady) {
            child = _PlatformSetupScreen(
              key: const ValueKey('platform_setup'),
              message:
                  initState.blockingMessage ??
                  'This platform is not configured for UTOPIA yet.',
            );
          } else {
            child = StreamBuilder<User?>(
              key: const ValueKey('auth_stream'),
              stream: FirebaseAuth.instance.authStateChanges(),
              builder: (context, snapshot) {
                Widget authChild;
                if (snapshot.connectionState == ConnectionState.waiting) {
                  authChild = const SplashScreen(key: ValueKey('splash_auth'));
                } else if (snapshot.hasData) {
                  unawaited(ChatService().touchPresence());
                  if (_wasLoggedOut) {
                    _wasLoggedOut = false;
                    _showLoginHandoff = true;
                    FocusScreen.hideTitleForHandoff.value = true;
                  }
                  authChild = PostLoginHandoff(
                    key: const ValueKey('authed_shell'),
                    active: _showLoginHandoff,
                    targetKey: FocusScreen.titleKey,
                    onRevealTarget: () {
                      FocusScreen.hideTitleForHandoff.value = false;
                    },
                    onCompleted: () {
                      FocusScreen.hideTitleForHandoff.value = false;
                      if (mounted && _showLoginHandoff) {
                        setState(() => _showLoginHandoff = false);
                      }
                    },
                    child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                      key: ValueKey('user_stream_${snapshot.data!.uid}'),
                      stream: FirebaseFirestore.instance
                          .collection('users')
                          .doc(snapshot.data!.uid)
                          .snapshots(),
                      builder: (context, userSnapshot) {
                        if (userSnapshot.connectionState == ConnectionState.waiting &&
                            !userSnapshot.hasData &&
                            U.cachedUniversityId.isEmpty) {
                          if (_showLoginHandoff) {
                            return Scaffold(
                              backgroundColor: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerLowest,
                            );
                          }
                          return const SplashScreen();
                        }

                        final currentUid = snapshot.data!.uid;
                        final themeAccent =
                            userSnapshot.data?.data()?['themeAccent'] as String?;
                        if (themeAccent != null &&
                            themeAccent.isNotEmpty &&
                            _syncedThemeUid != currentUid) {
                          _syncedThemeUid = currentUid;
                          unawaited(
                            CacheService().saveAppSetting(
                              'theme_accent',
                              themeAccent,
                            ),
                          );
                          if (themeAccent != U.currentThemeKey) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              U.applyTheme(themeAccent);
                            });
                          }
                        }

                        final remoteAppearance =
                            userSnapshot.data?.data()?['appearancePrefs'];
                        if (remoteAppearance is Map &&
                            _syncedAppearanceUid != currentUid) {
                          _syncedAppearanceUid = currentUid;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            unawaited(
                              AppearancePrefs.syncFromFirestoreMap(
                                remoteAppearance,
                              ),
                            );
                          });
                        }

                        final userData = userSnapshot.data?.data();
                        if (QuickAuthService.isTempQuickAccountExpired(
                          snapshot.data,
                          userData,
                        )) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            unawaited(
                              QuickAuthService.instance
                                  .cleanupExpiredSelfAndSignOut(),
                            );
                          });
                          return Scaffold(
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .surfaceContainerLowest,
                            body: Center(
                              child: Padding(
                                padding: const EdgeInsets.all(32),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 360),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.timer_off_outlined,
                                        size: 44,
                                        color: Theme.of(context).colorScheme.error,
                                      ),
                                      const SizedBox(height: 14),
                                      Text(
                                        'Temporary Quick Login expired',
                                        textAlign: TextAlign.center,
                                        style: GoogleFonts.inter(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w700,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurface,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        'This 24-hour Quick Login account has expired and is being permanently deleted.',
                                        textAlign: TextAlign.center,
                                        style: GoogleFonts.inter(
                                          fontSize: 13.5,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                      ),
                                      const SizedBox(height: 20),
                                      FilledButton(
                                        onPressed: () {
                                          unawaited(
                                            QuickAuthService.instance
                                                .cleanupExpiredSelfAndSignOut(),
                                          );
                                        },
                                        child: const Text('Back to Sign In'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        }

                        final moderationState = UserModerationState.fromMap(userData);
                        ModerationService.instance.updateCachedState(
                          snapshot.data!.uid,
                          userData,
                        );
                        RoleService().updateCachedRoleFromData(
                          snapshot.data!.uid,
                          userData,
                        );

                        if (moderationState.isAccountBlocked) {
                          return SuspendedAccountScreen(
                            user: snapshot.data!,
                            moderationState: moderationState,
                            onRecheck: () {
                              if (mounted) setState(() {});
                            },
                          );
                        }

                        final docUniId = (userData?['selectedUniversityId'] as String? ??
                                         userData?['universityId'] as String? ??
                                         userData?['university'] as String? ??
                                         '').trim();

                        final effectiveUniId = docUniId.isNotEmpty ? docUniId : U.cachedUniversityId.trim();

                        if (effectiveUniId.isNotEmpty) {
                          final docUniName = (userData?['universityName'] as String? ?? '').trim();
                          final nextUniName =
                              docUniName.isNotEmpty ? docUniName : U.cachedUniversityName;
                          final uniChanged = U.cachedUniversityId != effectiveUniId ||
                              U.cachedUniversityName != nextUniName;
                          if (U.cachedUniversityId != effectiveUniId) {
                            U.cachedUniversityId = effectiveUniId;
                            unawaited(CacheService().saveAppSetting('cached_university_id', effectiveUniId));
                          }
                          if (docUniName.isNotEmpty && U.cachedUniversityName != docUniName) {
                            U.cachedUniversityName = docUniName;
                            unawaited(CacheService().saveAppSetting('cached_university_name', docUniName));
                          }
                          if (uniChanged) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              U.universityNotifier.value++;
                            });
                          }
                        }

                        return const AppShell();
                      },
                    ),
                  );
                } else {
                  _wasLoggedOut = true;
                  _showLoginHandoff = false;
                  _syncedThemeUid = null;
                  _syncedAppearanceUid = null;
                  if (FocusScreen.hideTitleForHandoff.value) {
                    FocusScreen.hideTitleForHandoff.value = false;
                  }
                  if (U.currentThemeKey != _interceptorDefaultDark.key) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      U.applyTheme(null);
                    });
                  }
                  authChild = const LoginScreen(key: ValueKey('login_screen'));
                }

                return AnimatedSwitcher(
                  duration: const Duration(milliseconds: 380),
                  switchInCurve: M3Motion.emphasizedDecelerate,
                  switchOutCurve: M3Motion.emphasizedAccelerate,
                  child: authChild,
                );
              },
            );
          }
        }

        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 320),
          switchInCurve: M3Motion.emphasizedDecelerate,
          switchOutCurve: Curves.easeOut,
          child: child,
        );
      },
    );
  }
}

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      body: Center(
        child: Text.rich(
          TextSpan(
            text: 'utopia',
            style: GoogleFonts.inter(
              fontSize: 34,
              fontWeight: FontWeight.w700,
              letterSpacing: -1.2,
              color: colorScheme.onSurface,
            ),
            children: [
              TextSpan(
                text: '.',
                style: TextStyle(color: colorScheme.primary),
              ),
            ],
          ),
          maxLines: 1,
        )
            .animate()
            .fadeIn(duration: 280.ms, curve: M3Motion.emphasizedDecelerate)
            .scale(
              begin: const Offset(0.94, 0.94),
              end: const Offset(1.0, 1.0),
              duration: 360.ms,
              curve: M3Motion.expressiveCurve,
            ),
      ),
    );
  }
}

class _PlatformSetupScreen extends StatelessWidget {
  const _PlatformSetupScreen({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: U.bg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: U.card,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: U.border),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Windows Setup Needed',
                      style: GoogleFonts.outfit(
                        color: U.text,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      message,
                      style: GoogleFonts.outfit(
                        color: U.sub,
                        fontSize: 14,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'Current blockers: Firebase desktop config, desktop login, and push notifications.',
                      style: GoogleFonts.outfit(
                        color: U.primary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

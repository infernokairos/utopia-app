import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Designer-curated UI typeface pairings for Utopia.
enum UtopiaFontStyle {
  geometric,
  soft,
  editorial,
  technical;

  String get label {
    switch (this) {
      case UtopiaFontStyle.geometric:
        return 'Sans';
      case UtopiaFontStyle.soft:
        return 'Soft';
      case UtopiaFontStyle.editorial:
        return 'Serif';
      case UtopiaFontStyle.technical:
        return 'Mono';
    }
  }

  String get description {
    switch (this) {
      case UtopiaFontStyle.geometric:
        return 'Clean Inter';
      case UtopiaFontStyle.soft:
        return 'Rounded sans';
      case UtopiaFontStyle.editorial:
        return 'Editorial serif';
      case UtopiaFontStyle.technical:
        return 'Technical mono';
    }
  }

  TextStyle display({
    double? fontSize,
    FontWeight? fontWeight,
    double? letterSpacing,
    double? height,
    Color? color,
    FontStyle? fontStyle,
  }) {
    switch (this) {
      case UtopiaFontStyle.geometric:
        return GoogleFonts.inter(
          fontSize: fontSize,
          fontWeight: fontWeight,
          letterSpacing: letterSpacing,
          height: height,
          color: color,
          fontStyle: fontStyle,
        );
      case UtopiaFontStyle.soft:
        return GoogleFonts.plusJakartaSans(
          fontSize: fontSize,
          fontWeight: fontWeight,
          letterSpacing: letterSpacing,
          height: height,
          color: color,
          fontStyle: fontStyle,
        );
      case UtopiaFontStyle.editorial:
        return GoogleFonts.newsreader(
          fontSize: fontSize,
          fontWeight: fontWeight,
          letterSpacing: letterSpacing,
          height: height,
          color: color,
          fontStyle: fontStyle,
        );
      case UtopiaFontStyle.technical:
        return GoogleFonts.jetBrainsMono(
          fontSize: fontSize,
          fontWeight: fontWeight,
          letterSpacing: letterSpacing,
          height: height,
          color: color,
          fontStyle: fontStyle,
        );
    }
  }

  TextStyle ui({
    double? fontSize,
    FontWeight? fontWeight,
    double? letterSpacing,
    double? height,
    Color? color,
    FontStyle? fontStyle,
  }) {
    switch (this) {
      case UtopiaFontStyle.geometric:
        return GoogleFonts.inter(
          fontSize: fontSize,
          fontWeight: fontWeight,
          letterSpacing: letterSpacing,
          height: height,
          color: color,
          fontStyle: fontStyle,
        );
      case UtopiaFontStyle.soft:
        return GoogleFonts.plusJakartaSans(
          fontSize: fontSize,
          fontWeight: fontWeight,
          letterSpacing: letterSpacing,
          height: height,
          color: color,
          fontStyle: fontStyle,
        );
      case UtopiaFontStyle.editorial:
      case UtopiaFontStyle.technical:
        return GoogleFonts.inter(
          fontSize: fontSize,
          fontWeight: fontWeight,
          letterSpacing: letterSpacing,
          height: height,
          color: color,
          fontStyle: fontStyle,
        );
    }
  }

  TextTheme applyToTextTheme(TextTheme base, ColorScheme cs) {
    final uiTheme = switch (this) {
      UtopiaFontStyle.geometric => GoogleFonts.interTextTheme(base),
      UtopiaFontStyle.soft => GoogleFonts.plusJakartaSansTextTheme(base),
      UtopiaFontStyle.editorial => GoogleFonts.interTextTheme(base),
      UtopiaFontStyle.technical => GoogleFonts.interTextTheme(base),
    };

    return uiTheme.copyWith(
      displayLarge: display(
        fontSize: base.displayLarge?.fontSize,
        color: cs.onSurface,
        fontWeight: FontWeight.w700,
      ),
      displayMedium: display(
        fontSize: base.displayMedium?.fontSize,
        color: cs.onSurface,
        fontWeight: FontWeight.w600,
      ),
      displaySmall: display(
        fontSize: base.displaySmall?.fontSize,
        color: cs.onSurface,
        fontWeight: FontWeight.w600,
      ),
      headlineLarge: display(
        fontSize: base.headlineLarge?.fontSize,
        color: cs.onSurface,
        fontWeight: FontWeight.w600,
      ),
      headlineMedium: display(
        fontSize: base.headlineMedium?.fontSize,
        color: cs.onSurface,
        fontWeight: FontWeight.w600,
      ),
      headlineSmall: display(
        fontSize: base.headlineSmall?.fontSize,
        color: cs.onSurface,
        fontWeight: FontWeight.w600,
      ),
      titleLarge: display(
        fontSize: base.titleLarge?.fontSize,
        color: cs.onSurface,
        fontWeight: FontWeight.w600,
      ),
      titleMedium: ui(
        fontSize: base.titleMedium?.fontSize,
        color: cs.onSurface,
        fontWeight: FontWeight.w500,
      ),
      titleSmall: ui(
        fontSize: base.titleSmall?.fontSize,
        color: cs.onSurfaceVariant,
        fontWeight: FontWeight.w500,
      ),
      bodyLarge: ui(
        fontSize: base.bodyLarge?.fontSize,
        color: cs.onSurface,
        height: 1.6,
      ),
      bodyMedium: ui(
        fontSize: base.bodyMedium?.fontSize,
        color: cs.onSurface,
        height: 1.5,
      ),
      bodySmall: ui(
        fontSize: base.bodySmall?.fontSize,
        color: cs.onSurfaceVariant,
        height: 1.4,
      ),
      labelLarge: ui(
        fontSize: base.labelLarge?.fontSize,
        color: cs.onSurface,
        fontWeight: FontWeight.w500,
      ),
      labelMedium: ui(
        fontSize: base.labelMedium?.fontSize,
        color: cs.onSurfaceVariant,
      ),
      labelSmall: ui(
        fontSize: base.labelSmall?.fontSize,
        color: cs.onSurfaceVariant,
      ),
    );
  }

  static UtopiaFontStyle fromStorage(String? value) {
    for (final v in UtopiaFontStyle.values) {
      if (v.name == value) return v;
    }
    return UtopiaFontStyle.geometric;
  }
}

/// Designer-curated wordmark styles for the Home screen header.
enum HomeWordmarkStyle {
  classicLeaf,
  interceptor,
  editorial,
  mono;

  String get label {
    switch (this) {
      case HomeWordmarkStyle.classicLeaf:
        return 'Leaf';
      case HomeWordmarkStyle.interceptor:
        return 'utopia.';
      case HomeWordmarkStyle.editorial:
        return 'Serif';
      case HomeWordmarkStyle.mono:
        return 'Mono';
    }
  }

  String get description {
    switch (this) {
      case HomeWordmarkStyle.classicLeaf:
        return 'Utopia + leaf';
      case HomeWordmarkStyle.interceptor:
        return 'Lowercase + dot';
      case HomeWordmarkStyle.editorial:
        return 'Italic serif';
      case HomeWordmarkStyle.mono:
        return 'Tracked mono';
    }
  }

  static HomeWordmarkStyle fromStorage(String? value) {
    for (final v in HomeWordmarkStyle.values) {
      if (v.name == value) return v;
    }
    return HomeWordmarkStyle.classicLeaf;
  }
}

/// Designer-curated greeting modes beneath the Home header.
enum HomeGreetingStyle {
  dynamic,
  minimal,
  custom,
  hidden;

  String get label {
    switch (this) {
      case HomeGreetingStyle.dynamic:
        return 'Smart';
      case HomeGreetingStyle.minimal:
        return 'Brief';
      case HomeGreetingStyle.custom:
        return 'Note';
      case HomeGreetingStyle.hidden:
        return 'Off';
    }
  }

  String get description {
    switch (this) {
      case HomeGreetingStyle.dynamic:
        return 'Time & day aware';
      case HomeGreetingStyle.minimal:
        return 'Just your name';
      case HomeGreetingStyle.custom:
        return 'Your own line';
      case HomeGreetingStyle.hidden:
        return 'Hidden';
    }
  }

  static HomeGreetingStyle fromStorage(String? value) {
    for (final v in HomeGreetingStyle.values) {
      if (v.name == value) return v;
    }
    return HomeGreetingStyle.dynamic;
  }
}

/// Designer-made card styles for Home Explore shortcuts.
enum HomeExploreCardStyle {
  iconic,
  editorial,
  tonal,
  blueprint;

  String get label {
    switch (this) {
      case HomeExploreCardStyle.iconic:
        return 'Icons';
      case HomeExploreCardStyle.editorial:
        return 'Clean';
      case HomeExploreCardStyle.tonal:
        return 'Badge';
      case HomeExploreCardStyle.blueprint:
        return 'Grid';
    }
  }

  String get description {
    switch (this) {
      case HomeExploreCardStyle.iconic:
        return 'Squared icons';
      case HomeExploreCardStyle.editorial:
        return 'Text-first';
      case HomeExploreCardStyle.tonal:
        return 'Soft icon badge';
      case HomeExploreCardStyle.blueprint:
        return 'Hairline & index';
    }
  }

  static HomeExploreCardStyle fromStorage(String? value) {
    for (final v in HomeExploreCardStyle.values) {
      if (v.name == value) return v;
    }
    return HomeExploreCardStyle.iconic;
  }
}

/// Usage-first shortcuts available in the Home Explore grid.
enum HomeShortcutId {
  campusChat,
  timetable,
  savedFiles,
  friends,
  delve;

  String get title {
    switch (this) {
      case HomeShortcutId.campusChat:
        return 'Campus Chat';
      case HomeShortcutId.timetable:
        return 'Timetable';
      case HomeShortcutId.savedFiles:
        return 'Saved Files';
      case HomeShortcutId.friends:
        return 'Friends';
      case HomeShortcutId.delve:
        return 'Delve';
    }
  }

  String get subtitle {
    switch (this) {
      case HomeShortcutId.campusChat:
        return 'University community';
      case HomeShortcutId.timetable:
        return 'Class grid & schedules';
      case HomeShortcutId.savedFiles:
        return 'Files across devices';
      case HomeShortcutId.friends:
        return 'Direct chats & links';
      case HomeShortcutId.delve:
        return 'Daily word slips';
    }
  }

  IconData get icon {
    switch (this) {
      case HomeShortcutId.campusChat:
        return Icons.forum_outlined;
      case HomeShortcutId.timetable:
        return Icons.calendar_view_week_rounded;
      case HomeShortcutId.savedFiles:
        return Icons.folder_copy_outlined;
      case HomeShortcutId.friends:
        return Icons.people_outline_rounded;
      case HomeShortcutId.delve:
        return Icons.style_outlined;
    }
  }

  String get indexCode {
    switch (this) {
      case HomeShortcutId.campusChat:
        return '01';
      case HomeShortcutId.timetable:
        return '02';
      case HomeShortcutId.savedFiles:
        return '03';
      case HomeShortcutId.friends:
        return '04';
      case HomeShortcutId.delve:
        return '05';
    }
  }

  static HomeShortcutId? fromStorage(String? value) {
    for (final v in HomeShortcutId.values) {
      if (v.name == value) return v;
    }
    return null;
  }
}

/// One-tap designer-curated looks combining palette, typography, texts & cards.
class AppearanceLookPreset {
  const AppearanceLookPreset({
    required this.id,
    required this.label,
    required this.tagline,
    required this.themeKey,
    required this.isDarkLook,
    required this.amoledDark,
    required this.fontStyle,
    required this.wordmarkStyle,
    required this.greetingStyle,
    required this.exploreCardStyle,
    required this.previewColor,
  });

  final String id;
  final String label;
  final String tagline;
  final String themeKey;
  final bool? isDarkLook;
  final bool amoledDark;
  final UtopiaFontStyle fontStyle;
  final HomeWordmarkStyle wordmarkStyle;
  final HomeGreetingStyle greetingStyle;
  final HomeExploreCardStyle exploreCardStyle;
  final Color previewColor;

  String resolveThemeKey(bool currentIsDark) {
    if (id == 'default') {
      return currentIsDark
          ? 'interceptor-default-dark'
          : 'interceptor-default-light';
    }
    return themeKey;
  }
}

const AppearanceLookPreset _defaultLook = AppearanceLookPreset(
  id: 'default',
  label: 'Default',
  tagline: 'Violet',
  themeKey: 'interceptor-default-dark',
  isDarkLook: null,
  amoledDark: false,
  fontStyle: UtopiaFontStyle.geometric,
  wordmarkStyle: HomeWordmarkStyle.classicLeaf,
  greetingStyle: HomeGreetingStyle.dynamic,
  exploreCardStyle: HomeExploreCardStyle.iconic,
  previewColor: Color(0xFFD0BCFF),
);

/// 4 curated dark-mode looks (Professional, Cool, Pro, Aesthetic).
const List<AppearanceLookPreset> kDarkAppearanceLooks = [
  AppearanceLookPreset(
    id: 'studio_dark',
    label: 'Studio',
    tagline: 'Pro',
    themeKey: 'custom-dark-6B8CFF',
    isDarkLook: true,
    amoledDark: false,
    fontStyle: UtopiaFontStyle.geometric,
    wordmarkStyle: HomeWordmarkStyle.interceptor,
    greetingStyle: HomeGreetingStyle.minimal,
    exploreCardStyle: HomeExploreCardStyle.blueprint,
    previewColor: Color(0xFFB6C7FF),
  ),
  AppearanceLookPreset(
    id: 'glacier_dark',
    label: 'Glacier',
    tagline: 'Cool',
    themeKey: 'custom-dark-4ECDC4',
    isDarkLook: true,
    amoledDark: false,
    fontStyle: UtopiaFontStyle.soft,
    wordmarkStyle: HomeWordmarkStyle.interceptor,
    greetingStyle: HomeGreetingStyle.dynamic,
    exploreCardStyle: HomeExploreCardStyle.tonal,
    previewColor: Color(0xFF8CE6DE),
  ),
  AppearanceLookPreset(
    id: 'carbon_dark',
    label: 'Carbon',
    tagline: 'Focus',
    themeKey: 'custom-dark-7B9FE0',
    isDarkLook: true,
    amoledDark: true,
    fontStyle: UtopiaFontStyle.technical,
    wordmarkStyle: HomeWordmarkStyle.mono,
    greetingStyle: HomeGreetingStyle.minimal,
    exploreCardStyle: HomeExploreCardStyle.blueprint,
    previewColor: Color(0xFFA8C7FA),
  ),
  AppearanceLookPreset(
    id: 'dusk_dark',
    label: 'Dusk',
    tagline: 'Art',
    themeKey: 'custom-dark-D08CC4',
    isDarkLook: true,
    amoledDark: false,
    fontStyle: UtopiaFontStyle.editorial,
    wordmarkStyle: HomeWordmarkStyle.editorial,
    greetingStyle: HomeGreetingStyle.dynamic,
    exploreCardStyle: HomeExploreCardStyle.editorial,
    previewColor: Color(0xFFF0BBE6),
  ),
];

/// 4 curated light-mode looks (Professional, Cool, Pro, Aesthetic).
const List<AppearanceLookPreset> kLightAppearanceLooks = [
  AppearanceLookPreset(
    id: 'linen_light',
    label: 'Linen',
    tagline: 'Pro',
    themeKey: 'custom-light-4A66B8',
    isDarkLook: false,
    amoledDark: false,
    fontStyle: UtopiaFontStyle.geometric,
    wordmarkStyle: HomeWordmarkStyle.interceptor,
    greetingStyle: HomeGreetingStyle.minimal,
    exploreCardStyle: HomeExploreCardStyle.blueprint,
    previewColor: Color(0xFF4A66B8),
  ),
  AppearanceLookPreset(
    id: 'sage_light',
    label: 'Sage',
    tagline: 'Cool',
    themeKey: 'custom-light-2E7D70',
    isDarkLook: false,
    amoledDark: false,
    fontStyle: UtopiaFontStyle.soft,
    wordmarkStyle: HomeWordmarkStyle.classicLeaf,
    greetingStyle: HomeGreetingStyle.dynamic,
    exploreCardStyle: HomeExploreCardStyle.tonal,
    previewColor: Color(0xFF2E7D70),
  ),
  AppearanceLookPreset(
    id: 'chalk_light',
    label: 'Chalk',
    tagline: 'Focus',
    themeKey: 'antique-white-light',
    isDarkLook: false,
    amoledDark: false,
    fontStyle: UtopiaFontStyle.technical,
    wordmarkStyle: HomeWordmarkStyle.mono,
    greetingStyle: HomeGreetingStyle.minimal,
    exploreCardStyle: HomeExploreCardStyle.blueprint,
    previewColor: Color(0xFF171717),
  ),
  AppearanceLookPreset(
    id: 'petal_light',
    label: 'Petal',
    tagline: 'Art',
    themeKey: 'custom-light-8A5280',
    isDarkLook: false,
    amoledDark: false,
    fontStyle: UtopiaFontStyle.editorial,
    wordmarkStyle: HomeWordmarkStyle.editorial,
    greetingStyle: HomeGreetingStyle.dynamic,
    exploreCardStyle: HomeExploreCardStyle.editorial,
    previewColor: Color(0xFF8A5280),
  ),
];

/// Returns Default + the 4 curated looks tailored for [isDark].
List<AppearanceLookPreset> appearanceLooksForBrightness(bool isDark) {
  return [
    _defaultLook,
    ...(isDark ? kDarkAppearanceLooks : kLightAppearanceLooks),
  ];
}

const List<String> kCuratedPersonalLines = [
  'Keep it simple.',
  'Less noise, better work.',
  'Show up today.',
  'Do what matters.',
];

/// Central reactive preferences for "Make Utopia your own".
class AppearancePrefs {
  AppearancePrefs._();

  static const _kFontStyleKey = 'appearance_font_style';
  static const _kWordmarkKey = 'appearance_wordmark_style';
  static const _kGreetingStyleKey = 'appearance_greeting_style';
  static const _kCustomGreetingKey = 'appearance_custom_greeting';
  static const _kExploreCardStyleKey = 'appearance_explore_card_style';
  static const _kShortcutOrderKey = 'appearance_shortcut_order';
  static const _kHiddenShortcutsKey = 'appearance_hidden_shortcuts';
  static const _kAmoledDarkKey = 'appearance_amoled_dark';
  static const _kCompactNavBarKey = 'appearance_compact_nav_bar';

  static final ValueNotifier<UtopiaFontStyle> fontStyleNotifier =
      ValueNotifier<UtopiaFontStyle>(UtopiaFontStyle.geometric);
  static final ValueNotifier<HomeWordmarkStyle> wordmarkStyleNotifier =
      ValueNotifier<HomeWordmarkStyle>(HomeWordmarkStyle.classicLeaf);
  static final ValueNotifier<HomeGreetingStyle> greetingStyleNotifier =
      ValueNotifier<HomeGreetingStyle>(HomeGreetingStyle.dynamic);
  static final ValueNotifier<String> customGreetingTextNotifier =
      ValueNotifier<String>('');
  static final ValueNotifier<HomeExploreCardStyle> exploreCardStyleNotifier =
      ValueNotifier<HomeExploreCardStyle>(HomeExploreCardStyle.iconic);
  static final ValueNotifier<List<HomeShortcutId>> shortcutOrderNotifier =
      ValueNotifier<List<HomeShortcutId>>(HomeShortcutId.values.toList());
  static final ValueNotifier<Set<HomeShortcutId>> hiddenShortcutsNotifier =
      ValueNotifier<Set<HomeShortcutId>>(<HomeShortcutId>{});
  static final ValueNotifier<bool> amoledDarkNotifier = ValueNotifier<bool>(
    false,
  );
  static final ValueNotifier<bool> compactNavBarNotifier = ValueNotifier<bool>(
    false,
  );

  /// Bumped whenever any appearance preference changes.
  static final ValueNotifier<int> revisionNotifier = ValueNotifier<int>(0);

  static bool _loaded = false;
  static Timer? _firestoreTimer;

  static void _bump() {
    revisionNotifier.value++;
  }

  static List<HomeShortcutId> get visibleShortcuts {
    final hidden = hiddenShortcutsNotifier.value;
    return shortcutOrderNotifier.value
        .where((id) => !hidden.contains(id))
        .toList();
  }

  static bool get isDefault {
    final order = shortcutOrderNotifier.value;
    final defaultOrder = HomeShortcutId.values;
    final sameOrder = order.length == defaultOrder.length &&
        [
          for (var i = 0; i < order.length; i++) order[i] == defaultOrder[i],
        ].every((e) => e);
    return fontStyleNotifier.value == UtopiaFontStyle.geometric &&
        wordmarkStyleNotifier.value == HomeWordmarkStyle.classicLeaf &&
        greetingStyleNotifier.value == HomeGreetingStyle.dynamic &&
        customGreetingTextNotifier.value.trim().isEmpty &&
        exploreCardStyleNotifier.value == HomeExploreCardStyle.iconic &&
        hiddenShortcutsNotifier.value.isEmpty &&
        sameOrder &&
        !amoledDarkNotifier.value &&
        !compactNavBarNotifier.value;
  }

  static AppearanceLookPreset? matchingLook(
    String currentThemeKey, {
    required bool isDark,
  }) {
    for (final look in appearanceLooksForBrightness(isDark)) {
      if (fontStyleNotifier.value == look.fontStyle &&
          wordmarkStyleNotifier.value == look.wordmarkStyle &&
          greetingStyleNotifier.value == look.greetingStyle &&
          exploreCardStyleNotifier.value == look.exploreCardStyle &&
          amoledDarkNotifier.value == look.amoledDark &&
          currentThemeKey == look.resolveThemeKey(isDark)) {
        return look;
      }
    }
    return null;
  }

  static TextStyle displayStyle({
    double? fontSize,
    FontWeight? fontWeight,
    double? letterSpacing,
    double? height,
    Color? color,
    FontStyle? fontStyle,
  }) {
    return fontStyleNotifier.value.display(
      fontSize: fontSize,
      fontWeight: fontWeight,
      letterSpacing: letterSpacing,
      height: height,
      color: color,
      fontStyle: fontStyle,
    );
  }

  static TextStyle uiStyle({
    double? fontSize,
    FontWeight? fontWeight,
    double? letterSpacing,
    double? height,
    Color? color,
    FontStyle? fontStyle,
  }) {
    return fontStyleNotifier.value.ui(
      fontSize: fontSize,
      fontWeight: fontWeight,
      letterSpacing: letterSpacing,
      height: height,
      color: color,
      fontStyle: fontStyle,
    );
  }

  static Future<void> load({bool force = false}) async {
    if (_loaded && !force) return;
    _firestoreTimer?.cancel();
    _firestoreTimer = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      fontStyleNotifier.value = UtopiaFontStyle.fromStorage(
        prefs.getString(_kFontStyleKey),
      );
      wordmarkStyleNotifier.value = HomeWordmarkStyle.fromStorage(
        prefs.getString(_kWordmarkKey),
      );
      greetingStyleNotifier.value = HomeGreetingStyle.fromStorage(
        prefs.getString(_kGreetingStyleKey),
      );
      customGreetingTextNotifier.value =
          prefs.getString(_kCustomGreetingKey) ?? '';
      exploreCardStyleNotifier.value = HomeExploreCardStyle.fromStorage(
        prefs.getString(_kExploreCardStyleKey),
      );
      shortcutOrderNotifier.value = _decodeOrder(
        prefs.getStringList(_kShortcutOrderKey),
      );
      hiddenShortcutsNotifier.value = _decodeHidden(
        prefs.getStringList(_kHiddenShortcutsKey),
      );
      amoledDarkNotifier.value = prefs.getBool(_kAmoledDarkKey) ?? false;
      compactNavBarNotifier.value =
          prefs.getBool(_kCompactNavBarKey) ?? false;
      _loaded = true;
      _bump();
    } catch (_) {}
  }

  static List<HomeShortcutId> _decodeOrder(List<String>? raw) {
    if (raw == null || raw.isEmpty) {
      return HomeShortcutId.values.toList();
    }
    final seen = <HomeShortcutId>{};
    final result = <HomeShortcutId>[];
    for (final name in raw) {
      final id = HomeShortcutId.fromStorage(name);
      if (id != null && seen.add(id)) {
        result.add(id);
      }
    }
    for (final fallback in HomeShortcutId.values) {
      if (seen.add(fallback)) {
        result.add(fallback);
      }
    }
    return result;
  }

  static Set<HomeShortcutId> _decodeHidden(List<String>? raw) {
    if (raw == null || raw.isEmpty) return <HomeShortcutId>{};
    final result = <HomeShortcutId>{};
    for (final name in raw) {
      final id = HomeShortcutId.fromStorage(name);
      if (id != null) result.add(id);
    }
    return result;
  }

  static Future<void> setFontStyle(UtopiaFontStyle value) async {
    if (fontStyleNotifier.value == value) return;
    fontStyleNotifier.value = value;
    _loaded = true;
    _bump();
    await _savePref((p) => p.setString(_kFontStyleKey, value.name));
    _scheduleFirestoreSync();
  }

  static Future<void> setWordmarkStyle(HomeWordmarkStyle value) async {
    if (wordmarkStyleNotifier.value == value) return;
    wordmarkStyleNotifier.value = value;
    _loaded = true;
    _bump();
    await _savePref((p) => p.setString(_kWordmarkKey, value.name));
    _scheduleFirestoreSync();
  }

  static Future<void> setGreetingStyle(HomeGreetingStyle value) async {
    if (greetingStyleNotifier.value == value) return;
    greetingStyleNotifier.value = value;
    _loaded = true;
    _bump();
    await _savePref((p) => p.setString(_kGreetingStyleKey, value.name));
    _scheduleFirestoreSync();
  }

  static Future<void> setCustomGreetingText(String text) async {
    final trimmed = text.trim();
    if (customGreetingTextNotifier.value == trimmed) return;
    customGreetingTextNotifier.value = trimmed;
    _loaded = true;
    _bump();
    await _savePref((p) => p.setString(_kCustomGreetingKey, trimmed));
    _scheduleFirestoreSync();
  }

  static Future<void> setExploreCardStyle(HomeExploreCardStyle value) async {
    if (exploreCardStyleNotifier.value == value) return;
    exploreCardStyleNotifier.value = value;
    _loaded = true;
    _bump();
    await _savePref((p) => p.setString(_kExploreCardStyleKey, value.name));
    _scheduleFirestoreSync();
  }

  static Future<void> setShortcutOrder(List<HomeShortcutId> order) async {
    final normalized = _decodeOrder(order.map((e) => e.name).toList());
    shortcutOrderNotifier.value = normalized;
    _loaded = true;
    _bump();
    await _savePref(
      (p) => p.setStringList(
        _kShortcutOrderKey,
        normalized.map((e) => e.name).toList(),
      ),
    );
    _scheduleFirestoreSync();
  }

  static Future<void> setShortcutVisible(
    HomeShortcutId id,
    bool visible,
  ) async {
    final next = Set<HomeShortcutId>.from(hiddenShortcutsNotifier.value);
    if (visible) {
      next.remove(id);
    } else {
      next.add(id);
    }
    hiddenShortcutsNotifier.value = next;
    _loaded = true;
    _bump();
    await _savePref(
      (p) => p.setStringList(
        _kHiddenShortcutsKey,
        next.map((e) => e.name).toList(),
      ),
    );
    _scheduleFirestoreSync();
  }

  static Future<void> setAmoledDark(bool enabled) async {
    if (amoledDarkNotifier.value == enabled) return;
    amoledDarkNotifier.value = enabled;
    _loaded = true;
    _bump();
    await _savePref((p) => p.setBool(_kAmoledDarkKey, enabled));
    _scheduleFirestoreSync();
  }

  static Future<void> setCompactNavBar(bool enabled) async {
    if (compactNavBarNotifier.value == enabled) return;
    compactNavBarNotifier.value = enabled;
    _loaded = true;
    _bump();
    await _savePref((p) => p.setBool(_kCompactNavBarKey, enabled));
    _scheduleFirestoreSync();
  }

  static Future<void> applyLookState(AppearanceLookPreset look) async {
    fontStyleNotifier.value = look.fontStyle;
    wordmarkStyleNotifier.value = look.wordmarkStyle;
    greetingStyleNotifier.value = look.greetingStyle;
    exploreCardStyleNotifier.value = look.exploreCardStyle;
    amoledDarkNotifier.value = look.amoledDark;
    _loaded = true;
    _bump();

    _firestoreTimer?.cancel();
    _firestoreTimer = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kFontStyleKey, look.fontStyle.name);
      await prefs.setString(_kWordmarkKey, look.wordmarkStyle.name);
      await prefs.setString(_kGreetingStyleKey, look.greetingStyle.name);
      await prefs.setString(_kExploreCardStyleKey, look.exploreCardStyle.name);
      await prefs.setBool(_kAmoledDarkKey, look.amoledDark);
    } catch (_) {}
    _scheduleFirestoreSync();
  }

  static Future<void> resetAll() async {
    fontStyleNotifier.value = UtopiaFontStyle.geometric;
    wordmarkStyleNotifier.value = HomeWordmarkStyle.classicLeaf;
    greetingStyleNotifier.value = HomeGreetingStyle.dynamic;
    customGreetingTextNotifier.value = '';
    exploreCardStyleNotifier.value = HomeExploreCardStyle.iconic;
    shortcutOrderNotifier.value = HomeShortcutId.values.toList();
    hiddenShortcutsNotifier.value = <HomeShortcutId>{};
    amoledDarkNotifier.value = false;
    compactNavBarNotifier.value = false;
    _loaded = true;
    _bump();

    _firestoreTimer?.cancel();
    _firestoreTimer = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kFontStyleKey);
      await prefs.remove(_kWordmarkKey);
      await prefs.remove(_kGreetingStyleKey);
      await prefs.remove(_kCustomGreetingKey);
      await prefs.remove(_kExploreCardStyleKey);
      await prefs.remove(_kShortcutOrderKey);
      await prefs.remove(_kHiddenShortcutsKey);
      await prefs.remove(_kAmoledDarkKey);
      await prefs.remove(_kCompactNavBarKey);
    } catch (_) {}
    _scheduleFirestoreSync();
  }

  static Future<void> syncFromFirestoreMap(dynamic raw) async {
    if (raw is! Map) return;
    final map = Map<String, dynamic>.from(raw);
    final font = UtopiaFontStyle.fromStorage(map['fontStyle'] as String?);
    final wordmark = HomeWordmarkStyle.fromStorage(
      map['wordmarkStyle'] as String?,
    );
    final greeting = HomeGreetingStyle.fromStorage(
      map['greetingStyle'] as String?,
    );
    final customGreeting = (map['customGreeting'] as String?)?.trim() ?? '';
    final explore = HomeExploreCardStyle.fromStorage(
      map['exploreCardStyle'] as String?,
    );
    final order = _decodeOrder(
      (map['shortcutOrder'] as List?)?.map((e) => e.toString()).toList(),
    );
    final hidden = _decodeHidden(
      (map['hiddenShortcuts'] as List?)?.map((e) => e.toString()).toList(),
    );
    final amoled = (map['amoledDark'] as bool?) ?? false;
    final compactNav = (map['compactNavBar'] as bool?) ?? false;

    fontStyleNotifier.value = font;
    wordmarkStyleNotifier.value = wordmark;
    greetingStyleNotifier.value = greeting;
    customGreetingTextNotifier.value = customGreeting;
    exploreCardStyleNotifier.value = explore;
    shortcutOrderNotifier.value = order;
    hiddenShortcutsNotifier.value = hidden;
    amoledDarkNotifier.value = amoled;
    compactNavBarNotifier.value = compactNav;
    _loaded = true;
    _bump();

    _firestoreTimer?.cancel();
    _firestoreTimer = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kFontStyleKey, font.name);
      await prefs.setString(_kWordmarkKey, wordmark.name);
      await prefs.setString(_kGreetingStyleKey, greeting.name);
      await prefs.setString(_kCustomGreetingKey, customGreeting);
      await prefs.setString(_kExploreCardStyleKey, explore.name);
      await prefs.setStringList(
        _kShortcutOrderKey,
        order.map((e) => e.name).toList(),
      );
      await prefs.setStringList(
        _kHiddenShortcutsKey,
        hidden.map((e) => e.name).toList(),
      );
      await prefs.setBool(_kAmoledDarkKey, amoled);
      await prefs.setBool(_kCompactNavBarKey, compactNav);
    } catch (_) {}
  }

  static Future<void> _savePref(
    Future<bool> Function(SharedPreferences prefs) write,
  ) async {
    _firestoreTimer?.cancel();
    _firestoreTimer = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await write(prefs);
    } catch (_) {}
  }

  static void _scheduleFirestoreSync() {
    try {
      if (Firebase.apps.isEmpty) return;
    } catch (_) {
      return;
    }
    _firestoreTimer?.cancel();
    _firestoreTimer = Timer(const Duration(milliseconds: 650), () {
      unawaited(_persistToFirestore());
    });
  }

  static Future<void> _persistToFirestore() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
        'appearancePrefs': {
          'fontStyle': fontStyleNotifier.value.name,
          'wordmarkStyle': wordmarkStyleNotifier.value.name,
          'greetingStyle': greetingStyleNotifier.value.name,
          'customGreeting': customGreetingTextNotifier.value,
          'exploreCardStyle': exploreCardStyleNotifier.value.name,
          'shortcutOrder':
              shortcutOrderNotifier.value.map((e) => e.name).toList(),
          'hiddenShortcuts':
              hiddenShortcutsNotifier.value.map((e) => e.name).toList(),
          'amoledDark': amoledDarkNotifier.value,
          'compactNavBar': compactNavBarNotifier.value,
        },
      }, SetOptions(merge: true));
    } catch (_) {}
  }
}

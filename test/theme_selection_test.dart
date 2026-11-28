import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:utopia_app/main.dart';

void main() {
  group('Chrome-style theme selection', () {
    test('preserves default theme as fallback and 15th palette option', () {
      final defaultDark = U.themeForKey(null);
      expect(defaultDark.key, 'interceptor-default-dark');
      expect(defaultDark.primary, const Color(0xFFD0BCFF));
      expect(defaultDark.isDark, isTrue);

      final darkThemes = U.themesForBrightness(true);
      final lightThemes = U.themesForBrightness(false);

      expect(darkThemes.length, 15);
      expect(lightThemes.length, 15);
      expect(darkThemes.last.key, 'interceptor-default-dark');
      expect(lightThemes.last.key, 'interceptor-default-light');
    });

    test('switches dark and light counterparts for Chrome presets', () {
      final darkThemes = U.themesForBrightness(true);
      for (final dark in darkThemes) {
        final lightKey = U.counterpartKey(dark.key, false);
        final light = U.themeForKey(lightKey);
        expect(light.isDark, isFalse);
        expect(light.accentId, dark.accentId);
        expect(U.counterpartKey(light.key, true), dark.key);
      }
    });

    test('supports custom color keys and dark/light counterparts', () {
      const seed = Color(0xFF1A73E8);
      final darkKey = U.customThemeKey(seed, true);
      expect(darkKey, 'custom-dark-1A73E8');
      expect(U.isCustomThemeKey(darkKey), isTrue);

      final darkTheme = U.themeForKey(darkKey);
      expect(darkTheme.isDark, isTrue);
      expect(darkTheme.label, 'Custom');
      expect(darkTheme.description, '#1A73E8');

      final lightKey = U.counterpartKey(darkKey, false);
      expect(lightKey, 'custom-light-1A73E8');

      final lightTheme = U.themeForKey(lightKey);
      expect(lightTheme.isDark, isFalse);
      expect(lightTheme.description, '#1A73E8');
    });

    test('retains backward compatibility with legacy Interceptor keys', () {
      final emerald = U.themeForKey('interceptor-emerald-dark');
      expect(emerald.label, 'Emerald Forest');
      expect(emerald.isDark, isTrue);

      final emeraldLightKey = U.counterpartKey(emerald.key, false);
      expect(emeraldLightKey, 'interceptor-emerald-light');
    });
  });
}

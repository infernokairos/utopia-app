import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/main.dart';
import 'package:utopia_app/screens/focus_screen.dart';

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = math.max(la, lb);
  final darker = math.min(la, lb);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  group('Chrome-style theme selection', () {
    test('preserves default theme as fallback and 16th palette option', () {
      final defaultDark = U.themeForKey(null);
      expect(defaultDark.key, 'interceptor-default-dark');
      expect(defaultDark.primary, const Color(0xFFD0BCFF));
      expect(defaultDark.isDark, isTrue);

      final darkThemes = U.themesForBrightness(true);
      final lightThemes = U.themesForBrightness(false);

      expect(darkThemes.length, 16);
      expect(lightThemes.length, 16);
      expect(darkThemes.last.key, 'interceptor-default-dark');
      expect(lightThemes.last.key, 'interceptor-default-light');
    });

    test('includes pure black and white Antique Black and Antique White themes', () {
      final antiqueBlack = U.themeForKey('antique-black-dark');
      expect(antiqueBlack.label, 'Antique Black');
      expect(antiqueBlack.isDark, isTrue);
      expect(antiqueBlack.bg, const Color(0xFF000000));
      expect(antiqueBlack.text, const Color(0xFFFFFFFF));
      expect(antiqueBlack.primary, const Color(0xFFFFFFFF));

      final antiqueWhiteKey = U.counterpartKey(antiqueBlack.key, false);
      expect(antiqueWhiteKey, 'antique-white-light');

      final antiqueWhite = U.themeForKey(antiqueWhiteKey);
      expect(antiqueWhite.label, 'Antique White');
      expect(antiqueWhite.isDark, isFalse);
      expect(antiqueWhite.bg, const Color(0xFFFFFFFF));
      expect(antiqueWhite.text, const Color(0xFF000000));
      expect(antiqueWhite.primary, const Color(0xFF000000));
      expect(U.counterpartKey(antiqueWhite.key, true), 'antique-black-dark');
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

    test('maintains clear surface separation and WCAG text/accent contrast across all themes', () {
      final allThemes = [
        ...U.themesForBrightness(true),
        ...U.themesForBrightness(false),
        U.themeForKey(U.customThemeKey(const Color(0xFF1A73E8), true)),
        U.themeForKey(U.customThemeKey(const Color(0xFF1A73E8), false)),
        U.themeForKey(U.customThemeKey(const Color(0xFF808080), true)),
        U.themeForKey(U.customThemeKey(const Color(0xFFFFD600), true)),
      ];

      for (final theme in allThemes) {
        final cs = theme.colorScheme;
        // Distinct surface elevation steps (no muddy blending)
        if (theme.isDark) {
          expect(
            cs.surfaceContainerLow.computeLuminance(),
            greaterThan(cs.surfaceContainerLowest.computeLuminance()),
            reason: '${theme.key} surfaceContainerLow > surfaceContainerLowest',
          );
          expect(
            cs.surfaceContainer.computeLuminance(),
            greaterThan(cs.surfaceContainerLow.computeLuminance() + 0.005),
            reason: '${theme.key} surfaceContainer > surfaceContainerLow',
          );
          expect(
            cs.surfaceContainerHigh.computeLuminance(),
            greaterThan(cs.surfaceContainer.computeLuminance() + 0.008),
            reason: '${theme.key} surfaceContainerHigh > surfaceContainer',
          );
        } else {
          expect(
            cs.surfaceContainerLowest.computeLuminance(),
            greaterThan(cs.surfaceContainerLow.computeLuminance()),
            reason: '${theme.key} surfaceContainerLowest > surfaceContainerLow',
          );
          expect(
            cs.surfaceContainerLow.computeLuminance(),
            greaterThan(cs.surfaceContainer.computeLuminance() + 0.03),
            reason: '${theme.key} surfaceContainerLow > surfaceContainer',
          );
          expect(
            cs.surfaceContainer.computeLuminance(),
            greaterThan(cs.surfaceContainerHigh.computeLuminance() + 0.03),
            reason: '${theme.key} surfaceContainer > surfaceContainerHigh',
          );
        }

        // Readable text, accent, and container contrasts
        expect(
          _contrastRatio(cs.onSurface, cs.surfaceContainer),
          greaterThanOrEqualTo(9.0),
          reason: '${theme.key} onSurface on card',
        );
        expect(
          _contrastRatio(cs.onSurfaceVariant, cs.surfaceContainer),
          greaterThanOrEqualTo(4.5),
          reason: '${theme.key} onSurfaceVariant on card',
        );
        expect(
          _contrastRatio(cs.primary, cs.surfaceContainer),
          greaterThanOrEqualTo(4.5),
          reason: '${theme.key} primary on card',
        );
        expect(
          _contrastRatio(cs.onPrimary, cs.primary),
          greaterThanOrEqualTo(4.5),
          reason: '${theme.key} onPrimary on primary',
        );
        expect(
          _contrastRatio(cs.onPrimaryContainer, cs.primaryContainer),
          greaterThanOrEqualTo(4.5),
          reason: '${theme.key} onPrimaryContainer on primaryContainer',
        );
      }
    });

    test('cycleNextTheme advances through same-brightness presets and wraps', () {
      SharedPreferences.setMockInitialValues({});
      U.applyTheme('interceptor-default-dark');
      final first = U.cycleNextTheme();
      expect(first.key, 'chrome-royal-blue-dark');
      expect(first.isDark, isTrue);

      final second = U.cycleNextTheme();
      expect(second.key, 'chrome-graphite-dark');
      expect(second.isDark, isTrue);

      U.applyTheme('interceptor-default-light');
      final lightNext = U.cycleNextTheme();
      expect(lightNext.key, 'chrome-royal-blue-light');
      expect(lightNext.isDark, isFalse);

      // Restore default
      U.applyTheme('interceptor-default-dark');
    });

    testWidgets('double-tapping utopia title on FocusScreen switches theme with animated feedback', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      U.applyTheme('interceptor-default-dark');
      addTearDown(() => U.applyTheme('interceptor-default-dark'));

      await tester.pumpWidget(
        ValueListenableBuilder<AppTheme>(
          valueListenable: appThemeNotifier,
          builder: (context, theme, _) {
            return MaterialApp(
              theme: ThemeData.from(colorScheme: theme.colorScheme),
              themeAnimationDuration: const Duration(milliseconds: 380),
              home: const FocusScreen(),
            );
          },
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      final titleFinder = find.byKey(FocusScreen.titleKey);
      expect(titleFinder, findsOneWidget);

      // Fast double-tap on "utopia."
      await tester.tap(titleFinder);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(titleFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      expect(U.currentThemeKey, 'chrome-royal-blue-dark');
      expect(find.text('Royal Blue'), findsOneWidget);

      // Second fast double-tap advances to Graphite
      await tester.tap(titleFinder);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(titleFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      expect(U.currentThemeKey, 'chrome-graphite-dark');
      expect(find.text('Graphite'), findsOneWidget);

      // Wait out animation + badge hide + firestore debounce timers cleanly
      await tester.pump(const Duration(milliseconds: 1800));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('Graphite'), findsNothing);
    });
  });
}

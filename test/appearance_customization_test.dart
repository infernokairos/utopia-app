import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/main.dart';
import 'package:utopia_app/screens/appearance_screen.dart';
import 'package:utopia_app/screens/focus_screen.dart';
import 'package:utopia_app/services/appearance_prefs.dart';
import 'package:utopia_app/services/do_you_know_service.dart';
import 'package:utopia_app/widgets/dynamic_home_greeting.dart';
import 'package:utopia_app/widgets/home_attendance_cards.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    U.applyTheme('interceptor-default-dark');
    await AppearancePrefs.resetAll();
    await HomeAttendancePrefs.setVariant(HomeAttendanceVariant.gyroShip);
    await HomeAttendancePrefs.setColorByPercentage(true);
    DoYouKnowService.instance.resetForTesting(loaded: true);
  });

  tearDown(() async {
    await AppearancePrefs.resetAll();
    U.applyTheme('interceptor-default-dark');
  });

  group('AppearancePrefs persistence and presets', () {
    test('loads defaults and persists custom settings', () async {
      expect(AppearancePrefs.isDefault, isTrue);
      expect(AppearancePrefs.visibleShortcuts, HomeShortcutId.values);

      await AppearancePrefs.setFontStyle(UtopiaFontStyle.editorial);
      await AppearancePrefs.setWordmarkStyle(HomeWordmarkStyle.interceptor);
      await AppearancePrefs.setGreetingStyle(HomeGreetingStyle.custom);
      await AppearancePrefs.setCustomGreetingText('Ship calmly.');
      await AppearancePrefs.setExploreCardStyle(HomeExploreCardStyle.blueprint);
      await AppearancePrefs.setAmoledDark(true);
      await AppearancePrefs.setCompactNavBar(true);
      await AppearancePrefs.setShortcutVisible(HomeShortcutId.delve, false);
      await AppearancePrefs.setShortcutOrder([
        HomeShortcutId.savedFiles,
        HomeShortcutId.timetable,
        HomeShortcutId.campusChat,
        HomeShortcutId.friends,
        HomeShortcutId.delve,
      ]);

      expect(AppearancePrefs.isDefault, isFalse);

      // Force reload from SharedPreferences
      await AppearancePrefs.load(force: true);

      expect(AppearancePrefs.fontStyleNotifier.value, UtopiaFontStyle.editorial);
      expect(
        AppearancePrefs.wordmarkStyleNotifier.value,
        HomeWordmarkStyle.interceptor,
      );
      expect(
        AppearancePrefs.greetingStyleNotifier.value,
        HomeGreetingStyle.custom,
      );
      expect(AppearancePrefs.customGreetingTextNotifier.value, 'Ship calmly.');
      expect(
        AppearancePrefs.exploreCardStyleNotifier.value,
        HomeExploreCardStyle.blueprint,
      );
      expect(AppearancePrefs.amoledDarkNotifier.value, isTrue);
      expect(AppearancePrefs.compactNavBarNotifier.value, isTrue);
      expect(AppearancePrefs.visibleShortcuts, [
        HomeShortcutId.savedFiles,
        HomeShortcutId.timetable,
        HomeShortcutId.campusChat,
        HomeShortcutId.friends,
      ]);
    });

    test('provides 4 dark + 4 light curated looks alongside Default', () async {
      final darkLooks = appearanceLooksForBrightness(true);
      final lightLooks = appearanceLooksForBrightness(false);
      expect(darkLooks.length, 5);
      expect(lightLooks.length, 5);
      expect(darkLooks.first.id, 'default');
      expect(lightLooks.first.id, 'default');

      final carbon = darkLooks.firstWhere((l) => l.id == 'carbon_dark');
      await AppearancePrefs.applyLookState(carbon);
      U.applyTheme(carbon.resolveThemeKey(true));

      expect(AppearancePrefs.fontStyleNotifier.value, UtopiaFontStyle.technical);
      expect(AppearancePrefs.wordmarkStyleNotifier.value, HomeWordmarkStyle.mono);
      expect(
        AppearancePrefs.exploreCardStyleNotifier.value,
        HomeExploreCardStyle.blueprint,
      );
      expect(AppearancePrefs.amoledDarkNotifier.value, isTrue);
      expect(
        AppearancePrefs.matchingLook(U.currentThemeKey, isDark: true)?.id,
        'carbon_dark',
      );
    });
  });

  group('AppearanceScreen & Home integration', () {
    testWidgets('renders studio sections and applies curated look + greeting', (
      tester,
    ) async {
      await tester.pumpWidget(
        ValueListenableBuilder<AppTheme>(
          valueListenable: appThemeNotifier,
          builder: (context, theme, _) {
            return MaterialApp(
              theme: ThemeData.from(colorScheme: theme.colorScheme),
              home: const AppearanceScreen(),
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Make Utopia your own'), findsOneWidget);
      expect(find.text('Curated looks'), findsOneWidget);
      expect(find.text('Colors'), findsOneWidget);
      expect(find.text('Texts'), findsOneWidget);
      expect(find.text('Cards'), findsOneWidget);
      expect(find.text('Interface'), findsOneWidget);

      // Tap Studio dark look preset
      await tester.tap(find.text('Studio'));
      await tester.pumpAndSettle();

      expect(
        AppearancePrefs.wordmarkStyleNotifier.value,
        HomeWordmarkStyle.interceptor,
      );
      expect(
        AppearancePrefs.exploreCardStyleNotifier.value,
        HomeExploreCardStyle.blueprint,
      );

      // Switch greeting to Note (custom) and tap a curated line
      await tester.scrollUntilVisible(
        find.text('Note'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Note'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Note'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Keep it simple.').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep it simple.').last);
      await tester.pumpAndSettle();
      expect(
        AppearancePrefs.customGreetingTextNotifier.value,
        'Keep it simple.',
      );
    });

    testWidgets(
      'DynamicHomeGreeting respects Minimal, Personal, and Off modes',
      (tester) async {
        final sample = HomeGreetingData(
          id: 'test',
          template: 'Fresh slate today, {name}.',
          name: 'John',
          dateLabel: 'Sat, Dec 26',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: DynamicHomeGreeting(data: sample)),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Fresh slate today'), findsOneWidget);

        await AppearancePrefs.setGreetingStyle(HomeGreetingStyle.minimal);
        await tester.pumpAndSettle();
        expect(find.textContaining('Hey John.'), findsOneWidget);

        await AppearancePrefs.setGreetingStyle(HomeGreetingStyle.custom);
        await AppearancePrefs.setCustomGreetingText('Quiet focus.');
        await tester.pumpAndSettle();
        expect(find.text('Quiet focus.'), findsOneWidget);

        await AppearancePrefs.setGreetingStyle(HomeGreetingStyle.hidden);
        await tester.pumpAndSettle();
        expect(find.text('Quiet focus.'), findsNothing);
        expect(find.text('Sat, Dec 26'), findsNothing);
      },
    );

    testWidgets(
      'FocusScreen respects wordmark style, card style, and hidden shortcuts',
      (tester) async {
        await AppearancePrefs.setWordmarkStyle(HomeWordmarkStyle.interceptor);
        await AppearancePrefs.setExploreCardStyle(
          HomeExploreCardStyle.blueprint,
        );
        await AppearancePrefs.setShortcutVisible(HomeShortcutId.delve, false);

        await tester.pumpWidget(
          ValueListenableBuilder<AppTheme>(
            valueListenable: appThemeNotifier,
            builder: (context, theme, _) {
              return MaterialApp(
                theme: ThemeData.from(colorScheme: theme.colorScheme),
                home: const FocusScreen(),
              );
            },
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(find.byKey(FocusScreen.titleKey), findsOneWidget);
        expect(find.text('Campus Chat'), findsOneWidget);
        expect(find.text('Timetable'), findsOneWidget);
        expect(find.text('Delve'), findsNothing);
      },
    );
  });
}

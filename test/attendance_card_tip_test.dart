import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/services/attendance_card_tip_service.dart';
import 'package:utopia_app/theme/m3_expressive_theme.dart';
import 'package:utopia_app/widgets/attendance_card_tip_indicator.dart';
import 'package:utopia_app/widgets/home_attendance_cards.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AttendanceCardTipService.instance.resetForTesting();
    HomeAttendancePrefs.variantNotifier.value = HomeAttendanceVariant.gyroShip;
    HomeAttendancePrefs.colorByPercentageNotifier.value = true;
  });

  ThemeData buildTheme({bool isDark = true}) {
    final cs = M3ThemeFactory.createColorScheme(
      seedColor: M3ThemeFactory.monochromeSeed,
      isDark: isDark,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      scaffoldBackgroundColor: cs.surfaceContainerLowest,
    );
  }

  const sampleSnapshot = HomeAttendanceSnapshot(
    hasSelectedUniversity: true,
    isConnected: true,
    overallPercentage: 84.2,
    totalAttended: 155,
    totalClasses: 184,
    targetRatio: 0.75,
  );

  group('AttendanceCardTipService', () {
    test('stays hidden on first two opens and shows from third open onwards',
        () async {
      final svc = AttendanceCardTipService.instance;

      // Open 1
      await svc.recordAppOpen();
      await svc.recordAppOpen(); // duplicate call in same session ignored
      expect(svc.openCount, 1);
      expect(svc.shouldShowTip, isFalse);

      // Open 2
      svc.resetSession();
      await svc.recordAppOpen();
      expect(svc.openCount, 2);
      expect(svc.shouldShowTip, isFalse);

      // Open 3
      svc.resetSession();
      await svc.recordAppOpen();
      expect(svc.openCount, 3);
      expect(svc.shouldShowTip, isTrue);
    });

    test('OK without checkbox dismisses session only; OK with checkbox disables permanently',
        () async {
      final svc = AttendanceCardTipService.instance;
      svc.resetForTesting(loaded: true, openCount: 3);
      expect(svc.shouldShowTip, isTrue);

      // Acknowledge without Don't show again
      await svc.acknowledge(dontShowAgain: false);
      expect(svc.shouldShowTip, isFalse);
      expect(svc.isPermanentlyDisabled, isFalse);

      // Next session still shows the tip
      svc.resetSession();
      await svc.recordAppOpen();
      expect(svc.openCount, 4);
      expect(svc.shouldShowTip, isTrue);

      // Acknowledge WITH Don't show again
      await svc.acknowledge(dontShowAgain: true);
      expect(svc.shouldShowTip, isFalse);
      expect(svc.isPermanentlyDisabled, isTrue);

      // Subsequent app loads keep it hidden
      svc.resetForTesting();
      await svc.load();
      expect(svc.isPermanentlyDisabled, isTrue);
      await svc.recordAppOpen();
      expect(svc.shouldShowTip, isFalse);
    });
  });

  group('AttendanceCardTipIndicator', () {
    testWidgets('hidden below min opens and renders full hierarchy once eligible',
        (tester) async {
      final svc = AttendanceCardTipService.instance;
      svc.resetForTesting(loaded: true, openCount: 2);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: Scaffold(
            body: AttendanceCardTipIndicator(service: svc),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Long press to change this'), findsNothing);

      svc.resetSession();
      await svc.recordAppOpen();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('CARD TIP'), findsOneWidget);
      expect(find.text('Long press to change this'), findsOneWidget);
      expect(find.text('20 styles'), findsOneWidget);
      expect(find.text("Don't show this again"), findsOneWidget);
      expect(find.text('OK'), findsOneWidget);
    });

    testWidgets('fits text cleanly without ellipsis or overflow on narrow screens and large text scale',
        (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final svc = AttendanceCardTipService.instance;
      svc.resetForTesting(loaded: true, openCount: 3);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
            child: Scaffold(
              body: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: AttendanceCardTipIndicator(service: svc),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));

      expect(tester.takeException(), isNull);
      for (final text in tester.widgetList<Text>(find.byType(Text))) {
        expect(text.overflow, isNot(TextOverflow.ellipsis));
      }
      expect(find.text('Long press to change this'), findsOneWidget);
      expect(find.text("Don't show this again"), findsOneWidget);
      expect(find.text('20 styles'), findsOneWidget);
      expect(find.text('OK'), findsOneWidget);
    });

    testWidgets('tapping OK with unchecked box dismisses for session only',
        (tester) async {
      final svc = AttendanceCardTipService.instance;
      svc.resetForTesting(loaded: true, openCount: 3);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(isDark: false),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: AttendanceCardTipIndicator(service: svc),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));

      await tester.tap(find.text('OK'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(svc.isDismissedThisSession, isTrue);
      expect(svc.isPermanentlyDisabled, isFalse);
      expect(find.text('Long press to change this'), findsNothing);
    });

    testWidgets('checking Dont show this again and tapping OK disables forever',
        (tester) async {
      final svc = AttendanceCardTipService.instance;
      svc.resetForTesting(loaded: true, openCount: 3);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: AttendanceCardTipIndicator(service: svc),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));

      await tester.tap(find.text("Don't show this again"));
      await tester.pump();

      final checkbox = tester.widget<Checkbox>(find.byType(Checkbox));
      expect(checkbox.value, isTrue);

      await tester.tap(find.text('OK'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(svc.isPermanentlyDisabled, isTrue);
      expect(find.text('Long press to change this'), findsNothing);

      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getBool(AttendanceCardTipService.dontShowAgainPrefKey),
        isTrue,
      );
    });
  });

  group('HomeAttendanceCardHost onLongPress', () {
    testWidgets('long pressing card opens style sheet and changes variant without firing onTap',
        (tester) async {
      tester.view.physicalSize = const Size(400, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var tapCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: Builder(
                builder: (context) => ValueListenableBuilder<HomeAttendanceVariant>(
                  valueListenable: HomeAttendancePrefs.variantNotifier,
                  builder: (context, variant, _) => HomeAttendanceCardHost(
                    variant: variant,
                    snapshot: sampleSnapshot,
                    onTap: () => tapCount++,
                    onLongPress: () => showAttendanceCardStyleSheet(
                      context,
                      previewSnapshot: sampleSnapshot,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 220));

      // Long press the active gyroShip card
      await tester.longPress(find.byType(HomeAttendanceCardHost));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(tapCount, 0);
      expect(find.text('Attendance card style'), findsOneWidget);

      // Select a different card style (e.g., 1 · Swiss)
      await tester.tap(find.text('Can skip'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        HomeAttendancePrefs.variantNotifier.value,
        HomeAttendanceVariant.editorialSplit,
      );

      // Long press also works on non-motion and disconnected fallback cards
      var longPressCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: HomeAttendanceCardHost(
                variant: HomeAttendanceVariant.miniRing,
                snapshot: const HomeAttendanceSnapshot(
                  hasSelectedUniversity: true,
                  isConnected: false,
                ),
                onTap: () => tapCount++,
                onLongPress: () => longPressCount++,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 220));

      await tester.longPress(find.byType(HomeAttendanceCardHost));
      await tester.pump();
      expect(longPressCount, 1);
      expect(tapCount, 0);
    });
  });
}

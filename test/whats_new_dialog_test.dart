import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/services/app_update_service.dart';
import 'package:utopia_app/theme/m3_expressive_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('AppUpdateService release feature parsing', () {
    test('parses dash-prefixed items as bullets and skips empty lines', () {
      const raw = '''
- Faster attendance sync
  -Cleaner timetable cards

• Improved dark contrast
---
''';
      final items = AppUpdateService.parseReleaseFeatures(raw);
      expect(items, const [
        ReleaseFeatureLine(text: 'Faster attendance sync', isBullet: true),
        ReleaseFeatureLine(text: 'Cleaner timetable cards', isBullet: true),
        ReleaseFeatureLine(text: 'Improved dark contrast', isBullet: true),
      ]);
    });

    test('preserves plain non-bullet lines without leading dash', () {
      const raw = '''
Highlights in this release:
- New focus timer
''';
      final items = AppUpdateService.parseReleaseFeatures(raw);
      expect(items, const [
        ReleaseFeatureLine(
          text: 'Highlights in this release:',
          isBullet: false,
        ),
        ReleaseFeatureLine(text: 'New focus timer', isBullet: true),
      ]);
    });

    test('formats clean release version label without build number', () {
      expect(AppUpdateService.formatVersionLabel('5.1.2+51'), 'v5.1.2');
      expect(AppUpdateService.formatVersionLabel('v5.2.0'), 'v5.2.0');
      expect(AppUpdateService.formatVersionLabel('5.2.0'), 'v5.2.0');
    });
  });

  testWidgets('showWhatsNewDialog displays release version and bullet dots', (
    tester,
  ) async {
    final cs = M3ThemeFactory.createColorScheme(
      seedColor: M3ThemeFactory.monochromeSeed,
      isDark: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: cs,
          scaffoldBackgroundColor: cs.surfaceContainerLowest,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () {
                  AppUpdateService.showWhatsNewDialog(
                    context,
                    version: '5.1.2+51',
                    featuresText: '- Faster sync\n- Cleaner timetable',
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('v5.1.2'), findsOneWidget);
    expect(find.text('Faster sync'), findsOneWidget);
    expect(find.text('Cleaner timetable'), findsOneWidget);
    expect(find.text('Got it'), findsOneWidget);

    // Each '-' line renders a 5x5 circular dot instead of literal '-'
    final dotFinder = find.byWidgetPredicate((widget) {
      if (widget is Container && widget.decoration is BoxDecoration) {
        final dec = widget.decoration! as BoxDecoration;
        return dec.shape == BoxShape.circle;
      }
      return false;
    });
    expect(dotFinder, findsNWidgets(2));

    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.text('Faster sync'), findsNothing);
  });

  testWidgets('maybeShowWhatsNew only shows once per release version', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final cs = M3ThemeFactory.createColorScheme(
      seedColor: M3ThemeFactory.monochromeSeed,
      isDark: true,
    );
    const info = UtopiaUpdateInfo(
      currentVersion: '5.1.2',
      latestVersion: '5.1.2',
      minSupportedVersion: '0.0.0',
      title: 'Update available',
      message: '',
      storeUrl: AppUpdateService.defaultStoreUrl,
      isForced: false,
      hasUpdate: false,
      enabled: true,
      whatsNewEnabled: true,
      whatsNewFeatures: '- One-time feature notice',
    );

    late BuildContext capturedContext;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true, colorScheme: cs),
        home: Builder(
          builder: (context) {
            capturedContext = context;
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    );

    var shownFirst = false;
    final firstFuture = AppUpdateService.maybeShowWhatsNew(
      capturedContext,
      info,
    ).then((v) => shownFirst = v);

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('One-time feature notice'), findsOneWidget);

    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    await firstFuture;
    expect(shownFirst, isTrue);

    // Reopening on the same version must not show it again.
    final shownSecond = await AppUpdateService.maybeShowWhatsNew(
      capturedContext,
      info,
    );
    await tester.pumpAndSettle();
    expect(shownSecond, isFalse);
    expect(find.text('One-time feature notice'), findsNothing);
  });
}

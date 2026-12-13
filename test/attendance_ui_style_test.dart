import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/screens/attendance_screen.dart';
import 'package:utopia_app/screens/attendance_what_if_tab.dart';
import 'package:utopia_app/theme/m3_expressive_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async => null,
    );
  });

  ThemeData buildTestTheme() {
    final cs = M3ThemeFactory.createColorScheme(
      seedColor: M3ThemeFactory.monochromeSeed,
      isDark: true,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      scaffoldBackgroundColor: cs.surfaceContainerLowest,
    );
  }

  group('Attendance UI style chooser & 3-dot setting', () {
    testWidgets(
      'prompts first-time user with Classic/Minimal preview, saves choice, and exposes option in 3-dot menu',
      (tester) async {
        SharedPreferences.setMockInitialValues({});

        await tester.pumpWidget(
          MaterialApp(
            theme: buildTestTheme(),
            home: const AttendanceScreen(),
          ),
        );

        // Let async credential/pref loading and post-frame prompt run.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        // First-time prompt should appear with Classic and Minimal previews.
        expect(find.text('Choose Attendance UI'), findsOneWidget);
        expect(find.text('Classic'), findsOneWidget);
        expect(find.text('Minimal'), findsOneWidget);
        expect(find.text('Use Minimal UI'), findsOneWidget);

        // Select Classic preview card.
        await tester.tap(find.text('Classic'));
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.text('Use Classic UI'), findsOneWidget);

        // Confirm Classic UI.
        await tester.ensureVisible(find.text('Use Classic UI'));
        await tester.tap(find.text('Use Classic UI'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump();

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('attendance_ui_style'), 'classic');
        expect(find.text('Choose Attendance UI'), findsNothing);

        // Open 3-dot settings menu and verify the UI style option is shown.
        await tester.tap(find.byIcon(Icons.more_vert_rounded));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();

        expect(find.text('Attendance UI'), findsOneWidget);
        expect(find.text('Classic (Gradient & Glass)'), findsOneWidget);

        // Tap Attendance UI option to re-open preview sheet and switch to Minimal.
        await tester.tap(find.text('Attendance UI'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump();

        expect(find.text('Attendance UI Style'), findsOneWidget);
        await tester.tap(find.text('Minimal'));
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.text('Use Minimal UI'), findsOneWidget);

        await tester.ensureVisible(find.text('Use Minimal UI'));
        await tester.tap(find.text('Use Minimal UI'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump();

        expect(prefs.getString('attendance_ui_style'), 'minimal');
        expect(find.text('Attendance UI Style'), findsNothing);
      },
    );

    testWidgets(
      'does not auto-prompt when preference is already saved',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'attendance_ui_style': 'classic',
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildTestTheme(),
            home: const AttendanceScreen(),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Choose Attendance UI'), findsNothing);
      },
    );
  });

  group('AttendanceWhatIfTab Classic vs Minimal UI', () {
    final sampleData = <String, dynamic>{
      'overallPercentage': 80.0,
      'totalClasses': 50,
      'totalAttended': 40,
      'subjects': [
        {
          'subject': 'Operating Systems',
          'totalClasses': 25,
          'attendedClasses': 20,
          'percentage': 80.0,
        },
      ],
    };

    testWidgets('renders Classic What-If styling with all features intact', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTestTheme(),
          home: Scaffold(
            body: AttendanceWhatIfTab(
              attendanceData: sampleData,
              targetPercentage: 75,
              isColoredMode: true,
              isClassicUi: true,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('CURRENT STATUS'), findsOneWidget);
      expect(find.text('BUNK / SKIP CLASSES'), findsOneWidget);
      expect(find.text('ATTEND CLASSES'), findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, -450));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('QUICK BUNK ⇄ RECOVERY MATRIX'), findsOneWidget);
    });

    testWidgets('renders Minimal What-If styling with all features intact', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTestTheme(),
          home: Scaffold(
            body: AttendanceWhatIfTab(
              attendanceData: sampleData,
              targetPercentage: 75,
              isColoredMode: true,
              isClassicUi: false,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Current'), findsOneWidget);
      expect(find.text('Bunk classes'), findsOneWidget);
      expect(find.text('Attend classes'), findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, -450));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Quick scenarios'), findsOneWidget);
    });
  });
}

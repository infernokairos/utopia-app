import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/screens/attendance_screen.dart';
import 'package:utopia_app/screens/attendance_what_if_tab.dart';
import 'package:utopia_app/services/attendance_history_service.dart';
import 'package:utopia_app/services/attendance_service.dart';
import 'package:utopia_app/theme/m3_expressive_theme.dart';
import 'package:utopia_app/utils/attendance_subject_utils.dart';
import 'package:utopia_app/widgets/attendance_3d_chart.dart';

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

  tearDown(() async {
    AttendanceService.debugLiveFetcherOverride = null;
    AttendanceService.debugMarksFetcherOverride = null;
    AttendanceHistoryService.nowProvider = DateTime.now;
    await AttendanceService.clearSessionCache();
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

  List<Map<String, dynamic>> build29DuplicateSubjectsPayload() {
    return [
      {
        'subject': 'Operating Systems',
        'totalClasses': 20,
        'attendedClasses': 17,
        'percentage': 85.0,
      },
      for (var i = 0; i < 29; i++)
        {
          'subject': i % 2 == 0 ? 'DEVOPS' : ' devops  ',
          'totalClasses': 10,
          'attendedClasses': 5,
          'percentage': 50.0,
        },
      {
        'subject': 'Algorithms',
        'totalClasses': 20,
        'attendedClasses': 16,
        'percentage': 80.0,
      },
    ];
  }

  group('groupAttendanceSubjects', () {
    test('groups 29 duplicate names into 1 error-data entry preserving order', () {
      final raw = build29DuplicateSubjectsPayload();
      final grouped = groupAttendanceSubjects(raw);

      expect(grouped.length, 3);
      expect(grouped[0].name, 'Operating Systems');
      expect(grouped[0].isErrorData, isFalse);
      expect(grouped[0].duplicateCount, 1);

      expect(grouped[1].name, 'DEVOPS');
      expect(grouped[1].isErrorData, isTrue);
      expect(grouped[1].duplicateCount, 29);
      expect(grouped[1].hasUniformValues, isTrue);

      expect(grouped[2].name, 'Algorithms');
      expect(grouped[2].isErrorData, isFalse);
      expect(grouped[2].duplicateCount, 1);
    });

    test('detects differing values inside duplicate entries', () {
      final grouped = groupAttendanceSubjects([
        {
          'subject': 'DBMS',
          'totalClasses': 10,
          'attendedClasses': 8,
          'percentage': 80.0,
        },
        {
          'subject': 'DBMS',
          'totalClasses': 12,
          'attendedClasses': 6,
          'percentage': 50.0,
        },
      ]);

      expect(grouped.length, 1);
      expect(grouped.first.isErrorData, isTrue);
      expect(grouped.first.duplicateCount, 2);
      expect(grouped.first.hasUniformValues, isFalse);
    });
  });

  group('Duplicate subject UI grouping', () {
    testWidgets(
      'AttendanceScreen groups 29 duplicate subjects into 1 error-data card and opens details sheet',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'attendance_ui_style': 'minimal',
        });

        AttendanceService.debugLiveFetcherOverride = (
          rollNumber,
          password, {
          required college,
          required fromDate,
          required toDate,
          required mode,
          onStatus,
        }) async {
          return {
            'overallPercentage': 82.5,
            'totalClasses': 40,
            'totalAttended': 33,
            'studentName': 'TEST STUDENT',
            'hasReport': true,
            'subjects': build29DuplicateSubjectsPayload(),
          };
        };

        await tester.binding.setSurfaceSize(const Size(800, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildTestTheme(),
            home: const AttendanceScreen(),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pump(const Duration(milliseconds: 700));

        final fields = find.byType(TextField);
        await tester.enterText(fields.at(0), '24A91A0577');
        await tester.pump();
        await tester.enterText(fields.at(1), 'secret123');
        await tester.pump();
        await tester.tap(find.text('Connect AUS'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));

        // Should group 29 DEVOPS rows into 1 card (3 cards total, not 31).
        await tester.ensureVisible(find.text('DEVOPS'));
        expect(find.text('Operating Systems'), findsOneWidget);
        expect(find.text('Algorithms'), findsOneWidget);
        expect(find.text('DEVOPS'), findsOneWidget);
        expect(find.text('Error data'), findsOneWidget);
        expect(
          find.text('3 subjects • 1 error data (29 grouped)'),
          findsOneWidget,
        );
        expect(
          find.text('29 duplicate entries • 5/10 (50.0%)'),
          findsOneWidget,
        );

        // Tapping the grouped error card opens raw portal entries sheet.
        await tester.tap(find.text('DEVOPS'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('RAW PORTAL ENTRIES (29)'), findsOneWidget);
        expect(find.text('#1'), findsOneWidget);
      },
    );

    testWidgets(
      'Attendance3DChartCard collapses duplicates into 1 error pillar',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildTestTheme(),
            home: Scaffold(
              body: Attendance3DChartCard(
                subjects: build29DuplicateSubjectsPayload(),
                overallPercentage: 82.5,
                totalAttended: 33,
                totalClasses: 40,
                targetPercentage: 75,
                isColoredMode: true,
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        expect(find.text('2 valid • 1 error data'), findsOneWidget);
      },
    );

    testWidgets(
      'AttendanceWhatIfTab subject picker groups duplicates and marks error data',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildTestTheme(),
            home: Scaffold(
              body: AttendanceWhatIfTab(
                attendanceData: {
                  'overallPercentage': 82.5,
                  'totalClasses': 40,
                  'totalAttended': 33,
                  'subjects': build29DuplicateSubjectsPayload(),
                },
                targetPercentage: 75,
                isColoredMode: true,
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        // Open scope picker sheet
        await tester.tap(find.text('Overall'));
        await tester.pumpAndSettle();

        expect(find.text('DEVOPS'), findsOneWidget);
        expect(
          find.text('Error data • 29 duplicate entries'),
          findsOneWidget,
        );
        expect(find.text('Error ×29'), findsOneWidget);
      },
    );
  });
}

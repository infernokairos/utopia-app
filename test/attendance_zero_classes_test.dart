import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/screens/attendance_screen.dart';
import 'package:utopia_app/screens/total_attendance_screen.dart';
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

  test('GroupedAttendanceSubject.hasNoClassesHeld only matches 0/0 subjects', () {
    final grouped = groupAttendanceSubjects([
      {
        'subject': 'Seminar',
        'totalClasses': 0,
        'attendedClasses': 0,
        'percentage': 0.0,
      },
      {
        'subject': 'Maths',
        'totalClasses': 5,
        'attendedClasses': 0,
        'percentage': 0.0,
      },
      {
        'subject': 'Physics',
        'totalClasses': 10,
        'attendedClasses': 8,
        'percentage': 80.0,
      },
    ]);

    expect(grouped[0].hasNoClassesHeld, isTrue);
    expect(grouped[1].hasNoClassesHeld, isFalse);
    expect(grouped[2].hasNoClassesHeld, isFalse);
  });

  testWidgets(
    'AttendanceScreen excludes 0/0 subjects from needs attention and critical filter',
    (tester) async {
      const roll = '24A91A0591';
      final data = {
        'overallPercentage': 85.0,
        'totalClasses': 20,
        'totalAttended': 17,
        'studentName': 'TEST STUDENT',
        'hasReport': true,
        'subjects': [
          {
            'subject': 'Operating Systems',
            'totalClasses': 20,
            'attendedClasses': 17,
            'percentage': 85.0,
          },
          {
            'subject': 'Project Seminar',
            'totalClasses': 0,
            'attendedClasses': 0,
            'percentage': 0.0,
          },
        ],
      };

      SharedPreferences.setMockInitialValues({
        'attendance_ui_style': 'minimal',
        'attendance_roll': roll,
        'attendance_pwd': 'secret123',
        'college': 'aus',
        'attendance_cache_local_$roll': jsonEncode({
          'rollNumber': roll,
          'college': 'aus',
          'cachedAt': DateTime.now().toIso8601String(),
          'data': data,
        }),
      });
      AttendanceService.debugLiveFetcherOverride = (
        rollNumber,
        password, {
        required college,
        required fromDate,
        required toDate,
        required mode,
        onStatus,
      }) async =>
          data;

      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTestTheme(),
          home: const AttendanceScreen(),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('All subjects are on track'), findsOneWidget);
      expect(find.textContaining('need attention'), findsNothing);
      expect(find.text('Needs attention'), findsNothing);
      expect(find.text('No classes held'), findsOneWidget);

      // Open filter sheet and select Needs Attention Only (< 75%)
      await tester.tap(find.text('Default'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('Needs Attention Only (< 75%)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('No subjects below 75%!'), findsOneWidget);
      expect(find.text('Project Seminar'), findsNothing);
    },
  );

  testWidgets(
    'AttendanceScreen still flags subjects with 0 attendance when classes held > 0',
    (tester) async {
      const roll = '24A91A0592';
      final data = {
        'overallPercentage': 68.0,
        'totalClasses': 25,
        'totalAttended': 17,
        'studentName': 'TEST STUDENT',
        'hasReport': true,
        'subjects': [
          {
            'subject': 'Operating Systems',
            'totalClasses': 20,
            'attendedClasses': 17,
            'percentage': 85.0,
          },
          {
            'subject': 'DBMS Lab',
            'totalClasses': 5,
            'attendedClasses': 0,
            'percentage': 0.0,
          },
        ],
      };

      SharedPreferences.setMockInitialValues({
        'attendance_ui_style': 'minimal',
        'attendance_roll': roll,
        'attendance_pwd': 'secret123',
        'college': 'aus',
        'attendance_cache_local_$roll': jsonEncode({
          'rollNumber': roll,
          'college': 'aus',
          'cachedAt': DateTime.now().toIso8601String(),
          'data': data,
        }),
      });
      AttendanceService.debugLiveFetcherOverride = (
        rollNumber,
        password, {
        required college,
        required fromDate,
        required toDate,
        required mode,
        onStatus,
      }) async =>
          data;

      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTestTheme(),
          home: const AttendanceScreen(),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('1 subject need attention'), findsOneWidget);
      expect(
        find.text('Attend 15 more classes to reach 75%'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'TotalAttendanceScreen does not say needs attention when overall is 0 and held is 0',
    (tester) async {
      SharedPreferences.setMockInitialValues({});

      await tester.pumpWidget(
        MaterialApp(
          theme: buildTestTheme(),
          home: const TotalAttendanceScreen(
            attendanceData: {
              'overallPercentage': 0.0,
              'totalClasses': 0,
              'totalAttended': 0,
              'studentName': 'TEST STUDENT',
            },
            credentials: {'college': 'aus', 'rollNumber': '24A91A0591'},
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Unavailable'), findsOneWidget);
      expect(find.text('Needs attention'), findsNothing);
      expect(
        find.text(
          'Your attendance needs attention. Attend classes regularly to improve.',
        ),
        findsNothing,
      );
      expect(
        find.text(
          'No classes have been held yet. Attendance guidance will appear once classes begin.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Attendance3DChartCard does not count 0/0 subjects as below target',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTestTheme(),
          home: const Scaffold(
            body: Attendance3DChartCard(
              subjects: [
                {
                  'subject': 'Operating Systems',
                  'totalClasses': 20,
                  'attendedClasses': 17,
                  'percentage': 85.0,
                },
                {
                  'subject': 'Seminar',
                  'totalClasses': 0,
                  'attendedClasses': 0,
                  'percentage': 0.0,
                },
              ],
              overallPercentage: 85.0,
              totalAttended: 17,
              totalClasses: 20,
              targetPercentage: 75,
              isColoredMode: true,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('All 1 active above 75%'), findsOneWidget);
      expect(find.textContaining('below 75%'), findsNothing);
    },
  );
}

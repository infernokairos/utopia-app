import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/models/user_timetable.dart';
import 'package:utopia_app/screens/attendance_screen.dart';
import 'package:utopia_app/services/attendance_service.dart';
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
    await AttendanceService.clearSessionCache();
  });
  final sampleSubjects = <Map<String, dynamic>>[
    {
      'subject': 'PPSUC',
      'totalClasses': 40,
      'attendedClasses': 36,
      'percentage': 90.0,
    },
    {
      'subject': 'Data Structures (DS)',
      'totalClasses': 32,
      'attendedClasses': 22,
      'percentage': 68.75,
    },
    {
      'subject': 'Basic Electrical Engineering',
      'totalClasses': 28,
      'attendedClasses': 16,
      'percentage': 57.14,
    },
    {
      'subject': 'IOT',
      'totalClasses': 20,
      'attendedClasses': 17,
      'percentage': 85.0,
    },
  ];

  test('Attendance3DSubject.formatShortLabel formats subject names cleanly', () {
    expect(Attendance3DSubject.formatShortLabel('PPSUC'), 'PPSUC');
    expect(
      Attendance3DSubject.formatShortLabel('Data Structures (DS)'),
      'DS',
    );
    expect(
      Attendance3DSubject.formatShortLabel('CS101 - Discrete Math'),
      'CS101',
    );
    expect(
      Attendance3DSubject.formatShortLabel('Basic Electrical Engineering'),
      'BEE',
    );
    expect(Attendance3DSubject.formatShortLabel('Mathematics'), 'MATH');
    expect(
      Attendance3DSubject.formatShortLabel(
        '2501ME14-Computer Aided Engineering Drawing',
      ),
      'CAED',
    );
    expect(
      Attendance3DSubject.formatShortLabel('2501BS01 - Physics'),
      'PHYS',
    );
    expect(
      Attendance3DSubject.formatShortLabel('2501BS02-Mathematics'),
      'MATH',
    );
    expect(
      Attendance3DSubject.formatShortLabel(
        '2501BS03-Engineering Mathematics - II',
      ),
      'EM2',
    );
    expect(
      Attendance3DSubject.formatShortLabel('2501CS01-Data Structures Lab'),
      'DSL',
    );
    expect(
      Attendance3DSubject.formatShortLabel(
        '2501ME14-Computer Aided Engineering Drawing',
        customNickname: 'Drawing',
      ),
      'DRAW',
    );
  });

  test('parseAttendanceSubjectName separates portal codes and normalizes ALL CAPS', () {
    final p1 = parseAttendanceSubjectName(
      '2501ME14-Computer Aided Engineering Drawing',
    );
    expect(p1.courseCode, '2501ME14');
    expect(p1.displayName, 'Computer Aided Engineering Drawing');

    final p2 = parseAttendanceSubjectName(
      '2501ME14-COMPUTER AIDED MANUFACTURING AND DESIGN',
    );
    expect(p2.courseCode, '2501ME14');
    expect(p2.displayName, 'Computer Aided Manufacturing and Design');

    final p3 = parseAttendanceSubjectName('Non-Linear Systems');
    expect(p3.courseCode, isNull);
    expect(p3.displayName, 'Non-Linear Systems');
  });

  test('Attendance3DSubject.fromRawList applies timetable nicknames', () {
    const timetable = UserTimetable(
      periods: [],
      week: [],
      subjectMeta: {
        '2501ME14-Computer Aided Engineering Drawing': TimetableSubjectMeta(
          nickname: 'CAD',
        ),
      },
    );

    final parsed = Attendance3DSubject.fromRawList(
      [
        {
          'subject': '2501ME14-Computer Aided Engineering Drawing',
          'totalClasses': 18,
          'attendedClasses': 9,
          'percentage': 50.0,
        },
      ],
      timetable: timetable,
    );

    expect(parsed.single.shortLabel, 'CAD');
    expect(parsed.single.displayName, 'CAD');
    expect(parsed.single.courseCode, '2501ME14');
  });

  test('Attendance3DSubject.fromRawList deduplicates colliding short labels', () {
    final parsed = Attendance3DSubject.fromRawList([
      {
        'subject': 'Discrete Mathematics',
        'totalClasses': 10,
        'attendedClasses': 8,
        'percentage': 80.0,
      },
      {
        'subject': 'Digital Media',
        'totalClasses': 10,
        'attendedClasses': 7,
        'percentage': 70.0,
      },
    ]);

    expect(parsed.length, 2);
    expect(parsed[0].shortLabel, 'DM');
    expect(parsed[1].shortLabel, 'DM2');
  });

  testWidgets('Attendance3DChartCard renders empty state when subjects empty', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Attendance3DChartCard(
            subjects: [],
            overallPercentage: 0,
            totalAttended: 0,
            totalClasses: 0,
            targetPercentage: 75,
            isColoredMode: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Subject Skyline'), findsNothing);
  });

  testWidgets(
    'Attendance3DChartCard displays summary, switches modes, and rotates',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Attendance3DChartCard(
                  subjects: sampleSubjects,
                  overallPercentage: 75.8,
                  totalAttended: 91,
                  totalClasses: 120,
                  targetPercentage: 75,
                  isColoredMode: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Subject Skyline'), findsOneWidget);
      expect(find.text('2 safe • 2 below 75%'), findsOneWidget);
      expect(find.text('75% plane'), findsOneWidget);
      expect(find.text('Drag to spin • Tap a pillar'), findsOneWidget);
      expect(find.text('BEE 57% · PPSUC 90%'), findsOneWidget);

      // Switch to Classes mode
      await tester.tap(find.text('Classes'));
      await tester.pumpAndSettle();
      expect(find.text('Attended'), findsOneWidget);
      expect(find.text('Missed'), findsOneWidget);
      expect(find.text('75% plane'), findsNothing);

      // Switch back to % mode
      await tester.tap(find.text('%'));
      await tester.pumpAndSettle();
      expect(find.text('75% plane'), findsOneWidget);

      // Drag horizontally to spin 3D stage -> Reset button appears
      final stageFinder = find.byKey(const ValueKey('attendance_3d_canvas'));
      await tester.drag(stageFinder, const Offset(110, 0));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Reset angle'), findsOneWidget);

      // Tap Reset angle -> Reset button disappears
      await tester.tap(find.byTooltip('Reset angle'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Reset angle'), findsNothing);

      // Toggle Top angle -> Reset angle appears, then toggle back
      await tester.tap(find.byTooltip('Top angle'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Isometric view'), findsOneWidget);
      expect(find.byTooltip('Reset angle'), findsOneWidget);
    },
  );

  testWidgets('Attendance3DChartCard selects a pillar on tap', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 380,
              child: Attendance3DChartCard(
                subjects: [
                  {
                    'subject': 'PPSUC',
                    'totalClasses': 40,
                    'attendedClasses': 36,
                    'percentage': 90.0,
                  },
                ],
                overallPercentage: 90.0,
                totalAttended: 36,
                totalClasses: 40,
                targetPercentage: 75,
                isColoredMode: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Tap the center of the 3D stage where the single pillar stands
    final customPaint = find.byKey(const ValueKey('attendance_3d_canvas'));
    await tester.tap(customPaint);
    await tester.pumpAndSettle();

    expect(find.text('PPSUC'), findsOneWidget);
    expect(find.text('36/40 attended • 4 missed'), findsOneWidget);
    expect(find.text('90.0%'), findsOneWidget);
    expect(find.text('Can skip 8'), findsOneWidget);

    // Dismiss inspector via close icon
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Drag to spin • Tap a pillar'), findsOneWidget);
  });

  testWidgets('Attendance3DChartCard inspector strips course code into subtitle', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 380,
              child: Attendance3DChartCard(
                subjects: [
                  {
                    'subject': '2501ME14-Computer Aided Engineering Drawing',
                    'totalClasses': 18,
                    'attendedClasses': 9,
                    'percentage': 50.0,
                  },
                ],
                overallPercentage: 50.0,
                totalAttended: 9,
                totalClasses: 18,
                targetPercentage: 75,
                isColoredMode: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('attendance_3d_canvas')));
    await tester.pumpAndSettle();

    expect(find.text('Computer Aided Engineering Drawing'), findsOneWidget);
    expect(find.text('2501ME14 • 9/18 attended • 9 missed'), findsOneWidget);
    expect(find.text('Attend 18 for 75%'), findsOneWidget);
  });

  testWidgets(
    'AttendanceScreen Insights tab renders 3D Attendance chart at the bottom',
    (tester) async {
      const roll = '24A91A0590';
      final data = {
        'overallPercentage': 78.0,
        'totalClasses': 50,
        'totalAttended': 39,
        'studentName': 'TEST STUDENT',
        'hasReport': true,
        'subjects': sampleSubjects,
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
          theme: ThemeData.dark(useMaterial3: true),
          home: const AttendanceScreen(),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));

      // Switch to Insights tab
      await tester.tap(find.text('Insights'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // Scroll down to the bottom of Insights
      final listFinder = find.byType(ListView).first;
      await tester.scrollUntilVisible(
        find.text('Subject Skyline'),
        300,
        scrollable: find.descendant(
          of: listFinder,
          matching: find.byType(Scrollable),
        ).first,
      );
      await tester.pump(const Duration(milliseconds: 700));

      expect(find.text('3D Attendance'), findsOneWidget);
      expect(find.byType(Attendance3DChartCard), findsOneWidget);
      expect(find.text('Subject Skyline'), findsOneWidget);
    },
  );
}

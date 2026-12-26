import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/screens/attendance_screen.dart';
import 'package:utopia_app/screens/attendance_what_if_tab.dart';
import 'package:utopia_app/screens/focus_screen.dart';
import 'package:utopia_app/services/attendance_history_service.dart';
import 'package:utopia_app/services/attendance_service.dart';
import 'package:utopia_app/services/aus_attendance_service.dart';
import 'package:utopia_app/theme/m3_expressive_theme.dart';
import 'package:utopia_app/widgets/connect_attendance_view.dart';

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
    AttendanceNetworkProbe.debugProbeOverride = null;
    AusAttendanceService.debugWebViewLoginOverride = null;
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

  Map<String, dynamic> sampleAttendanceResult({double pct = 82.5}) => {
    'overallPercentage': pct,
    'totalClasses': 40,
    'totalAttended': 33,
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
        'subject': 'Algorithms',
        'totalClasses': 20,
        'attendedClasses': 16,
        'percentage': 80.0,
      },
    ],
  };

  group('AttendanceService single-flight & live status', () {
    test(
      'coalesces concurrent fetchAttendance calls and streams live status updates',
      () async {
        SharedPreferences.setMockInitialValues({});
        var backendCalls = 0;
        final gate = Completer<void>();

        AttendanceService.debugLiveFetcherOverride = (
          rollNumber,
          password, {
          required college,
          required fromDate,
          required toDate,
          required mode,
          onStatus,
        }) async {
          backendCalls += 1;
          onStatus?.call(
            AttendanceFetchStatus(
              stage: AttendanceFetchStage.solvingCaptcha,
              message: 'Solving captcha',
              rollNumber: rollNumber,
              college: college,
              timestamp: DateTime.now(),
            ),
          );
          await gate.future;
          onStatus?.call(
            AttendanceFetchStatus(
              stage: AttendanceFetchStage.captchaSolved,
              message: 'Captcha solved',
              rollNumber: rollNumber,
              college: college,
              timestamp: DateTime.now(),
            ),
          );
          onStatus?.call(
            AttendanceFetchStatus(
              stage: AttendanceFetchStage.loginSuccess,
              message: 'Login successful',
              rollNumber: rollNumber,
              college: college,
              timestamp: DateTime.now(),
            ),
          );
          return sampleAttendanceResult();
        };

        final statusesA = <String>[];
        final statusesB = <String>[];

        final futureA = AttendanceService.fetchAttendance(
          '24A91A0501',
          'secret123',
          college: 'aus',
          mode: AttendanceRangeMode.period,
          forceLive: true,
          onStatus: (s) => statusesA.add(s.message),
        );

        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Second caller starts while first is still solving captcha.
        final futureB = AttendanceService.fetchAttendance(
          '24A91A0501',
          'secret123',
          college: 'aus',
          mode: AttendanceRangeMode.period,
          forceLive: true,
          onStatus: (s) => statusesB.add(s.message),
        );

        expect(backendCalls, 1);
        expect(AttendanceService.isAnyFetchInProgress, isTrue);
        expect(
          AttendanceService.liveStatusNotifier.value?.message,
          'Solving captcha',
        );
        expect(statusesB, contains('Solving captcha'));

        gate.complete();
        final results = await Future.wait([futureA, futureB]);

        expect(backendCalls, 1);
        expect(AttendanceService.isAnyFetchInProgress, isFalse);
        expect(results[0]['overallPercentage'], 82.5);
        expect(results[1]['overallPercentage'], 82.5);
        expect(
          statusesA,
          containsAllInOrder([
            'Solving captcha',
            'Captcha solved',
            'Login successful',
            'Sync complete',
          ]),
        );
        expect(
          statusesB,
          containsAllInOrder([
            'Solving captcha',
            'Captcha solved',
            'Login successful',
            'Sync complete',
          ]),
        );
        expect(statusesA.every((m) => !m.contains('...')), isTrue);
      },
    );

    test('coalesces concurrent fetchMarksOnly calls', () async {
      SharedPreferences.setMockInitialValues({});
      var marksCalls = 0;
      final gate = Completer<void>();

      AttendanceService.debugMarksFetcherOverride = (
        rollNumber,
        password, {
        required college,
        onStatus,
      }) async {
        marksCalls += 1;
        onStatus?.call(
          AttendanceFetchStatus(
            stage: AttendanceFetchStage.fetchingMarks,
            message: 'Fetching marks',
            rollNumber: rollNumber,
            college: college,
            timestamp: DateTime.now(),
          ),
        );
        await gate.future;
        return {'cgpa': 8.95};
      };

      final f1 = AttendanceService.fetchMarksOnly(
        '24P31A0501',
        'pwd',
        college: 'acet',
      );
      final f2 = AttendanceService.fetchMarksOnly(
        '24P31A0501',
        'pwd',
        college: 'acet',
      );

      expect(marksCalls, 1);
      gate.complete();
      final res = await Future.wait([f1, f2]);
      expect(res[0]?['cgpa'], 8.95);
      expect(res[1]?['cgpa'], 8.95);
      expect(marksCalls, 1);
    });
  });

  group('AusAttendanceService WebView mutex & session reuse', () {
    test(
      'serializes WebView logins across accounts and reuses cached session',
      () async {
        var activeWebViews = 0;
        var maxConcurrentWebViews = 0;
        var totalWebViewRuns = 0;

        AusAttendanceService.debugWebViewLoginOverride = (
          rollNumber,
          password, {
          onStatus,
        }) async {
          totalWebViewRuns += 1;
          activeWebViews += 1;
          if (activeWebViews > maxConcurrentWebViews) {
            maxConcurrentWebViews = activeWebViews;
          }
          await Future<void>.delayed(const Duration(milliseconds: 25));
          activeWebViews -= 1;
          return {
            'ASP.NET_SessionId': 'sess_$rollNumber',
            'frmAuth': 'auth_$rollNumber',
          };
        };

        final results = await Future.wait([
          AusAttendanceService.ensureSessionForTest('24A91A0501', 'p1'),
          AusAttendanceService.ensureSessionForTest('24A91A0501', 'p1'),
          AusAttendanceService.ensureSessionForTest('24A91A0502', 'p2'),
        ]);

        expect(maxConcurrentWebViews, 1);
        expect(totalWebViewRuns, 2);
        expect(results[0]['ASP.NET_SessionId'], 'sess_24A91A0501');
        expect(results[1]['ASP.NET_SessionId'], 'sess_24A91A0501');
        expect(results[2]['ASP.NET_SessionId'], 'sess_24A91A0502');

        final reused = await AusAttendanceService.ensureSessionForTest(
          '24A91A0502',
          'p2',
        );
        expect(reused['frmAuth'], 'auth_24A91A0502');
        expect(totalWebViewRuns, 2);

        await AusAttendanceService.clearSessionCache(rollNumber: '24A91A0502');
        await AusAttendanceService.ensureSessionForTest('24A91A0502', 'p2');
        expect(totalWebViewRuns, 3);
      },
    );
  });

  group('Today Checkpoints history diffing', () {
    test(
      'deduplicates unchanged auto-syncs and computes subject diffs accurately',
      () async {
        SharedPreferences.setMockInitialValues({});
        const roll = '24A91A0509';

        final p1 = await AttendanceHistoryService.recordDailyPoint(roll, {
          'overallPercentage': 80.0,
          'totalClasses': 40,
          'totalAttended': 32,
          'subjects': [
            {
              'subject': 'Operating Systems',
              'totalClasses': 20,
              'attendedClasses': 17,
              'percentage': 85.0,
            },
            {
              'subject': 'Algorithms',
              'totalClasses': 20,
              'attendedClasses': 15,
              'percentage': 75.0,
            },
          ],
        });
        expect(p1, isNotNull);

        // Unchanged automatic sync does not spam a duplicate checkpoint
        await AttendanceHistoryService.recordDailyPoint(roll, {
          'overallPercentage': 80.0,
          'totalClasses': 40,
          'totalAttended': 32,
          'subjects': [
            {
              'subject': 'Operating Systems',
              'totalClasses': 20,
              'attendedClasses': 17,
              'percentage': 85.0,
            },
            {
              'subject': 'Algorithms',
              'totalClasses': 20,
              'attendedClasses': 15,
              'percentage': 75.0,
            },
          ],
        });

        var points = await AttendanceHistoryService.getTodayDailyPoints(roll);
        expect(points.length, 1);

        // New class attended in Operating Systems
        final p2 = await AttendanceHistoryService.recordDailyPoint(roll, {
          'overallPercentage': 80.5,
          'totalClasses': 41,
          'totalAttended': 33,
          'subjects': [
            {
              'subject': 'Operating Systems',
              'totalClasses': 21,
              'attendedClasses': 18,
              'percentage': 85.7,
            },
            {
              'subject': 'Algorithms',
              'totalClasses': 20,
              'attendedClasses': 15,
              'percentage': 75.0,
            },
          ],
        });
        expect(p2, isNotNull);

        points = await AttendanceHistoryService.getTodayDailyPoints(roll);
        expect(points.length, 2);
        expect(points.last.deltaHeld, 1);
        expect(points.last.deltaAttended, 1);

        final diffs = AttendanceHistoryService.diffCheckpointSubjects(
          points[1],
          points[0],
        );
        expect(diffs.length, 1);
        expect(diffs.first.subjectName, 'Operating Systems');
        expect(diffs.first.heldDelta, 1);
        expect(diffs.first.attendedDelta, 1);

        await AttendanceHistoryService.deleteDailyPoint(roll, points[0].id);
        final afterDelete =
            await AttendanceHistoryService.getTodayDailyPoints(roll);
        expect(afterDelete.length, 1);
        expect(afterDelete.first.deltaHeld, 0);
      },
    );
  });

  group('AttendanceScreen live status & race safety UI', () {
    testWidgets(
      'displays live captcha/login status steps without ellipsis and supports clean cancel',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'attendance_ui_style': 'minimal',
        });

        var fetchCount = 0;
        final completeFetch = Completer<void>();
        AttendanceStatusCallback? capturedOnStatus;

        AttendanceService.debugLiveFetcherOverride = (
          rollNumber,
          password, {
          required college,
          required fromDate,
          required toDate,
          required mode,
          onStatus,
        }) async {
          fetchCount += 1;
          capturedOnStatus = onStatus;
          onStatus?.call(
            AttendanceFetchStatus(
              stage: AttendanceFetchStage.solvingCaptcha,
              message: 'Solving captcha',
              rollNumber: rollNumber,
              college: college,
              timestamp: DateTime.now(),
            ),
          );
          await completeFetch.future;
          return sampleAttendanceResult();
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

        expect(find.byType(ConnectAttendanceView), findsOneWidget);

        final fields = find.byType(TextField);
        await tester.enterText(fields.at(0), '24A91A0501');
        await tester.pump();
        await tester.enterText(fields.at(1), 'secret123');
        await tester.pump();

        // Tap Connect
        await tester.tap(find.text('Connect AUS'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(fetchCount, 1);
        expect(find.text('Connecting to AUS portal'), findsOneWidget);
        expect(find.text('Solving captcha'), findsOneWidget);

        capturedOnStatus?.call(
          AttendanceFetchStatus(
            stage: AttendanceFetchStage.captchaSolved,
            message: 'Captcha solved',
            rollNumber: '24A91A0501',
            college: 'aus',
            timestamp: DateTime.now(),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Captcha solved'), findsOneWidget);

        capturedOnStatus?.call(
          AttendanceFetchStatus(
            stage: AttendanceFetchStage.loginSuccess,
            message: 'Login successful',
            rollNumber: '24A91A0501',
            college: 'aus',
            timestamp: DateTime.now(),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Login successful'), findsOneWidget);

        // Tap Cancel during loading -> returns cleanly to form without error
        await tester.tap(find.text('Cancel'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(ConnectAttendanceView), findsOneWidget);

        completeFetch.complete();
      },
    );

    testWidgets(
      'reopening AttendanceScreen while background sync is active shares single session & shows live status once',
      (tester) async {
        final roll = '24A91A0502';
        final cachedPayload = {
          'rollNumber': roll,
          'college': 'aus',
          'cachedAt': DateTime.now().toIso8601String(),
          'data': sampleAttendanceResult(pct: 82.0),
        };
        SharedPreferences.setMockInitialValues({
          'attendance_ui_style': 'minimal',
          'attendance_roll': roll,
          'attendance_pwd': 'secret123',
          'college': 'aus',
          'attendance_cache_local_$roll': jsonEncode(cachedPayload),
        });

        var fetchCount = 0;
        final finishFetch = Completer<void>();

        AttendanceService.debugLiveFetcherOverride = (
          rollNumber,
          password, {
          required college,
          required fromDate,
          required toDate,
          required mode,
          onStatus,
        }) async {
          fetchCount += 1;
          onStatus?.call(
            AttendanceFetchStatus(
              stage: AttendanceFetchStage.solvingCaptcha,
              message: 'Solving captcha',
              rollNumber: rollNumber,
              college: college,
              timestamp: DateTime.now(),
            ),
          );
          await finishFetch.future;
          onStatus?.call(
            AttendanceFetchStatus(
              stage: AttendanceFetchStage.loginSuccess,
              message: 'Login successful',
              rollNumber: rollNumber,
              college: college,
              timestamp: DateTime.now(),
            ),
          );
          return sampleAttendanceResult(pct: 88.0);
        };

        await tester.binding.setSurfaceSize(const Size(800, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildTestTheme(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const AttendanceScreen(),
                        ),
                      );
                    },
                    child: const Text('Open Attendance'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Attendance'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 350));

        expect(fetchCount, 1);
        expect(find.text('82.0%'), findsOneWidget);
        expect(find.text('Solving captcha'), findsOneWidget);

        // Close and re-open AttendanceScreen while fetch is still in progress
        Navigator.of(tester.element(find.byType(AttendanceScreen))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        await tester.tap(find.text('Open Attendance'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 350));

        expect(fetchCount, 1);
        expect(find.text('Solving captcha'), findsOneWidget);

        finishFetch.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(fetchCount, 1);
        expect(find.text('Synced just now'), findsOneWidget);

        // Allow the slow percentage-increase animation to settle at 88.0%
        await tester.pump(const Duration(milliseconds: 1900));
        expect(find.text('88.0%'), findsOneWidget);
      },
    );

    testWidgets(
      'Classic UI keeps Overview subtitle distinct & shows Today Checkpoints insight card',
      (tester) async {
        final roll = '24A91A0503';
        final now = DateTime.now();
        final cachedPayload = {
          'rollNumber': roll,
          'college': 'aus',
          'cachedAt': now.toIso8601String(),
          'data': sampleAttendanceResult(pct: 82.0),
        };
        final todayKey =
            '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
        final dailyPoints = [
          {
            'id': '1',
            'timestamp': now.subtract(const Duration(hours: 2)).toIso8601String(),
            'dateKey': todayKey,
            'overallPercentage': 80.0,
            'totalClasses': 40,
            'totalAttended': 32,
            'deltaOverall': 0.0,
            'deltaAttended': 0,
            'deltaHeld': 0,
            'subjects': [
              {
                'subject': 'Operating Systems',
                'totalClasses': 20,
                'attendedClasses': 16,
                'percentage': 80.0,
              },
              {
                'subject': 'Algorithms',
                'totalClasses': 20,
                'attendedClasses': 16,
                'percentage': 80.0,
              },
            ],
          },
          {
            'id': '2',
            'timestamp': now.subtract(const Duration(minutes: 10)).toIso8601String(),
            'dateKey': todayKey,
            'overallPercentage': 88.0,
            'totalClasses': 41,
            'totalAttended': 33,
            'deltaOverall': 8.0,
            'deltaAttended': 1,
            'deltaHeld': 1,
            'subjects': [
              {
                'subject': 'Operating Systems',
                'totalClasses': 21,
                'attendedClasses': 17,
                'percentage': 81.0,
              },
              {
                'subject': 'Algorithms',
                'totalClasses': 20,
                'attendedClasses': 16,
                'percentage': 80.0,
              },
            ],
          },
        ];

        SharedPreferences.setMockInitialValues({
          'attendance_ui_style': 'classic',
          'attendance_roll': roll,
          'attendance_pwd': 'secret123',
          'college': 'aus',
          'attendance_cache_local_$roll': jsonEncode(cachedPayload),
          'daily_attendance_date_$roll': todayKey,
          'daily_attendance_bubbles_$roll': jsonEncode(dailyPoints),
        });

        final finishFetch = Completer<void>();

        AttendanceService.debugLiveFetcherOverride = (
          rollNumber,
          password, {
          required college,
          required fromDate,
          required toDate,
          required mode,
          onStatus,
        }) async {
          onStatus?.call(
            AttendanceFetchStatus(
              stage: AttendanceFetchStage.solvingCaptcha,
              message: 'Solving captcha',
              rollNumber: rollNumber,
              college: college,
              timestamp: DateTime.now(),
            ),
          );
          await finishFetch.future;
          return {
            'overallPercentage': 88.0,
            'totalClasses': 41,
            'totalAttended': 33,
            'studentName': 'TEST STUDENT',
            'hasReport': true,
            'subjects': [
              {
                'subject': 'Operating Systems',
                'totalClasses': 21,
                'attendedClasses': 17,
                'percentage': 81.0,
              },
              {
                'subject': 'Algorithms',
                'totalClasses': 20,
                'attendedClasses': 16,
                'percentage': 80.0,
              },
            ],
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
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 350));

        // Live status appears only ONCE (in sync bar), while "Overview" stays distinct
        expect(find.text('Solving captcha'), findsOneWidget);
        expect(find.text('Overview'), findsWidgets);

        finishFetch.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        // Switch to Insights tab to verify compact Checkpoints UI
        await tester.tap(find.text('Insights'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        await tester.scrollUntilVisible(
          find.text('+1/1'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();

        expect(find.text('Checkpoints'), findsOneWidget);
        expect(find.text('+1 attended today'), findsOneWidget);
        expect(find.text('+1/1'), findsOneWidget);

        // Tap Latest checkpoint pill to inspect subject diff modal
        await tester.tap(find.text('+1/1'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.text('CHANGED AT THIS CHECKPOINT'), findsOneWidget);
        expect(find.text('Present (+1/1)'), findsOneWidget);
      },
    );

    testWidgets(
      'Minimal Overall insight card renders compact stat strip and expands updated subjects',
      (tester) async {
        const roll = '24A91A0503';
        final oldData = {
          'overallPercentage': 80.0,
          'totalClasses': 40,
          'totalAttended': 32,
          'studentName': 'TEST STUDENT',
          'hasReport': true,
          'subjects': [
            {
              'subject': 'Operating Systems',
              'totalClasses': 20,
              'attendedClasses': 16,
              'percentage': 80.0,
            },
            {
              'subject': 'Algorithms',
              'totalClasses': 20,
              'attendedClasses': 16,
              'percentage': 80.0,
            },
          ],
        };
        final newData = {
          'overallPercentage': 80.5,
          'totalClasses': 41,
          'totalAttended': 33,
          'studentName': 'TEST STUDENT',
          'hasReport': true,
          'subjects': [
            {
              'subject': 'Operating Systems',
              'totalClasses': 21,
              'attendedClasses': 17,
              'percentage': 81.0,
            },
            {
              'subject': 'Algorithms',
              'totalClasses': 20,
              'attendedClasses': 16,
              'percentage': 80.0,
            },
          ],
        };

        SharedPreferences.setMockInitialValues({
          'attendance_ui_style': 'minimal',
          'attendance_roll': roll,
          'attendance_pwd': 'secret123',
          'college': 'aus',
          'attendance_cache_local_$roll': jsonEncode({
            'data': newData,
            'timestamp': DateTime.now().millisecondsSinceEpoch,
          }),
          'attendance_history_prev_$roll': jsonEncode({
            ...oldData,
            'timestamp': DateTime.now()
                .subtract(const Duration(hours: 2))
                .toIso8601String(),
          }),
          'attendance_history_curr_$roll': jsonEncode({
            ...newData,
            'timestamp': DateTime.now().toIso8601String(),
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
            newData;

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

        await tester.tap(find.text('Insights'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.text('Overall'), findsOneWidget);
        expect(find.text('Attended'), findsOneWidget);
        expect(find.text('Held'), findsOneWidget);
        expect(find.text('Missed'), findsOneWidget);
        expect(find.text('+0.5%'), findsOneWidget);
        expect(find.text('1 updated'), findsOneWidget);
        expect(find.text('Operating Systems'), findsNothing);

        await tester.tap(find.text('1 updated'));
        await tester.pump();

        expect(find.text('Operating Systems'), findsOneWidget);
        expect(find.text('+1/1'), findsOneWidget);
        expect(find.text('Algorithms'), findsNothing);
      },
    );

    testWidgets(
      'What-If tab supports Interceptor minimal layout and custom number entry',
      (tester) async {
        final sample = {
          'overallPercentage': 75.0,
          'totalClasses': 40,
          'totalAttended': 30,
          'subjects': [
            {
              'subject': 'Mathematics',
              'totalClasses': 20,
              'attendedClasses': 16,
              'percentage': 80.0,
            },
            {
              'subject': 'Physics',
              'totalClasses': 20,
              'attendedClasses': 14,
              'percentage': 70.0,
            },
          ],
        };

        await tester.binding.setSurfaceSize(const Size(800, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildTestTheme(),
            home: Scaffold(
              body: AttendanceWhatIfTab(
                attendanceData: sample,
                targetPercentage: 75,
                isColoredMode: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('75.0%'), findsOneWidget);
        expect(find.text('30 / 40'), findsOneWidget);
        expect(find.text('Bunk'), findsOneWidget);
        expect(find.text('Attend'), findsOneWidget);

        // Enter a custom Bunk value > 30 directly (e.g. 40)
        final bunkField = find.byKey(const ValueKey('what_if_input_Bunk'));
        await tester.enterText(bunkField, '40');
        await tester.pumpAndSettle();

        // 30 / (40 + 40) = 37.5%
        expect(find.text('37.5%'), findsOneWidget);
        expect(find.text('30 / 80'), findsOneWidget);

        // Clear Bunk via quick Clear button
        await tester.tap(find.text('Clear'));
        await tester.pumpAndSettle();
        expect(find.text('75.0%'), findsOneWidget);

        // Enter a custom Attend count directly (e.g. 10 -> 40 / 50 = 80.0%)
        final attendField = find.byKey(const ValueKey('what_if_input_Attend'));
        await tester.enterText(attendField, '10');
        await tester.pumpAndSettle();

        expect(find.text('80.0%'), findsOneWidget);
        expect(find.text('40 / 50'), findsOneWidget);

        // Tap ratio pill to toggle inline custom baseline numbers
        await tester.tap(find.text('40 / 50'));
        await tester.pumpAndSettle();

        expect(find.text('Custom'), findsOneWidget);
        expect(find.text('Total'), findsOneWidget);

        // Apply custom target % (80%)
        await tester.tap(find.byIcon(Icons.edit_outlined).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('80%'));
        await tester.pumpAndSettle();

        expect(find.text('80%'), findsOneWidget);
        await tester.ensureVisible(find.text('Target 80%'));
        expect(find.text('Target 80%'), findsOneWidget);
      },
    );
  });

  group('Portal TLS fallback helper', () {
    test('allows only exact portal host', () {
      expect(
        AttendanceService.isAllowedPortalCertificateHost('info.aec.edu.in'),
        isTrue,
      );
      expect(
        AttendanceService.isAllowedPortalCertificateHost(' INFO.AEC.EDU.IN '),
        isTrue,
      );
      expect(
        AttendanceService.isAllowedPortalCertificateHost('evil.aec.edu.in'),
        isFalse,
      );
      expect(
        AttendanceService.isAllowedPortalCertificateHost('info.aec.edu.in.evil'),
        isFalse,
      );
      expect(
        AttendanceService.isAllowedPortalCertificateHost('google.com'),
        isFalse,
      );
      expect(AttendanceService.isAllowedPortalCertificateHost(''), isFalse);
    });

    test('createPortalHttpClient configures timeout', () {
      const timeout = Duration(seconds: 12);
      final client = AttendanceService.createPortalHttpClient(timeout: timeout);
      expect(client.connectionTimeout, timeout);
      client.close(force: true);
    });
  });

  group('Attendance failure diagnostics & popup report', () {
    test(
      'AttendanceService preserves failed stage and enriches network + server details',
      () async {
        SharedPreferences.setMockInitialValues({});
        AttendanceNetworkProbe.debugProbeOverride = (host) async =>
            const AttendanceNetworkDetails(
              connectionLabels: ['Wi-Fi'],
              isDeviceOffline: false,
              portalDnsResolved: true,
              portalResolvedIp: '203.0.113.10',
            );

        AttendanceService.debugLiveFetcherOverride = (
          rollNumber,
          password, {
          required college,
          required fromDate,
          required toDate,
          required mode,
          onStatus,
        }) async {
          onStatus?.call(
            AttendanceFetchStatus(
              stage: AttendanceFetchStage.signingIn,
              message: 'Signing in',
              rollNumber: rollNumber,
              college: college,
              timestamp: DateTime.now(),
            ),
          );
          throw AttendanceFailure(
            category: AttendanceErrorCategory.serverError,
            title: 'Portal server error (503)',
            summary: 'The college server returned HTTP 503 during sign-in.',
            suggestion: 'Wait a moment and retry.',
            failedStage: AttendanceFetchStage.signingIn,
            college: college,
            portalHost: 'info.aec.edu.in',
            timestamp: DateTime.now(),
            stepDetail: 'POST /acet/default.aspx',
            endpoint: '/acet/default.aspx',
            httpStatusCode: 503,
            serverMessage: 'Service Unavailable',
            responseLatencyMs: 412,
          );
        };

        late AttendanceFailure caught;
        try {
          await AttendanceService.fetchAttendance(
            '24P31A0501',
            'secret',
            college: 'acet',
            forceLive: true,
          );
          fail('Expected AttendanceFailure');
        } on AttendanceFailure catch (f) {
          caught = f;
        }

        expect(caught.category, AttendanceErrorCategory.serverError);
        expect(caught.failedStage, AttendanceFetchStage.signingIn);
        expect(caught.httpStatusCode, 503);
        expect(caught.endpoint, '/acet/default.aspx');
        expect(caught.networkDetails?.connectionSummary, 'Wi-Fi');
        expect(caught.networkDetails?.dnsSummary, 'Resolved (203.0.113.10)');
        expect(AttendanceService.lastFailure, isNotNull);

        final reportText = caught.toCopyableReport();
        expect(reportText, contains('Portal server error (503)'));
        expect(reportText, contains('Signing into your account'));
        expect(reportText, contains('Wi-Fi'));
        expect(reportText, contains('HTTP Status: 503'));
      },
    );

    test(
      'distinguishes offline device from host-only DNS failure',
      () async {
        final offlineBase = AttendanceFailureClassifier.classify(
          const SocketException('Failed host lookup: info.aec.edu.in'),
          college: 'aus',
          stage: AttendanceFetchStage.loadingPage,
        );
        AttendanceNetworkProbe.debugProbeOverride = (_) async =>
            const AttendanceNetworkDetails(
              connectionLabels: ['Offline (No active network)'],
              isDeviceOffline: true,
              portalDnsResolved: false,
              generalInternetReachable: false,
            );
        final enrichedOffline =
            await AttendanceFailureClassifier.enrichWithNetwork(offlineBase);
        expect(enrichedOffline.category, AttendanceErrorCategory.noInternet);

        AttendanceNetworkProbe.debugProbeOverride = (_) async =>
            const AttendanceNetworkDetails(
              connectionLabels: ['Wi-Fi'],
              isDeviceOffline: false,
              portalDnsResolved: false,
              generalInternetReachable: true,
            );
        final enrichedPortalDns =
            await AttendanceFailureClassifier.enrichWithNetwork(offlineBase);
        expect(
          enrichedPortalDns.category,
          AttendanceErrorCategory.portalUnreachable,
        );
        expect(enrichedPortalDns.title, 'College portal unreachable');
      },
    );

    testWidgets(
      'connect failure pops up detailed report dialog with network & server info',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'attendance_ui_style': 'minimal',
        });
        AttendanceNetworkProbe.debugProbeOverride = (_) async =>
            const AttendanceNetworkDetails(
              connectionLabels: ['Mobile data'],
              isDeviceOffline: false,
              portalDnsResolved: true,
              portalResolvedIp: '198.51.100.2',
            );

        AttendanceService.debugLiveFetcherOverride = (
          rollNumber,
          password, {
          required college,
          required fromDate,
          required toDate,
          required mode,
          onStatus,
        }) async {
          onStatus?.call(
            AttendanceFetchStatus(
              stage: AttendanceFetchStage.signingIn,
              message: 'Signing in',
              rollNumber: rollNumber,
              college: college,
              timestamp: DateTime.now(),
            ),
          );
          throw AttendanceFailure(
            category: AttendanceErrorCategory.invalidCredentials,
            title: 'Wrong roll number or password',
            summary: 'The college portal did not accept your login details.',
            suggestion: 'Check your roll number and password.',
            failedStage: AttendanceFetchStage.signingIn,
            college: college,
            portalHost: 'info.aec.edu.in',
            timestamp: DateTime.now(),
            stepDetail: 'POST /aus/default.aspx',
            endpoint: '/aus/default.aspx',
            httpStatusCode: 200,
            serverMessage: 'Invalid UserId or Password',
          );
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
        await tester.enterText(fields.at(0), '24A91A0501');
        await tester.pump();
        await tester.enterText(fields.at(1), 'wrongpass');
        await tester.pump();
        await tester.tap(find.text('Connect AUS'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.byType(Dialog), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.text('Wrong roll number or password'),
          ),
          findsOneWidget,
        );
        expect(find.text('WHAT WE CHECKED'), findsOneWidget);
        expect(find.text('Connected (Mobile data)'), findsOneWidget);
        expect(find.text('Rejected roll number / password'), findsOneWidget);
        expect(find.text('What you can do'), findsOneWidget);
        expect(find.text('Copy'), findsOneWidget);
      },
    );

    testWidgets(
      'cached mode shows failure badge in sync bar and opens report popup on tap',
      (tester) async {
        const roll = '24A91A0599';
        final cachedPayload = {
          'rollNumber': roll,
          'college': 'aus',
          'cachedAt': DateTime.now().toIso8601String(),
          'data': sampleAttendanceResult(pct: 84.0),
        };
        SharedPreferences.setMockInitialValues({
          'attendance_ui_style': 'minimal',
          'attendance_roll': roll,
          'attendance_pwd': 'secret123',
          'college': 'aus',
          'attendance_cache_local_$roll': jsonEncode(cachedPayload),
        });
        AttendanceNetworkProbe.debugProbeOverride = (_) async =>
            const AttendanceNetworkDetails(
              connectionLabels: ['Offline (No active network)'],
              isDeviceOffline: true,
              portalDnsResolved: false,
              generalInternetReachable: false,
            );

        AttendanceService.debugLiveFetcherOverride = (
          rollNumber,
          password, {
          required college,
          required fromDate,
          required toDate,
          required mode,
          onStatus,
        }) async {
          throw const SocketException('Failed host lookup: info.aec.edu.in');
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
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.text('84.0%'), findsOneWidget);
        expect(find.text('Offline • Report'), findsOneWidget);

        await tester.tap(find.text('Offline • Report'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.text('No internet connection'), findsOneWidget);
        expect(find.text('No internet (Wi-Fi / data off)'), findsOneWidget);
        expect(find.text('Could not reach (offline)'), findsOneWidget);
      },
    );

    testWidgets(
      'Home Screen does not display attendance failure banner under attendance card',
      (tester) async {
        const roll = '24A91A0599';
        final cachedPayload = {
          'rollNumber': roll,
          'college': 'aus',
          'cachedAt': DateTime.now().toIso8601String(),
          'data': sampleAttendanceResult(pct: 84.0),
        };
        SharedPreferences.setMockInitialValues({
          'attendance_roll': roll,
          'attendance_pwd': 'secret123',
          'college': 'aus',
          'selected_university_id': 'aditya',
          'selected_university_name': 'Aditya University',
          'attendance_cache_local_$roll': jsonEncode(cachedPayload),
        });
        AttendanceNetworkProbe.debugProbeOverride = (_) async =>
            const AttendanceNetworkDetails(
              connectionLabels: ['Wi-Fi'],
              isDeviceOffline: false,
              portalDnsResolved: true,
            );

        AttendanceService.debugLiveFetcherOverride = (
          rollNumber,
          password, {
          required college,
          required fromDate,
          required toDate,
          required mode,
          onStatus,
        }) async {
          throw AttendanceFailure(
            category: AttendanceErrorCategory.serverError,
            title: 'College portal is down',
            summary:
                'The college website is having a server problem right now (Error 503).',
            suggestion:
                'This is on the college website’s side — your account is fine. Try again in a few minutes.',
            failedStage: AttendanceFetchStage.signingIn,
            college: college,
            portalHost: 'info.aec.edu.in',
            timestamp: DateTime.now(),
            httpStatusCode: 503,
          );
        };

        try {
          await AttendanceService.fetchAttendance(
            roll,
            'secret123',
            college: 'aus',
            forceLive: true,
          );
        } on AttendanceFailure {
          // Expected failure populates AttendanceService.lastFailureNotifier.
        }

        await tester.binding.setSurfaceSize(const Size(800, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildTestTheme(),
            home: const FocusScreen(),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.text('College portal is down'), findsNothing);
        expect(find.text('See why'), findsNothing);
      },
    );
  });

  group('Overview Today +/- and AUS/ACET sorting', () {
    test(
      'summarizeTodayPoints tracks net +/- and latest increase timestamps',
      () {
        final baseTime = DateTime(2026, 12, 22, 9, 0);
        final todayKey = '2026-12-22';

        final p0 = DailyAttendancePoint(
          id: '1',
          timestamp: baseTime,
          dateKey: todayKey,
          overallPercentage: 80.0,
          totalClasses: 40,
          totalAttended: 32,
          deltaOverall: 0.0,
          deltaAttended: 0,
          deltaHeld: 0,
          subjects: const [
            {
              'subject': 'Algorithms',
              'totalClasses': 10,
              'attendedClasses': 8,
              'percentage': 80.0,
            },
            {
              'subject': 'Operating Systems',
              'totalClasses': 10,
              'attendedClasses': 7,
              'percentage': 70.0,
            },
            {
              'subject': 'DBMS',
              'totalClasses': 10,
              'attendedClasses': 10,
              'percentage': 100.0,
            },
            {
              'subject': 'Networks',
              'totalClasses': 10,
              'attendedClasses': 7,
              'percentage': 70.0,
            },
          ],
        );

        // 10:30 AM: Operating Systems +1/+1, Networks missed (0/+1)
        final p1 = DailyAttendancePoint(
          id: '2',
          timestamp: baseTime.add(const Duration(minutes: 90)),
          dateKey: todayKey,
          overallPercentage: 78.6,
          totalClasses: 42,
          totalAttended: 33,
          deltaOverall: -1.4,
          deltaAttended: 1,
          deltaHeld: 2,
          subjects: const [
            {
              'subject': 'Algorithms',
              'totalClasses': 10,
              'attendedClasses': 8,
              'percentage': 80.0,
            },
            {
              'subject': 'Operating Systems',
              'totalClasses': 11,
              'attendedClasses': 8,
              'percentage': 72.7,
            },
            {
              'subject': 'DBMS',
              'totalClasses': 10,
              'attendedClasses': 10,
              'percentage': 100.0,
            },
            {
              'subject': 'Networks',
              'totalClasses': 11,
              'attendedClasses': 7,
              'percentage': 63.6,
            },
          ],
        );

        // 1:00 PM: DBMS +1/+1 (stays 100.0%), Algorithms unchanged
        final p2 = DailyAttendancePoint(
          id: '3',
          timestamp: baseTime.add(const Duration(hours: 4)),
          dateKey: todayKey,
          overallPercentage: 79.1,
          totalClasses: 43,
          totalAttended: 34,
          deltaOverall: 0.5,
          deltaAttended: 1,
          deltaHeld: 1,
          subjects: const [
            {
              'subject': 'Algorithms',
              'totalClasses': 10,
              'attendedClasses': 8,
              'percentage': 80.0,
            },
            {
              'subject': 'Operating Systems',
              'totalClasses': 11,
              'attendedClasses': 8,
              'percentage': 72.7,
            },
            {
              'subject': 'DBMS',
              'totalClasses': 11,
              'attendedClasses': 11,
              'percentage': 100.0,
            },
            {
              'subject': 'Networks',
              'totalClasses': 11,
              'attendedClasses': 7,
              'percentage': 63.6,
            },
          ],
        );

        final summary = AttendanceHistoryService.summarizeTodayPoints([
          p0,
          p1,
          p2,
        ]);

        expect(summary.hasChange, isTrue);
        expect(summary.attendedDelta, 2);
        expect(summary.missedDelta, 1);
        expect(summary.deltaPercentage, closeTo(-0.9, 0.01));

        final os = summary.subjectChangesByKey['operating systems']!;
        expect(os.isIncreasedToday, isTrue);
        expect(os.attendedDelta, 1);
        expect(os.missedDelta, 0);
        expect(os.lastIncreasedAt, p1.timestamp);

        final dbms = summary.subjectChangesByKey['dbms']!;
        expect(dbms.isIncreasedToday, isTrue);
        expect(dbms.attendedDelta, 1);
        expect(dbms.missedDelta, 0);
        expect(dbms.lastIncreasedAt, p2.timestamp);

        final net = summary.subjectChangesByKey['networks']!;
        expect(net.isIncreasedToday, isFalse);
        expect(net.attendedDelta, 0);
        expect(net.missedDelta, 1);
        expect(net.lastIncreasedAt, isNull);

        expect(summary.subjectChangesByKey['algorithms'], isNull);
      },
    );

    testWidgets(
      'AUS Overview shows today +/- and places latest increased subject on top by default',
      (tester) async {
        const roll = '24A91A0505';
        final now = DateTime.now();
        final todayKey =
            '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

        final latestPayload = {
          'overallPercentage': 80.5,
          'totalClasses': 43,
          'totalAttended': 35,
          'studentName': 'AUS STUDENT',
          'hasReport': true,
          'subjects': [
            {
              'subject': 'Algorithms',
              'totalClasses': 10,
              'attendedClasses': 8,
              'percentage': 80.0,
            },
            {
              'subject': 'Operating Systems',
              'totalClasses': 11,
              'attendedClasses': 9,
              'percentage': 81.8,
            },
            {
              'subject': 'Networks',
              'totalClasses': 11,
              'attendedClasses': 7,
              'percentage': 63.6,
            },
            {
              'subject': 'DBMS',
              'totalClasses': 11,
              'attendedClasses': 11,
              'percentage': 100.0,
            },
          ],
        };

        final dailyPoints = [
          {
            'id': '1',
            'timestamp': now.subtract(const Duration(hours: 3)).toIso8601String(),
            'dateKey': todayKey,
            'overallPercentage': 77.5,
            'totalClasses': 40,
            'totalAttended': 31,
            'deltaOverall': 0.0,
            'deltaAttended': 0,
            'deltaHeld': 0,
            'subjects': [
              {
                'subject': 'Algorithms',
                'totalClasses': 10,
                'attendedClasses': 8,
                'percentage': 80.0,
              },
              {
                'subject': 'Operating Systems',
                'totalClasses': 10,
                'attendedClasses': 8,
                'percentage': 80.0,
              },
              {
                'subject': 'Networks',
                'totalClasses': 10,
                'attendedClasses': 8,
                'percentage': 80.0,
              },
              {
                'subject': 'DBMS',
                'totalClasses': 10,
                'attendedClasses': 10,
                'percentage': 100.0,
              },
            ],
          },
          {
            'id': '2',
            'timestamp': now.subtract(const Duration(hours: 2)).toIso8601String(),
            'dateKey': todayKey,
            'overallPercentage': 79.0,
            'totalClasses': 41,
            'totalAttended': 32,
            'deltaOverall': 1.5,
            'deltaAttended': 1,
            'deltaHeld': 1,
            'subjects': [
              {
                'subject': 'Algorithms',
                'totalClasses': 10,
                'attendedClasses': 8,
                'percentage': 80.0,
              },
              {
                'subject': 'Operating Systems',
                'totalClasses': 11,
                'attendedClasses': 9,
                'percentage': 81.8,
              },
              {
                'subject': 'Networks',
                'totalClasses': 10,
                'attendedClasses': 8,
                'percentage': 80.0,
              },
              {
                'subject': 'DBMS',
                'totalClasses': 10,
                'attendedClasses': 10,
                'percentage': 100.0,
              },
            ],
          },
          {
            'id': '3',
            'timestamp': now.subtract(const Duration(minutes: 20)).toIso8601String(),
            'dateKey': todayKey,
            'overallPercentage': 80.5,
            'totalClasses': 43,
            'totalAttended': 35,
            'deltaOverall': 1.5,
            'deltaAttended': 3,
            'deltaHeld': 2,
            'subjects': latestPayload['subjects'],
          },
        ];

        SharedPreferences.setMockInitialValues({
          'attendance_ui_style': 'minimal',
          'attendance_roll': roll,
          'attendance_pwd': 'secret123',
          'college': 'aus',
          'attendance_cache_local_$roll': jsonEncode({
            'rollNumber': roll,
            'college': 'aus',
            'cachedAt': now.toIso8601String(),
            'data': latestPayload,
          }),
          'daily_attendance_date_$roll': todayKey,
          'daily_attendance_bubbles_$roll': jsonEncode(dailyPoints),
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
            latestPayload;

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

        // Hero shows today's minimal delta (3.0% + today)
        expect(find.text('3.0%'), findsOneWidget);
        expect(find.text('today'), findsOneWidget);

        // Subject cards show today's minimal + and - delta indicators
        expect(find.text('1.8%'), findsOneWidget);
        expect(find.text('16.4%'), findsOneWidget);
        expect(find.byIcon(Icons.north_east_rounded), findsWidgets);
        expect(find.byIcon(Icons.south_east_rounded), findsWidgets);

        // DBMS increased latest (20m ago) -> above Operating Systems (2h ago)
        // -> both above Algorithms & Networks (not increased today)
        final dbmsY = tester.getTopLeft(find.text('DBMS')).dy;
        final osY = tester.getTopLeft(find.text('Operating Systems')).dy;
        final algoY = tester.getTopLeft(find.text('Algorithms')).dy;
        final netY = tester.getTopLeft(find.text('Networks')).dy;
        expect(dbmsY, lessThan(osY));
        expect(osY, lessThan(algoY));
        expect(algoY, lessThan(netY));
      },
    );

    testWidgets(
      'ACET Overview stays normal without AUS today +/- badges or reordering',
      (tester) async {
        const roll = '24P31A0505';
        final now = DateTime.now();
        final todayKey =
            '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

        final latestPayload = {
          'overallPercentage': 82.0,
          'totalClasses': 21,
          'totalAttended': 17,
          'studentName': 'ACET STUDENT',
          'hasReport': true,
          'subjects': [
            {
              'subject': 'Algorithms',
              'totalClasses': 10,
              'attendedClasses': 8,
              'percentage': 80.0,
            },
            {
              'subject': 'Operating Systems',
              'totalClasses': 11,
              'attendedClasses': 9,
              'percentage': 81.8,
            },
          ],
        };

        final dailyPoints = [
          {
            'id': '1',
            'timestamp': now.subtract(const Duration(hours: 2)).toIso8601String(),
            'dateKey': todayKey,
            'overallPercentage': 80.0,
            'totalClasses': 20,
            'totalAttended': 16,
            'deltaOverall': 0.0,
            'deltaAttended': 0,
            'deltaHeld': 0,
            'subjects': [
              {
                'subject': 'Algorithms',
                'totalClasses': 10,
                'attendedClasses': 8,
                'percentage': 80.0,
              },
              {
                'subject': 'Operating Systems',
                'totalClasses': 10,
                'attendedClasses': 8,
                'percentage': 80.0,
              },
            ],
          },
          {
            'id': '2',
            'timestamp': now.subtract(const Duration(minutes: 10)).toIso8601String(),
            'dateKey': todayKey,
            'overallPercentage': 82.0,
            'totalClasses': 21,
            'totalAttended': 17,
            'deltaOverall': 2.0,
            'deltaAttended': 1,
            'deltaHeld': 1,
            'subjects': latestPayload['subjects'],
          },
        ];

        SharedPreferences.setMockInitialValues({
          'attendance_ui_style': 'minimal',
          'attendance_roll': roll,
          'attendance_pwd': 'secret123',
          'college': 'acet',
          'attendance_cache_local_$roll': jsonEncode({
            'rollNumber': roll,
            'college': 'acet',
            'cachedAt': now.toIso8601String(),
            'data': latestPayload,
          }),
          'daily_attendance_date_$roll': todayKey,
          'daily_attendance_bubbles_$roll': jsonEncode(dailyPoints),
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
            latestPayload;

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

        // ACET stays normal: no today delta indicators and original portal order preserved
        expect(find.text('today'), findsNothing);
        expect(find.text('1.8%'), findsNothing);
        expect(find.text('2.0%'), findsNothing);
        expect(find.byIcon(Icons.north_east_rounded), findsNothing);
        expect(find.byIcon(Icons.south_east_rounded), findsNothing);

        final algoY = tester.getTopLeft(find.text('Algorithms')).dy;
        final osY = tester.getTopLeft(find.text('Operating Systems')).dy;
        expect(algoY, lessThan(osY));
      },
    );

    test(
      'first sync today in afternoon carries over yesterday save so morning subjects are counted and preserved',
      () async {
        SharedPreferences.setMockInitialValues({});
        const roll = '24A91A0510';

        // Day 1 (yesterday) 5:00 PM
        final yesterday = DateTime(2026, 12, 23, 17, 0);
        AttendanceHistoryService.nowProvider = () => yesterday;
        await AttendanceHistoryService.recordSnapshot(roll, {
          'overallPercentage': 80.0,
          'totalClasses': 40,
          'totalAttended': 32,
          'subjects': [
            {
              'subject': 'Algorithms',
              'totalClasses': 16,
              'attendedClasses': 12,
              'percentage': 75.0,
            },
            {
              'subject': 'Operating Systems',
              'totalClasses': 12,
              'attendedClasses': 10,
              'percentage': 83.3,
            },
            {
              'subject': 'DBMS',
              'totalClasses': 12,
              'attendedClasses': 10,
              'percentage': 83.3,
            },
          ],
        });

        // Day 2 (today) 2:00 PM — first time opening today after morning classes
        final todayAfternoon = DateTime(2026, 12, 24, 14, 0);
        AttendanceHistoryService.nowProvider = () => todayAfternoon;

        // UI first reads today's points while showing cached data before live sync finishes
        final preSyncPoints =
            await AttendanceHistoryService.getTodayDailyPoints(roll);
        expect(preSyncPoints, isEmpty);

        // Live sync completes with morning classes (OS +1/+1, DBMS +1/+1)
        await AttendanceHistoryService.recordSnapshot(roll, {
          'overallPercentage': 81.0,
          'totalClasses': 42,
          'totalAttended': 34,
          'subjects': [
            {
              'subject': 'Algorithms',
              'totalClasses': 16,
              'attendedClasses': 12,
              'percentage': 75.0,
            },
            {
              'subject': 'Operating Systems',
              'totalClasses': 13,
              'attendedClasses': 11,
              'percentage': 84.6,
            },
            {
              'subject': 'DBMS',
              'totalClasses': 13,
              'attendedClasses': 11,
              'percentage': 84.6,
            },
          ],
        });

        final afternoonPoints =
            await AttendanceHistoryService.getTodayDailyPoints(roll);
        expect(afternoonPoints.length, 2);
        expect(afternoonPoints.first.isPriorDayBaseline, isTrue);
        expect(afternoonPoints.first.compactTimeLabel, 'Yesterday');
        expect(afternoonPoints.last.deltaAttended, 2);
        expect(afternoonPoints.last.deltaHeld, 2);

        final afternoonSummary =
            AttendanceHistoryService.summarizeTodayPoints(afternoonPoints);
        expect(afternoonSummary.hasChange, isTrue);
        expect(afternoonSummary.attendedDelta, 2);
        expect(afternoonSummary.missedDelta, 0);
        expect(
          afternoonSummary.subjectChangesByKey.keys,
          containsAll(['operating systems', 'dbms']),
        );

        // Later today at 4:00 PM — another period (Algorithms +1/+1) arrives
        AttendanceHistoryService.nowProvider = () => DateTime(2026, 12, 24, 16, 0);
        await AttendanceHistoryService.recordSnapshot(roll, {
          'overallPercentage': 81.4,
          'totalClasses': 43,
          'totalAttended': 35,
          'subjects': [
            {
              'subject': 'Algorithms',
              'totalClasses': 17,
              'attendedClasses': 13,
              'percentage': 76.5,
            },
            {
              'subject': 'Operating Systems',
              'totalClasses': 13,
              'attendedClasses': 11,
              'percentage': 84.6,
            },
            {
              'subject': 'DBMS',
              'totalClasses': 13,
              'attendedClasses': 11,
              'percentage': 84.6,
            },
          ],
        });

        final eveningPoints =
            await AttendanceHistoryService.getTodayDailyPoints(roll);
        expect(eveningPoints.length, 3);

        final eveningSummary =
            AttendanceHistoryService.summarizeTodayPoints(eveningPoints);
        expect(eveningSummary.attendedDelta, 3);
        expect(eveningSummary.heldDelta, 3);
        expect(eveningSummary.missedDelta, 0);
        expect(
          eveningSummary.subjectChangesByKey.keys,
          containsAll(['operating systems', 'dbms', 'algorithms']),
        );
      },
    );

    test(
      'first sync today with no change since yesterday does not create fake today delta',
      () async {
        SharedPreferences.setMockInitialValues({});
        const roll = '24A91A0511';

        AttendanceHistoryService.nowProvider = () => DateTime(2026, 12, 23, 17, 0);
        final sameData = {
          'overallPercentage': 80.0,
          'totalClasses': 40,
          'totalAttended': 32,
          'subjects': [
            {
              'subject': 'Operating Systems',
              'totalClasses': 20,
              'attendedClasses': 16,
              'percentage': 80.0,
            },
            {
              'subject': 'Algorithms',
              'totalClasses': 20,
              'attendedClasses': 16,
              'percentage': 80.0,
            },
          ],
        };
        await AttendanceHistoryService.recordSnapshot(roll, sameData);

        AttendanceHistoryService.nowProvider = () => DateTime(2026, 12, 24, 9, 0);
        await AttendanceHistoryService.recordSnapshot(roll, sameData);

        var points = await AttendanceHistoryService.getTodayDailyPoints(roll);
        expect(points.length, 1);
        expect(
          AttendanceHistoryService.summarizeTodayPoints(points).hasChange,
          isFalse,
        );

        // Class added later at 11:00 AM
        AttendanceHistoryService.nowProvider = () => DateTime(2026, 12, 24, 11, 0);
        await AttendanceHistoryService.recordSnapshot(roll, {
          'overallPercentage': 80.5,
          'totalClasses': 41,
          'totalAttended': 33,
          'subjects': [
            {
              'subject': 'Operating Systems',
              'totalClasses': 21,
              'attendedClasses': 17,
              'percentage': 81.0,
            },
            {
              'subject': 'Algorithms',
              'totalClasses': 20,
              'attendedClasses': 16,
              'percentage': 80.0,
            },
          ],
        });

        points = await AttendanceHistoryService.getTodayDailyPoints(roll);
        expect(points.length, 2);
        final summary = AttendanceHistoryService.summarizeTodayPoints(points);
        expect(summary.attendedDelta, 1);
        expect(summary.subjectChangesByKey.keys, contains('operating systems'));
      },
    );

    testWidgets(
      'AUS Overview immediately shows morning classes on first open today against yesterday save',
      (tester) async {
        const roll = '24A91A0512';
        final now = DateTime.now();
        final yesterday = now.subtract(const Duration(days: 1));
        final yesterdayKey =
            '${yesterday.year}-${yesterday.month.toString().padLeft(2, '0')}-${yesterday.day.toString().padLeft(2, '0')}';

        final yesterdayData = {
          'overallPercentage': 75.0,
          'totalClasses': 40,
          'totalAttended': 30,
          'studentName': 'AUS STUDENT',
          'hasReport': true,
          'subjects': [
            {
              'subject': 'Algorithms',
              'totalClasses': 20,
              'attendedClasses': 15,
              'percentage': 75.0,
            },
            {
              'subject': 'Operating Systems',
              'totalClasses': 20,
              'attendedClasses': 15,
              'percentage': 75.0,
            },
          ],
        };

        final todayAfternoonData = {
          'overallPercentage': 76.2,
          'totalClasses': 42,
          'totalAttended': 32,
          'studentName': 'AUS STUDENT',
          'hasReport': true,
          'subjects': [
            {
              'subject': 'Algorithms',
              'totalClasses': 20,
              'attendedClasses': 15,
              'percentage': 75.0,
            },
            {
              'subject': 'Operating Systems',
              'totalClasses': 22,
              'attendedClasses': 17,
              'percentage': 77.3,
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
            'cachedAt': yesterday.toIso8601String(),
            'data': yesterdayData,
          }),
          'attendance_history_curr_$roll': jsonEncode({
            ...yesterdayData,
            'timestamp': yesterday.toIso8601String(),
          }),
          'daily_attendance_date_$roll': yesterdayKey,
          'daily_attendance_bubbles_$roll': jsonEncode([
            {
              'id': 'y1',
              'timestamp': yesterday.toIso8601String(),
              'dateKey': yesterdayKey,
              'overallPercentage': 75.0,
              'totalClasses': 40,
              'totalAttended': 30,
              'deltaOverall': 0.0,
              'deltaAttended': 0,
              'deltaHeld': 0,
              'subjects': yesterdayData['subjects'],
            },
          ]),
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
            todayAfternoonData;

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
        await tester.pump(const Duration(milliseconds: 350));

        // Overview hero and subject card immediately reflect today's +2 morning classes
        expect(find.text('1.2%'), findsOneWidget);
        expect(find.text('today'), findsOneWidget);
        expect(find.text('2.3%'), findsOneWidget);
        expect(find.byIcon(Icons.north_east_rounded), findsWidgets);

        // Operating Systems gained today -> sorted above unchanged Algorithms
        final osY = tester.getTopLeft(find.text('Operating Systems')).dy;
        final algoY = tester.getTopLeft(find.text('Algorithms')).dy;
        expect(osY, lessThan(algoY));
      },
    );

    testWidgets(
      'does not replay earlier checkpoint increase animation when reopening with same cached numbers',
      (tester) async {
        const roll = '24A91A0513';
        final now = DateTime.now();
        final todayKey =
            '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

        final sameData = {
          'overallPercentage': 72.8,
          'totalClasses': 301,
          'totalAttended': 219,
          'studentName': 'AUS STUDENT',
          'hasReport': true,
          'subjects': [
            {
              'subject': 'Algorithms',
              'totalClasses': 50,
              'attendedClasses': 37,
              'percentage': 74.0,
            },
          ],
        };

        SharedPreferences.setMockInitialValues({
          'attendance_ui_style': 'classic',
          'attendance_roll': roll,
          'attendance_pwd': 'secret123',
          'college': 'aus',
          'attendance_cache_local_$roll': jsonEncode({
            'rollNumber': roll,
            'college': 'aus',
            'cachedAt': now.subtract(const Duration(minutes: 4)).toIso8601String(),
            'data': sameData,
          }),
          'daily_attendance_date_$roll': todayKey,
          'daily_attendance_bubbles_$roll': jsonEncode([
            {
              'id': 'p1',
              'timestamp': now.subtract(const Duration(hours: 3)).toIso8601String(),
              'dateKey': todayKey,
              'overallPercentage': 71.4,
              'totalClasses': 300,
              'totalAttended': 214,
              'deltaOverall': 0.0,
              'deltaAttended': 0,
              'deltaHeld': 0,
              'subjects': [
                {
                  'subject': 'Algorithms',
                  'totalClasses': 49,
                  'attendedClasses': 35,
                  'percentage': 71.4,
                },
              ],
            },
            {
              'id': 'p2',
              'timestamp': now.subtract(const Duration(minutes: 4)).toIso8601String(),
              'dateKey': todayKey,
              'overallPercentage': 72.8,
              'totalClasses': 301,
              'totalAttended': 219,
              'deltaOverall': 1.4,
              'deltaAttended': 5,
              'deltaHeld': 1,
              'subjects': sameData['subjects'],
            },
          ]),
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
            sameData;

        await tester.binding.setSurfaceSize(const Size(800, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildTestTheme(),
            home: const AttendanceScreen(),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Cached 72.8% and 74.0% must render statically right away (no roll from 71.4%)
        expect(find.text('72.8%'), findsOneWidget);
        expect(find.text('74.0%'), findsOneWidget);

        // Let background sync finish (same numbers) — still static, no animation
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('72.8%'), findsOneWidget);
        expect(find.text('74.0%'), findsOneWidget);

        // Switch to Insights tab and verify redesigned Overall card renders cleanly
        await tester.tap(find.text('Insights'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('OVERALL'), findsOneWidget);
        expect(find.text('72.8%'), findsNWidgets(2));
        expect(find.text('219'), findsOneWidget);
        expect(find.text('301'), findsOneWidget);
        expect(find.text('82'), findsOneWidget);
      },
    );

    testWidgets(
      'animates overall percentage only when live sync brings a new higher value',
      (tester) async {
        const roll = '24A91A0514';
        final now = DateTime.now();
        final gate = Completer<Map<String, dynamic>>();

        final oldData = {
          'overallPercentage': 72.8,
          'totalClasses': 301,
          'totalAttended': 219,
          'studentName': 'AUS STUDENT',
          'hasReport': true,
          'subjects': [
            {
              'subject': 'Algorithms',
              'totalClasses': 50,
              'attendedClasses': 37,
              'percentage': 74.0,
            },
          ],
        };

        final newerData = {
          'overallPercentage': 75.5,
          'totalClasses': 306,
          'totalAttended': 231,
          'studentName': 'AUS STUDENT',
          'hasReport': true,
          'subjects': [
            {
              'subject': 'Algorithms',
              'totalClasses': 55,
              'attendedClasses': 42,
              'percentage': 76.4,
            },
          ],
        };

        SharedPreferences.setMockInitialValues({
          'attendance_ui_style': 'classic',
          'attendance_roll': roll,
          'attendance_pwd': 'secret123',
          'college': 'aus',
          'attendance_cache_local_$roll': jsonEncode({
            'rollNumber': roll,
            'college': 'aus',
            'cachedAt': now.subtract(const Duration(minutes: 10)).toIso8601String(),
            'data': oldData,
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
        }) =>
            gate.future;

        await tester.binding.setSurfaceSize(const Size(800, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: buildTestTheme(),
            home: const AttendanceScreen(),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('72.8%'), findsOneWidget);

        // Live sync delivers a brand-new higher percentage
        gate.complete(newerData);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Mid-animation: target 75.5% is not static yet
        expect(find.text('75.5%'), findsNothing);

        // After animation finishes, settles on 75.5%
        await tester.pump(const Duration(milliseconds: 2000));
        expect(find.text('75.5%'), findsOneWidget);
      },
    );
  });
}

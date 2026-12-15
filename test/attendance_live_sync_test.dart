import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/screens/attendance_screen.dart';
import 'package:utopia_app/screens/attendance_what_if_tab.dart';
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
    AusAttendanceService.debugWebViewLoginOverride = null;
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
        expect(find.text('88.0%'), findsOneWidget);
        expect(find.text('Synced just now'), findsOneWidget);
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

        // Switch to Insights tab to verify upgraded Today's Checkpoints UI
        await tester.tap(find.text('Insights'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        await tester.scrollUntilVisible(
          find.text('Latest'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();

        expect(find.text("TODAY'S CHECKPOINTS"), findsOneWidget);
        expect(find.text('1 class attended today'), findsOneWidget);
        expect(find.text('+1/1'), findsOneWidget);
        expect(find.text('Baseline'), findsOneWidget);
        expect(find.text('Latest'), findsOneWidget);

        // Tap Latest checkpoint to inspect subject diff modal
        await tester.tap(find.text('Latest'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.text('CHANGED AT THIS CHECKPOINT'), findsOneWidget);
        expect(find.text('Present (+1/1)'), findsOneWidget);
      },
    );

    testWidgets(
      'Minimal Attendance Trend renders compact stat strip and toggles unchanged subjects',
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

        expect(find.text('Attendance Trend'), findsOneWidget);
        expect(find.text('Overall'), findsOneWidget);
        expect(find.text('Held'), findsOneWidget);
        expect(find.text('Attended'), findsOneWidget);
        expect(find.text('Changed (1)'), findsOneWidget);
        expect(find.text('Operating Systems'), findsOneWidget);
        expect(find.text('Algorithms'), findsNothing);
        expect(find.text('Show all 2'), findsOneWidget);

        await tester.tap(find.text('Show all 2'));
        await tester.pump();

        expect(find.text('All subjects (2)'), findsOneWidget);
        expect(find.text('Algorithms'), findsOneWidget);
        expect(find.text('Changed only'), findsOneWidget);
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
}

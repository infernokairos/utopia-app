import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/screens/attendance_screen.dart';
import 'package:utopia_app/services/attendance_ranking_service.dart';
import 'package:utopia_app/services/attendance_service.dart';
import 'package:utopia_app/widgets/attendance_ranking_card.dart';
import 'package:utopia_app/widgets/home_attendance_cards.dart';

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
    AttendanceRankingService.debugSyncOverride = null;
    AttendanceRankingService.debugFetchOverride = null;
    AttendanceRankingService.debugProfileBranchOverride = null;
    await AttendanceService.clearSessionCache();
  });

  group('AttendanceRankingService cohort resolution', () {
    test('separates AUS and ACET and normalizes aec to acet', () {
      final aus = AttendanceRankingService.resolveCohort(
        college: 'aus',
        rollNumber: '25B11CS042',
      );
      final acet = AttendanceRankingService.resolveCohort(
        college: 'aec',
        rollNumber: '25P31A0510',
      );
      final unsupported = AttendanceRankingService.resolveCohort(
        college: 'other',
        rollNumber: '25B11CS042',
      );

      expect(aus, isNotNull);
      expect(aus!.college, 'aus');
      expect(aus.collegeLabel, 'AUS');
      expect(aus.branchName, 'CSE');
      expect(aus.batchYear, '25');

      expect(acet, isNotNull);
      expect(acet!.college, 'acet');
      expect(acet.collegeLabel, 'ACET');
      expect(acet.branchName, 'CSE');
      expect(acet.batchYear, '25');

      expect(aus.cohortKey, isNot(acet.cohortKey));
      expect(unsupported, isNull);
    });

    test('matches lateral entry student with same batch & branch classmates', () {
      final regular = AttendanceRankingService.resolveCohort(
        college: 'aus',
        rollNumber: '24B11CS001',
      );
      final lateral = AttendanceRankingService.resolveCohort(
        college: 'aus',
        rollNumber: '25B15CS012',
      );
      final junior = AttendanceRankingService.resolveCohort(
        college: 'aus',
        rollNumber: '25B11CS001',
      );

      expect(regular?.cohortKey, 'aus|24|cse');
      expect(lateral?.cohortKey, 'aus|24|cse');
      expect(junior?.cohortKey, 'aus|25|cse');
    });

    test('normalizes portal branch names to match profile branches', () {
      final fromPortal = AttendanceRankingService.resolveCohort(
        college: 'acet',
        rollNumber: '24P31A4201',
        portalBranch: 'Artificial Intelligence and Machine Learning',
      );
      final fromProfile = AttendanceRankingService.resolveCohort(
        college: 'acet',
        rollNumber: '24P31A4299',
        profileBranch: 'CSE (AI & ML)',
      );

      expect(fromPortal?.cohortKey, fromProfile?.cohortKey);
      expect(fromPortal?.branchName, 'CSE (AI & ML)');
    });
  });

  group('AttendanceRankingService ranking math & preferences', () {
    test('defaults to enabled and persists opt-out', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await AttendanceRankingService.isRankingEnabled(), isTrue);

      await AttendanceRankingService.setRankingEnabled(false);
      expect(await AttendanceRankingService.isRankingEnabled(), isFalse);

      await AttendanceRankingService.setRankingEnabled(true);
      expect(await AttendanceRankingService.isRankingEnabled(), isTrue);
    });

    test('ranks classmates accurately with ties and concise insight', () {
      final cohort = AttendanceRankingService.resolveCohort(
        college: 'aus',
        rollNumber: '25B11CS042',
      )!;

      final result = AttendanceRankingService.buildRankingResult(
        cohort: cohort,
        myPercentage: 84.0,
        rawEntries: const [
          ClassRankEntry(
            uid: 'u1',
            displayName: 'Aarav',
            percentage: 92.0,
            attended: 92,
            held: 100,
            rank: 0,
          ),
          ClassRankEntry(
            uid: 'u2',
            displayName: 'Diya',
            percentage: 84.0,
            attended: 84,
            held: 100,
            rank: 0,
          ),
          ClassRankEntry(
            uid: 'me',
            displayName: 'You',
            percentage: 84.0,
            attended: 42,
            held: 50,
            rank: 0,
            isMe: true,
          ),
          ClassRankEntry(
            uid: 'u4',
            displayName: 'Rohan',
            percentage: 68.0,
            attended: 68,
            held: 100,
            rank: 0,
          ),
        ],
      );

      expect(result.myRank, 2);
      expect(result.totalStudents, 4);
      expect(result.topPercentage, 92.0);
      expect(result.lowestPercentage, 68.0);
      expect(result.classAverage, 82.0);
      expect(result.deltaFromAverage, 2.0);
      expect(result.insight, '2.0% above class average');
    });

    test('excludes stale (>10 days) and >100% entries from ranking', () {
      final now = DateTime(2026, 12, 27, 12, 0);

      expect(
        AttendanceRankingService.isEligibleRankingEntry(
          percentage: 85.0,
          held: 100,
          attended: 85,
          updatedAt: now.subtract(const Duration(days: 9)),
          now: now,
        ),
        isTrue,
      );

      // 11 days old -> excluded
      expect(
        AttendanceRankingService.isEligibleRankingEntry(
          percentage: 85.0,
          held: 100,
          attended: 85,
          updatedAt: now.subtract(const Duration(days: 11)),
          now: now,
        ),
        isFalse,
      );

      // Missing timestamp -> excluded
      expect(
        AttendanceRankingService.isEligibleRankingEntry(
          percentage: 85.0,
          held: 100,
          attended: 85,
          updatedAt: null,
          now: now,
        ),
        isFalse,
      );

      // Over 100% -> excluded
      expect(
        AttendanceRankingService.isEligibleRankingEntry(
          percentage: 104.5,
          held: 100,
          attended: 100,
          updatedAt: now,
          now: now,
        ),
        isFalse,
      );
      expect(
        AttendanceRankingService.isEligibleRankingEntry(
          percentage: 95.0,
          held: 100,
          attended: 105,
          updatedAt: now,
          now: now,
        ),
        isFalse,
      );

      // Invalid / fake roll number -> excluded
      expect(
        AttendanceRankingService.isEligibleRankingEntry(
          percentage: 85.0,
          held: 100,
          attended: 85,
          rollNumber: 'fake123',
          updatedAt: now,
          now: now,
        ),
        isFalse,
      );
      expect(
        AttendanceRankingService.isEligibleRankingEntry(
          percentage: 85.0,
          held: 100,
          attended: 85,
          rollNumber: '25B11CS042',
          updatedAt: now,
          now: now,
        ),
        isTrue,
      );
    });

    test('deduplicates same roll across different accounts, updates only on new data, and drops fakes',
        () {
      final cohort = AttendanceRankingService.resolveCohort(
        college: 'aus',
        rollNumber: '25B11CS042',
      )!;
      final t1 = DateTime(2026, 12, 27, 10, 0);
      final t2 = DateTime(2026, 12, 27, 14, 0);

      final result = AttendanceRankingService.buildRankingResult(
        cohort: cohort,
        myPercentage: 84.0,
        rawEntries: [
          // Same user's second account with same roll should not show up twice
          ClassRankEntry(
            uid: 'alt_account_uid',
            rollNumber: '25b11cs042',
            displayName: 'Old Alt',
            percentage: 80.0,
            attended: 40,
            held: 50,
            rank: 0,
            updatedAt: t2,
          ),
          ClassRankEntry(
            uid: 'my_uid',
            rollNumber: '25B11CS042',
            displayName: 'Kiran',
            percentage: 84.0,
            attended: 42,
            held: 50,
            rank: 0,
            updatedAt: t1,
            isMe: true,
          ),
          // Classmate with two accounts & NEWER data on second account -> updates to 90%
          ClassRankEntry(
            uid: 'u2_acc1',
            rollNumber: '25B11CS010',
            displayName: 'Aarav',
            percentage: 86.0,
            attended: 43,
            held: 50,
            rank: 0,
            updatedAt: t1,
          ),
          ClassRankEntry(
            uid: 'u2_acc2',
            rollNumber: '25B11CS010',
            displayName: 'Aarav Alt',
            percentage: 90.0,
            attended: 45,
            held: 50,
            rank: 0,
            updatedAt: t2,
          ),
          // Classmate with two accounts & SAME data -> keep first, no dupe
          ClassRankEntry(
            uid: 'u3_acc1',
            rollNumber: '25B11CS011',
            displayName: 'Diya',
            percentage: 78.0,
            attended: 39,
            held: 50,
            rank: 0,
            updatedAt: t1,
          ),
          ClassRankEntry(
            uid: 'u3_acc2',
            rollNumber: '25B11CS011',
            displayName: 'Diya Alt',
            percentage: 78.0,
            attended: 39,
            held: 50,
            rank: 0,
            updatedAt: t2,
          ),
          // Fake roll entry -> dropped
          ClassRankEntry(
            uid: 'fake_uid',
            rollNumber: 'FAKE99',
            displayName: 'Bot',
            percentage: 99.0,
            attended: 99,
            held: 100,
            rank: 0,
            updatedAt: t2,
          ),
        ],
      );

      expect(result.totalStudents, 3);
      expect(result.entries.map((e) => e.rollNumber), [
        '25B11CS010',
        '25B11CS042',
        '25B11CS011',
      ]);
      expect(result.entries[0].percentage, 90.0);
      expect(result.entries[1].isMe, isTrue);
      expect(result.entries[1].percentage, 84.0);
      expect(result.entries[2].displayName, 'Diya');
      expect(result.myRank, 2);

      // rollDedupeKey is deterministic across case/whitespace and invalid for fakes
      expect(
        AttendanceRankingService.rollDedupeKey(' 25b11cs042 '),
        AttendanceRankingService.rollDedupeKey('25B11CS042'),
      );
      expect(AttendanceRankingService.rollDedupeKey('25B11CS042'), hasLength(64));
      expect(AttendanceRankingService.rollDedupeKey('fake99'), isEmpty);
    });

    test('skips syncing when roll is invalid or data is cached', () async {
      final cohort = AttendanceRankingService.resolveCohort(
        college: 'aus',
        rollNumber: '25B11CS042',
      )!;
      int syncCalls = 0;
      AttendanceRankingService.debugSyncOverride = (
        c, {
        required rollNumber,
        required percentage,
        required attended,
        required held,
      }) async {
        syncCalls++;
      };

      await AttendanceRankingService.syncCurrentUserAttendance(
        cohort: cohort,
        rollNumber: 'fake',
        percentage: 85.0,
        attended: 85,
        held: 100,
      );
      await AttendanceRankingService.syncCurrentUserAttendance(
        cohort: cohort,
        rollNumber: '25B11CS042',
        percentage: 85.0,
        attended: 85,
        held: 100,
        isFromCache: true,
      );
      expect(syncCalls, 0);

      await AttendanceRankingService.syncCurrentUserAttendance(
        cohort: cohort,
        rollNumber: '25b11cs042',
        percentage: 85.0,
        attended: 85,
        held: 100,
      );
      expect(syncCalls, 1);
    });

    test('returns solo result when no other classmates have synced yet',
        () async {
      final cohort = AttendanceRankingService.resolveCohort(
        college: 'aus',
        rollNumber: '25B11CS042',
      )!;

      final result = await AttendanceRankingService.fetchClassRanking(
        cohort: cohort,
        myPercentage: 82.0,
        myAttended: 82,
        myHeld: 100,
        myDisplayName: 'Kiran',
      );

      expect(result.isSolo, isTrue);
      expect(result.totalStudents, 1);
      expect(result.myRank, 1);
      expect(result.entries.single.isMe, isTrue);
      expect(result.insight, 'Classmates appear here as they sync');
    });

    test('detects >100% invalid attendance for portal and home snapshot', () {
      expect(
        AttendanceRankingService.isInvalidOver100({
          'overallPercentage': 105.2,
          'totalClasses': 100,
          'totalAttended': 100,
        }),
        isTrue,
      );
      expect(
        AttendanceRankingService.isInvalidOver100({
          'overallPercentage': 95.0,
          'totalClasses': 50,
          'totalAttended': 55,
        }),
        isTrue,
      );
      expect(
        AttendanceRankingService.isInvalidOver100({
          'overallPercentage': 84.0,
          'totalClasses': 50,
          'totalAttended': 42,
        }),
        isFalse,
      );

      const snapshot = HomeAttendanceSnapshot(
        hasSelectedUniversity: true,
        isConnected: true,
        overallPercentage: 112.0,
        totalAttended: 112,
        totalClasses: 100,
      );
      expect(snapshot.isNotListed, isTrue);
      expect(snapshot.hasPercentage, isFalse);
    });
  });

  group('AttendanceRankingCard & AttendanceScreen integration', () {
    testWidgets('AttendanceRankingCard renders rank, stats, and opens class list',
        (tester) async {
      final cohort = AttendanceRankingService.resolveCohort(
        college: 'aus',
        rollNumber: '25B11CS042',
      )!;
      final result = AttendanceRankingService.buildRankingResult(
        cohort: cohort,
        myPercentage: 86.0,
        rawEntries: const [
          ClassRankEntry(
            uid: 'u1',
            displayName: 'Aarav',
            percentage: 94.0,
            attended: 47,
            held: 50,
            rank: 0,
          ),
          ClassRankEntry(
            uid: 'me',
            displayName: 'Kiran',
            percentage: 86.0,
            attended: 43,
            held: 50,
            rank: 0,
            isMe: true,
          ),
          ClassRankEntry(
            uid: 'u3',
            displayName: 'Sneha',
            percentage: 72.0,
            attended: 36,
            held: 50,
            rank: 0,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: AttendanceRankingCard(result: result),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('#2'), findsOneWidget);
      expect(find.text('of 3'), findsOneWidget);
      expect(find.text('86.0%'), findsOneWidget);
      expect(find.text('Class avg'), findsOneWidget);
      expect(find.text('84.0%'), findsOneWidget);
      expect(find.text('94.0%'), findsOneWidget);
      expect(find.text('2.0% above class average'), findsOneWidget);

      await tester.tap(find.text('Class list ›'));
      await tester.pumpAndSettle();

      expect(find.text('Class Ranking'), findsOneWidget);
      expect(find.text('Aarav'), findsOneWidget);
      expect(find.text('Kiran'), findsOneWidget);
      expect(find.text('You'), findsOneWidget);
    });

    testWidgets(
      'AttendanceScreen shows Ranking below 3D Attendance by default and hides when turned off in settings',
      (tester) async {
        const roll = '25B11CS042';
        final data = {
          'overallPercentage': 84.0,
          'totalClasses': 50,
          'totalAttended': 42,
          'studentName': 'KIRAN KUMAR',
          'hasReport': true,
          'subjects': [
            {
              'subject': 'Data Structures',
              'totalClasses': 25,
              'attendedClasses': 22,
              'percentage': 88.0,
            },
            {
              'subject': 'Operating Systems',
              'totalClasses': 25,
              'attendedClasses': 20,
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

        AttendanceRankingService.debugProfileBranchOverride = 'CSE';
        AttendanceRankingService.debugSyncOverride = (
          cohort, {
          required rollNumber,
          required percentage,
          required attended,
          required held,
        }) async {};
        AttendanceRankingService.debugFetchOverride = ({
          required cohort,
          required myPercentage,
          required myAttended,
          required myHeld,
          String? myRollNumber,
        }) async {
          return AttendanceRankingService.buildRankingResult(
            cohort: cohort,
            myPercentage: myPercentage,
            rawEntries: [
              const ClassRankEntry(
                uid: 'u1',
                displayName: 'Topper',
                percentage: 92.0,
                attended: 46,
                held: 50,
                rank: 0,
              ),
              ClassRankEntry(
                uid: 'me',
                displayName: 'Kiran',
                percentage: myPercentage,
                attended: myAttended,
                held: myHeld,
                rank: 0,
                isMe: true,
              ),
            ],
          );
        };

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

        // Scroll down past 3D Attendance to Ranking
        final listFinder = find.byType(ListView).first;
        await tester.scrollUntilVisible(
          find.byType(AttendanceRankingCard),
          300,
          scrollable: find
              .descendant(of: listFinder, matching: find.byType(Scrollable))
              .first,
        );
        await tester.pump(const Duration(milliseconds: 700));

        expect(find.text('3D Attendance'), findsOneWidget);
        expect(find.text('Ranking'), findsOneWidget);
        expect(find.byType(AttendanceRankingCard), findsOneWidget);
        expect(find.text('#2'), findsOneWidget);
        expect(find.text('of 2'), findsOneWidget);

        // Open Attendance Settings (3-dot menu) and turn off Class Ranking
        await tester.tap(find.byIcon(Icons.more_vert_rounded));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.text('Class Ranking'), findsOneWidget);
        await tester.tap(find.text('Class Ranking'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        // Dismiss sheet
        Navigator.of(tester.element(find.text('Class Ranking'))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.byType(AttendanceRankingCard), findsNothing);
        expect(await AttendanceRankingService.isRankingEnabled(), isFalse);
      },
    );

    testWidgets(
      'AttendanceScreen hides attendance and shows not listed when total attendance > 100%',
      (tester) async {
        const roll = '25B11CS042';
        final over100Data = {
          'overallPercentage': 114.5,
          'totalClasses': 40,
          'totalAttended': 46,
          'studentName': 'KIRAN KUMAR',
          'hasReport': true,
          'subjects': [
            {
              'subject': 'Data Structures',
              'totalClasses': 40,
              'attendedClasses': 46,
              'percentage': 115.0,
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
            'data': over100Data,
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
            over100Data;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const AttendanceScreen(),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.text('Attendance is not listed currently'), findsOneWidget);
        expect(find.text('114.5%'), findsNothing);
        expect(find.text('Data Structures'), findsNothing);
        expect(find.text('Insights'), findsNothing);
      },
    );
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/models/user_timetable.dart';
import 'package:utopia_app/screens/custom_timetable_screen.dart';
import 'package:utopia_app/screens/timetable_screen.dart';
import 'package:utopia_app/services/timetable_ai_service.dart';
import 'package:utopia_app/services/user_timetable_service.dart';
import 'package:utopia_app/widgets/timetable_widgets.dart';

void main() {
  group('UserTimetable & time helpers', () {
    test('parses and formats clock times & durations accurately', () {
      expect(parseTimetableMinutes('09:30 AM'), 9 * 60 + 30);
      expect(parseTimetableMinutes('12:00 PM'), 12 * 60);
      expect(parseTimetableMinutes('01:50 PM'), 13 * 60 + 50);
      expect(parseTimetableMinutes('14:15'), 14 * 60 + 15);
      expect(formatMinutesAsClock(14 * 60 + 15), '2:15 PM');
      expect(formatMinutesAsClock(9 * 60, compact: true), '9a');
      expect(formatMinutesPreciseCompact(10 * 60 + 20), '10:20a');
      expect(formatMinutesPreciseCompact(12 * 60), '12:00p');
      expect(formatDurationCompact(50), '50m');
      expect(formatDurationCompact(100), '1h 40m');
    });

    test('resolveSchedulePeriods infers PM for unsuffixed afternoon portal times', () {
      const periods = [
        TimetablePeriod(period: 1, start: '09:30', end: '10:20'),
        TimetablePeriod(period: 2, start: '12:00', end: '01:00'),
        TimetablePeriod(period: 3, start: '01:00', end: '01:50'),
        TimetablePeriod(period: 4, start: '03:30', end: '04:20'),
      ];

      final resolved = resolveSchedulePeriods(periods);
      expect(resolved[0], (9 * 60 + 30, 10 * 60 + 20));
      expect(resolved[1], (12 * 60, 13 * 60));
      expect(resolved[2], (13 * 60, 13 * 60 + 50));
      expect(resolved[3], (15 * 60 + 30, 16 * 60 + 20));
    });

    test('resolves custom subject iconKey across Timetable & Attendance', () {
      const timetable = UserTimetable(
        periods: [
          TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
        ],
        week: [
          TimetableDay(day: 'Mon', slots: ['Lab-A']),
        ],
        subjectMeta: {
          'Lab-A': TimetableSubjectMeta(
            nickname: 'OSL',
            colorValue: 0xFF10B981,
            iconKey: 'terminal',
            attendanceTitle: 'Operating Systems Lab',
          ),
        },
      );

      final roundTrip = UserTimetable.fromJson(timetable.toJson());
      expect(roundTrip.iconForSubject('Lab-A'), Icons.terminal_rounded);
      expect(
        roundTrip.iconForAttendanceSubject('Operating Systems Lab'),
        Icons.terminal_rounded,
      );
    });

    test('buildForkedCopy creates an independent editable copy with fork origin', () {
      final pub = PublicTimetable(
        id: 'pub_99',
        title: 'CSE 3-B',
        authorUid: 'author_1',
        authorName: 'Riya',
        updatedAt: DateTime(2026, 12, 15),
        timetable: const UserTimetable(
          title: 'CSE 3-B',
          publicId: 'pub_99',
          isPublic: true,
          periods: [
            TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
          ],
          week: [
            TimetableDay(day: 'Mon', slots: ['Algorithms']),
          ],
        ),
      );

      final forked = UserTimetableService.buildForkedCopy(pub);
      expect(forked.isPublic, isFalse);
      expect(forked.publicId, isNull);
      expect(forked.forkedFromId, 'pub_99');
      expect(forked.forkedFromTitle, 'CSE 3-B');
      expect(forked.forkedFromAuthor, 'Riya');
      expect(forked.week.first.slots.first, 'Algorithms');
    });

    test('serializes and deserializes nicknames, colors, and public metadata', () {
      const timetable = UserTimetable(
        title: 'CSE 3-B · Sem 5',
        publicId: 'pub_123',
        isPublic: true,
        periods: [
          TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
          TimetablePeriod(period: 2, start: '10:20 AM', end: '11:10 AM'),
        ],
        week: [
          TimetableDay(
            day: 'Mon',
            slots: ['Discrete Mathematics', 'Operating Systems'],
          ),
        ],
        subjectMeta: {
          'Discrete Mathematics': TimetableSubjectMeta(
            nickname: 'DM',
            colorValue: 0xFF3B82F6,
            attendanceTitle: 'Discrete Mathematics',
          ),
          'Operating Systems': TimetableSubjectMeta(
            nickname: 'OS',
            colorValue: 0xFF10B981,
          ),
        },
      );

      final roundTrip = UserTimetable.fromJson(timetable.toJson());
      expect(roundTrip.title, 'CSE 3-B · Sem 5');
      expect(roundTrip.publicId, 'pub_123');
      expect(roundTrip.isPublic, isTrue);
      expect(roundTrip.displaySubjectName('Discrete Mathematics'), 'DM');
      expect(roundTrip.displaySubjectName('Operating Systems'), 'OS');
      expect(
        roundTrip.colorForSubject('Discrete Mathematics').toARGB32(),
        0xFF3B82F6,
      );
      expect(roundTrip.uniqueSubjects, [
        'Discrete Mathematics',
        'Operating Systems',
      ]);
    });

    test('matchesAttendanceSubject supports exact, acronym, nickname, and linked titles', () {
      const timetable = UserTimetable(
        periods: [
          TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
        ],
        week: [
          TimetableDay(
            day: 'Mon',
            slots: ['Discrete Mathematics', 'Lab-A', 'DM'],
          ),
        ],
        subjectMeta: {
          'Discrete Mathematics': TimetableSubjectMeta(
            nickname: 'DiscM',
            colorValue: 0xFF3B82F6,
          ),
          'Lab-A': TimetableSubjectMeta(
            nickname: 'OSL',
            attendanceTitle: 'Operating Systems Lab',
          ),
        },
      );

      expect(
        timetable.matchesAttendanceSubject(
          'Discrete Mathematics',
          'Discrete Mathematics',
        ),
        isTrue,
      );
      expect(
        timetable.matchesAttendanceSubject('Discrete Mathematics', 'DiscM'),
        isTrue,
      );
      expect(
        timetable.matchesAttendanceSubject('Discrete Mathematics', 'DM'),
        isTrue,
      );
      expect(
        timetable.matchesAttendanceSubject('Operating Systems Lab', 'Lab-A'),
        isTrue,
      );
      expect(
        timetable.matchesAttendanceSubject('Operating Systems Lab', 'OSL'),
        isTrue,
      );
      expect(
        timetable.matchesAttendanceSubject('Discrete Mathematics', 'free'),
        isFalse,
      );
      expect(
        timetable.matchesAttendanceSubject('Discrete Mathematics', ''),
        isFalse,
      );
    });

    test('buildDayTimelineBlocks merges consecutive identical periods', () {
      const timetable = UserTimetable(
        periods: [
          TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
          TimetablePeriod(period: 2, start: '10:20 AM', end: '11:10 AM'),
          TimetablePeriod(period: 3, start: '11:10 AM', end: '12:00 PM'),
        ],
        week: [
          TimetableDay(
            day: 'Mon',
            slots: ['OS Lab', 'OS Lab', 'DBMS'],
          ),
        ],
      );

      final blocks = buildDayTimelineBlocks(timetable, 'Mon');
      expect(blocks.length, 2);
      expect(blocks[0].subject, 'OS Lab');
      expect(blocks[0].durationMinutes, 100);
      expect(blocks[0].periodTag, 'P1–2');
      expect(blocks[1].subject, 'DBMS');
      expect(blocks[1].durationMinutes, 50);
    });

    test('saveLocalTimetable and getCachedTimetable persist locally with 0 network calls', () async {
      SharedPreferences.setMockInitialValues({});
      const tt = UserTimetable(
        periods: [
          TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
        ],
        week: [
          TimetableDay(day: 'Mon', slots: ['Algorithms']),
        ],
      );

      await UserTimetableService.saveLocalTimetable(tt);
      final cached = await UserTimetableService.getCachedTimetable();
      expect(cached, isNotNull);
      expect(cached!.week.first.slots.first, 'Algorithms');
    });
  });

  group('TimetableDayTimeline & TimetableWeekGrid', () {
    testWidgets('TimetableDayTimeline renders live NOW line & active status strip', (
      tester,
    ) async {
      const timetable = UserTimetable(
        periods: [
          TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
          TimetablePeriod(period: 2, start: '10:20 AM', end: '11:10 AM'),
        ],
        week: [
          TimetableDay(
            day: 'Mon',
            slots: ['Discrete Mathematics', 'Operating Systems'],
          ),
        ],
        subjectMeta: {
          'Discrete Mathematics': TimetableSubjectMeta(
            nickname: 'DM',
            colorValue: 0xFF3B82F6,
          ),
          'Operating Systems': TimetableSubjectMeta(
            nickname: 'OS',
            colorValue: 0xFF10B981,
          ),
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TimetableDayTimeline(
              timetable: timetable,
              dayKey: 'Mon',
              isToday: true,
              nowOverride: DateTime(2026, 12, 14, 9, 50),
            ),
          ),
        ),
      );

      expect(find.text('NOW · DM · 30m left'), findsOneWidget);
      expect(find.text('9:50a'), findsOneWidget);
      expect(find.text('9:30a'), findsOneWidget);
      expect(find.text('10:20a'), findsOneWidget);
      expect(find.text('11:10a'), findsOneWidget);
      expect(find.text('11a'), findsNothing);
      expect(find.text('DM'), findsOneWidget);
      expect(find.text('OS'), findsOneWidget);

      await tester.tap(find.text('OS'));
      await tester.pumpAndSettle();

      expect(find.text('Operating Systems'), findsOneWidget);
      expect(find.text('Monday'), findsOneWidget);
      expect(find.text('10:20 AM – 11:10 AM  ·  50m'), findsOneWidget);
      expect(find.text('Nickname'), findsNothing);
    });

    testWidgets('TimetableWeekGrid renders nicknames and opens detail sheet on tap', (
      tester,
    ) async {
      const timetable = UserTimetable(
        periods: [
          TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
        ],
        week: [
          TimetableDay(day: 'Mon', slots: ['Database Management Systems']),
          TimetableDay(day: 'Tue', slots: ['']),
          TimetableDay(day: 'Wed', slots: ['']),
          TimetableDay(day: 'Thu', slots: ['']),
          TimetableDay(day: 'Fri', slots: ['']),
          TimetableDay(day: 'Sat', slots: ['']),
        ],
        subjectMeta: {
          'Database Management Systems': TimetableSubjectMeta(
            nickname: 'DBMS',
            colorValue: 0xFF3B82F6,
          ),
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: TimetableWeekGrid(
                timetable: timetable,
                nowOverride: DateTime(2026, 12, 14, 9, 45),
              ),
            ),
          ),
        ),
      );

      expect(find.text('DBMS'), findsOneWidget);
      await tester.tap(find.text('DBMS'));
      await tester.pumpAndSettle();

      expect(find.text('Database Management Systems'), findsOneWidget);
      expect(find.text('Monday'), findsOneWidget);
      expect(find.textContaining('9:30 AM – 10:20 AM'), findsOneWidget);
      expect(find.text('Nickname'), findsNothing);
    });
  });

  group('CustomTimetableScreen builder', () {
    testWidgets('auto-advances when tapping subject chips and adds periods inline', (
      tester,
    ) async {
      const initial = UserTimetable(
        periods: [
          TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
          TimetablePeriod(period: 2, start: '10:20 AM', end: '11:10 AM'),
        ],
        week: [
          TimetableDay(day: 'Mon', slots: ['', '']),
          TimetableDay(day: 'Tue', slots: ['', '']),
          TimetableDay(day: 'Wed', slots: ['', '']),
          TimetableDay(day: 'Thu', slots: ['', '']),
          TimetableDay(day: 'Fri', slots: ['', '']),
          TimetableDay(day: 'Sat', slots: ['', '']),
        ],
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: CustomTimetableScreen(
            initialTimetable: initial,
            initialAttendanceSubjectsOverride: [
              'Compiler Design',
              'Machine Learning',
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Mon · P1'), findsOneWidget);
      await tester.tap(find.text('Compiler Design'));
      await tester.pumpAndSettle();

      // Auto-advanced to P2
      expect(find.text('Mon · P2'), findsOneWidget);
      await tester.tap(find.text('Machine Learning'));
      await tester.pumpAndSettle();

      expect(find.text('2/2 filled'), findsOneWidget);

      await tester.tap(find.text('Add Period'));
      await tester.pumpAndSettle();
      expect(find.text('2/3 filled'), findsOneWidget);
    });

    testWidgets('renders without overflow on narrow 320px screen', (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;

      const initial = UserTimetable(
        periods: [
          TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
        ],
        week: [
          TimetableDay(day: 'Mon', slots: ['Discrete Mathematics']),
          TimetableDay(day: 'Tue', slots: ['']),
          TimetableDay(day: 'Wed', slots: ['']),
          TimetableDay(day: 'Thu', slots: ['']),
          TimetableDay(day: 'Fri', slots: ['']),
          TimetableDay(day: 'Sat', slots: ['']),
        ],
        subjectMeta: {
          'Discrete Mathematics': TimetableSubjectMeta(
            nickname: 'DM',
            colorValue: 0xFF3B82F6,
          ),
        },
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: CustomTimetableScreen(
            initialTimetable: initial,
            initialAttendanceSubjectsOverride: ['Discrete Mathematics'],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('DM'), findsAtLeastNWidgets(1));
    });

    testWidgets('fork mode renders fork header and preserves forked subjects', (
      tester,
    ) async {
      const forked = UserTimetable(
        title: 'ECE 2-A',
        forkedFromId: 'pub_2',
        forkedFromTitle: 'ECE 2-A',
        forkedFromAuthor: 'Sam',
        periods: [
          TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
        ],
        week: [
          TimetableDay(day: 'Mon', slots: ['Signals & Systems']),
          TimetableDay(day: 'Tue', slots: ['']),
          TimetableDay(day: 'Wed', slots: ['']),
          TimetableDay(day: 'Thu', slots: ['']),
          TimetableDay(day: 'Fri', slots: ['']),
          TimetableDay(day: 'Sat', slots: ['']),
        ],
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: CustomTimetableScreen(
            initialTimetable: forked,
            initialAttendanceSubjectsOverride: ['Digital Logic'],
            isFork: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ECE 2-A'), findsOneWidget);
      expect(find.text('Signals & Systems'), findsAtLeastNWidgets(1));
      expect(find.text('Digital Logic'), findsOneWidget);
    });
  });

  group('Google Icons & AI Timetable Prompt/Parser', () {
    test('normalizeGoogleIconId normalizes arbitrary Google icon names', () {
      expect(
        normalizeGoogleIconId('biotech'),
        'material-symbols:biotech-rounded',
      );
      expect(
        normalizeGoogleIconId('electrical_services'),
        'material-symbols:electrical-services-rounded',
      );
      expect(
        normalizeGoogleIconId('material-symbols:hub-rounded'),
        'material-symbols:hub-rounded',
      );
      expect(normalizeGoogleIconId('   '), isNull);
    });

    test('buildPrompt includes enrolled courses, Batch 1/2 ask rule, exact times, and Google icons', () {
      final prompt = TimetableAiService.buildPrompt(
        attendanceSubjects: ['Operating Systems', 'Discrete Mathematics'],
      );
      expect(prompt, contains('Operating Systems'));
      expect(prompt, contains('Discrete Mathematics'));
      expect(prompt, contains('Batch 1'));
      expect(prompt, contains('Batch 2'));
      expect(prompt, contains('MERGE SAME PERIODS'));
      expect(prompt, contains('mergeSamePeriods'));
      expect(prompt, contains('12:00 PM'));
      expect(prompt, contains('11:59 AM'));
      expect(prompt, contains('Google Material Symbols'));
    });

    test('parseAiOutput parses fenced JSON, colors, nicknames, icons, and links attendance', () {
      const aiResponse = '''
Here is your timetable:
```json
{
  "title": "CSE 3-B",
  "mergeSamePeriods": false,
  "periods": [
    {"period": 1, "start": "09:30 AM", "end": "10:20 AM"},
    {"period": 2, "start": "12:00 PM", "end": "01:00 PM"},
    {"period": 3, "start": "01:00", "end": "01:50"}
  ],
  "week": [
    {"day": "Monday", "slots": ["DM", "", "Operating Systems"]}
  ],
  "subjects": {
    "DM": {
      "nickname": "DM",
      "color": "#3B82F6",
      "icon": "calculate"
    },
    "Operating Systems": {
      "nickname": "OS",
      "color": "#10B981",
      "icon": "memory"
    }
  }
}
```
''';

      final parsed = TimetableAiService.parseAiOutput(
        aiResponse,
        attendanceSubjects: ['Discrete Mathematics', 'Operating Systems'],
      );

      expect(parsed.title, 'CSE 3-B');
      expect(parsed.mergeSamePeriods, isFalse);
      expect(parsed.periods.length, 3);
      expect(parsed.periods[2].start, '01:00 PM');
      expect(parsed.periods[2].end, '01:50 PM');
      expect(
        parsed.googleIconIdForAttendanceSubject('Operating Systems'),
        'material-symbols:memory-rounded',
      );
      expect(
        parsed.googleIconIdForAttendanceSubject('Discrete Mathematics'),
        'material-symbols:calculate-rounded',
      );
      expect(
        parsed.matchesAttendanceSubject('Discrete Mathematics', 'DM'),
        isTrue,
      );
      expect(parsed.colorForSubject('DM').toARGB32(), 0xFF3B82F6);
    });

    testWidgets('showAiTimetableImportSheet returns parsed timetable for review before saving', (
      tester,
    ) async {
      UserTimetable? imported;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    imported = await showAiTimetableImportSheet(
                      context,
                      attendanceSubjects: const ['Compiler Design'],
                    );
                  },
                  child: const Text('Open AI'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open AI'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        '{"periods":[{"period":1,"start":"09:30 AM","end":"10:20 AM"}],"week":[{"day":"Mon","slots":["Compiler Design"]}],"subjects":{"Compiler Design":{"nickname":"CD","color":"#8B5CF6","icon":"terminal"}}}',
      );
      await tester.tap(find.text('Import & Edit'));
      await tester.pumpAndSettle();

      expect(imported, isNotNull);
      expect(imported!.displaySubjectName('Compiler Design'), 'CD');
      expect(
        imported!.googleIconIdForSubject('Compiler Design'),
        'material-symbols:terminal-rounded',
      );
    });

    testWidgets('TimetableUiColors follows app ColorScheme while TimetableScreen empty state avoids clipping', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      const customBg = Color(0xFF101820);
      const customSurface = Color(0xFF182430);
      const customPrimary = Color(0xFF34D399);
      const customOnPrimary = Color(0xFF06281E);

      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      TimetableUiColors? capturedColors;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.dark,
            scaffoldBackgroundColor: customBg,
            colorScheme: const ColorScheme.dark(
              surface: customBg,
              surfaceContainerLow: customSurface,
              primary: customPrimary,
              onPrimary: customOnPrimary,
            ),
          ),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 568),
              textScaler: TextScaler.linear(1.35),
            ),
            child: Builder(
              builder: (context) {
                capturedColors = TimetableUiColors.of(context);
                return const TimetableScreen();
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(capturedColors, isNotNull);
      expect(capturedColors!.bg, customBg);
      expect(capturedColors!.surface, customSurface);
      expect(capturedColors!.accent, customPrimary);
      expect(capturedColors!.onAccent, customOnPrimary);

      expect(find.text('No Timetable Yet'), findsOneWidget);
      expect(find.text('Create Timetable'), findsOneWidget);
      expect(find.text('Import with AI'), findsOneWidget);
      expect(find.text('Browse Public'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('CustomTimetableScreen editingPublicId mode preserves active local timetable and renders Update Public + delete', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      const activeLocal = UserTimetable(
        title: 'My Current Local Schedule',
        periods: [
          TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
        ],
        week: [
          TimetableDay(day: 'Mon', slots: ['Keep Local Subject']),
        ],
      );
      await UserTimetableService.saveLocalTimetable(activeLocal);

      const oldPublished = UserTimetable(
        title: 'Old Semester Sec B',
        publicId: 'pub_old_1',
        isPublic: true,
        periods: [
          TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
        ],
        week: [
          TimetableDay(day: 'Mon', slots: ['Old Course']),
        ],
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: CustomTimetableScreen(
            initialTimetable: oldPublished,
            initialAttendanceSubjectsOverride: ['Old Course'],
            editingPublicId: 'pub_old_1',
            editingPublicTitle: 'Old Semester Sec B',
            editingPublicSectionTag: 'CSE-B',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Old Semester Sec B'), findsOneWidget);
      expect(find.text('Update Public'), findsOneWidget);
      expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);

      // Modifying a slot while editing an earlier published timetable must not
      // overwrite the user's own active local timetable via auto-save.
      await tester.tap(find.text('Old Course').last);
      await tester.pumpAndSettle();

      final cachedAfterEdit = await UserTimetableService.getCachedTimetable();
      expect(cachedAfterEdit?.title, 'My Current Local Schedule');
      expect(cachedAfterEdit?.week.first.slots.first, 'Keep Local Subject');
    });

    testWidgets('mergeSamePeriods combines consecutive periods across short breaks in timeline & builder, and separates when off', (
      tester,
    ) async {
      const mergedTimetable = UserTimetable(
        mergeSamePeriods: true,
        periods: [
          TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
          TimetablePeriod(period: 2, start: '10:35 AM', end: '11:25 AM'),
        ],
        week: [
          TimetableDay(day: 'Mon', slots: ['DBMS Lab', 'DBMS  Lab']),
        ],
      );

      final mergedBlocks = buildDayTimelineBlocks(
        mergedTimetable,
        'Mon',
        mergeConsecutive: mergedTimetable.mergeSamePeriods,
      );
      expect(mergedBlocks.length, 1);
      expect(mergedBlocks.first.periodTag, 'P1–2');
      expect(mergedBlocks.first.startMinutes, 9 * 60 + 30);
      expect(mergedBlocks.first.endMinutes, 11 * 60 + 25);

      final separateBlocks = buildDayTimelineBlocks(
        mergedTimetable.copyWith(mergeSamePeriods: false),
        'Mon',
        mergeConsecutive: false,
      );
      expect(separateBlocks.length, 2);

      await tester.pumpWidget(
        const MaterialApp(
          home: CustomTimetableScreen(
            initialTimetable: mergedTimetable,
            initialAttendanceSubjectsOverride: ['DBMS Lab'],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Combined card shows P1–2 and "2 periods merged" immediately in review/edit.
      expect(find.text('P1–2'), findsOneWidget);
      expect(find.text('2 periods merged'), findsOneWidget);

      // Tapping "Merge same" splits P1 and P2 back into separate editable cards.
      await tester.tap(find.text('Merge same'));
      await tester.pumpAndSettle();
      expect(find.text('P1'), findsOneWidget);
      expect(find.text('P2'), findsOneWidget);
      expect(find.text('2 periods merged'), findsNothing);
    });

    testWidgets('TimetableDayTimeline renders break gap pill and precise times on compact cards', (
      tester,
    ) async {
      const timetable = UserTimetable(
        periods: [
          TimetablePeriod(period: 1, start: '09:30 AM', end: '09:50 AM'),
          TimetablePeriod(period: 2, start: '10:20 AM', end: '11:10 AM'),
        ],
        week: [
          TimetableDay(day: 'Mon', slots: ['Short Seminar', 'DBMS']),
        ],
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: TimetableDayTimeline(
              timetable: timetable,
              dayKey: 'Mon',
              isToday: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('9:30a'), findsOneWidget);
      expect(find.text('9:50a'), findsOneWidget);
      expect(find.text('10:20a'), findsOneWidget);
      expect(find.text('11:10a'), findsOneWidget);
      expect(find.text('9:30a – 9:50a'), findsOneWidget);
      expect(find.text('9:50a – 10:20a · 30m free'), findsOneWidget);
    });

    testWidgets('unconfirmed legacy timetable is not auto-selected and lets user choose or create', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      const legacy = UserTimetable(
        title: 'Legacy Portal Schedule',
        periods: [
          TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
        ],
        week: [
          TimetableDay(day: 'Mon', slots: ['Discrete Mathematics']),
        ],
        userConfirmed: false,
      );
      await UserTimetableService.saveLocalTimetable(legacy);

      final resolved = await UserTimetableService.resolveInitialState();
      expect(resolved.active, isNull);
      expect(resolved.saved.length, 1);
      expect(resolved.saved.first.displayTitle, 'Legacy Portal Schedule');

      await tester.pumpWidget(const MaterialApp(home: TimetableScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Choose Your Timetable'), findsOneWidget);
      expect(find.text('Create Timetable'), findsOneWidget);
      expect(find.text('Legacy Portal Schedule'), findsOneWidget);
      expect(find.text('Use'), findsOneWidget);

      await tester.ensureVisible(find.text('Use'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use'));
      await tester.pumpAndSettle();

      expect(find.text('Legacy Portal Schedule'), findsOneWidget);
      expect(find.text('New'), findsOneWidget);
      await tester.tap(find.text('Mon'));
      await tester.pumpAndSettle();
      expect(find.text('Discrete Mathematics'), findsOneWidget);
    });

    testWidgets('CustomTimetableScreen createNew starts blank and does not auto-save without tapping Save', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      const existing = UserTimetable(
        title: 'Confirmed Active',
        userConfirmed: true,
        periods: [
          TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
        ],
        week: [
          TimetableDay(day: 'Mon', slots: ['Operating Systems']),
        ],
      );
      await UserTimetableService.saveTimetable(existing);

      await tester.pumpWidget(
        const MaterialApp(
          home: CustomTimetableScreen(
            createNew: true,
            initialAttendanceSubjectsOverride: ['Compiler Design'],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('0/8 filled'), findsOneWidget);
      await tester.tap(find.text('Compiler Design'));
      await tester.pumpAndSettle();
      expect(find.text('1/8 filled'), findsOneWidget);

      // Active confirmed timetable remains intact until user explicitly saves.
      final activeAfterDraftTap = await UserTimetableService.getCachedTimetable();
      expect(activeAfterDraftTap?.title, 'Confirmed Active');
      expect(activeAfterDraftTap?.week.first.slots.first, 'Operating Systems');
    });

    test('adoptPublicTimetable updates local cache, saved list, and revision immediately', () async {
      SharedPreferences.setMockInitialValues({});
      final revBefore = UserTimetableService.timetableRevision.value;

      final pub = PublicTimetable(
        id: 'pub_fast_1',
        title: 'CSE 3-A Official',
        authorUid: 'author_9',
        authorName: 'Aarav',
        updatedAt: DateTime(2026, 12, 20),
        timetable: const UserTimetable(
          title: 'CSE 3-A Official',
          publicId: 'pub_fast_1',
          isPublic: true,
          periods: [
            TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
          ],
          week: [
            TimetableDay(day: 'Mon', slots: ['Computer Networks']),
          ],
        ),
      );

      final adopted = await UserTimetableService.adoptPublicTimetable(pub);
      expect(adopted.title, 'CSE 3-A Official');
      expect(adopted.isPublic, isFalse);
      expect(adopted.publicId, isNull);
      expect(adopted.forkedFromId, 'pub_fast_1');
      expect(adopted.userConfirmed, isTrue);

      final cached = await UserTimetableService.getCachedTimetable();
      expect(cached?.title, 'CSE 3-A Official');
      expect(cached?.week.first.slots.first, 'Computer Networks');

      final saved = await UserTimetableService.getSavedTimetables();
      expect(saved.any((e) => e.id == adopted.localId), isTrue);
      expect(UserTimetableService.timetableRevision.value, greaterThan(revBefore));
    });

    testWidgets('TimetableScreen options sheet no longer includes timetable notification settings', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(const MaterialApp(home: TimetableScreen()));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();

      expect(find.text('Daily Reminder'), findsNothing);
      expect(find.text('Reminder Time'), findsNothing);
      expect(find.text('Choose / Switch Timetable'), findsOneWidget);
    });
  });
}

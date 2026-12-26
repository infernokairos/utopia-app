import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:utopia_app/widgets/dynamic_home_greeting.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('HomeGreetingComposer', () {
    test('extracts and capitalizes clean first name', () {
      expect(HomeGreetingComposer.extractFirstName('john moses'), 'John');
      expect(HomeGreetingComposer.extractFirstName('  Alex  '), 'Alex');
      expect(HomeGreetingComposer.extractFirstName('   '), '');
      expect(HomeGreetingComposer.extractFirstName(null), '');
    });

    test('formats date eyebrow cleanly', () {
      expect(
        HomeGreetingComposer.formatDateLabel(DateTime(2026, 12, 24, 19, 25)),
        'Thu, Dec 24',
      );
      expect(
        HomeGreetingComposer.formatDateLabel(DateTime(2026, 1, 5, 9, 0)),
        'Mon, Jan 5',
      );
    });

    test('generates varied greetings without repeating recent IDs', () {
      final seenIds = <String>[];
      final rng = math.Random(42);
      final sampleNow = DateTime(2026, 12, 24, 19, 25);

      for (int i = 0; i < 6; i++) {
        final result = HomeGreetingComposer.generate(
          now: sampleNow,
          rawName: 'John Moses',
          recentIds: seenIds,
          random: rng,
        );
        expect(seenIds.contains(result.id), isFalse);
        expect(result.plainText, contains('John'));
        expect(result.plainText, isNot(contains('{name}')));
        expect(result.plainText, isNot(contains('{weekday}')));
        seenIds.add(result.id);
      }

      expect(seenIds.toSet().length, 6);
    });

    test('handles missing user name cleanly with no dangling commas', () {
      for (final hour in [6, 9, 12, 15, 19, 23]) {
        final result = HomeGreetingComposer.generate(
          now: DateTime(2026, 12, 24, hour, 0),
          rawName: '',
          random: math.Random(hour),
        );
        expect(result.name, isEmpty);
        expect(result.plainText, isNot(contains('{name}')));
        expect(result.plainText, isNot(contains('{weekday}')));
        expect(result.plainText.trim(), isNotEmpty);
      }
    });

    test('includes attendance-aware variants when connected', () {
      final seen = <String>{};
      final now = DateTime(2026, 12, 24, 10, 0);
      for (int seed = 0; seed < 80; seed++) {
        final result = HomeGreetingComposer.generate(
          now: now,
          rawName: 'John',
          isAttendanceConnected: true,
          attendancePct: 86.0,
          attendanceTarget: 0.75,
          random: math.Random(seed),
        );
        seen.add(result.id);
      }
      expect(seen.any((id) => id.startsWith('att_')), isTrue);
    });

    test('never shows golden hour or classes-today nags at 9 PM', () {
      final ninePm = DateTime(2026, 12, 24, 21, 0);
      final eightPm = DateTime(2026, 12, 24, 20, 59);
      for (final dt in [eightPm, ninePm]) {
        for (int seed = 0; seed < 80; seed++) {
          final result = HomeGreetingComposer.generate(
            now: dt,
            rawName: 'John',
            isAttendanceConnected: true,
            attendancePct: 62.0,
            attendanceTarget: 0.75,
            random: math.Random(seed),
          );
          expect(result.plainText.toLowerCase(), isNot(contains('golden hour')));
          expect(result.plainText.toLowerCase(), isNot(contains('classes today')));
        }
      }
    });

    test('only shows classes-today watch line during weekday daytime', () {
      final weekdayMorning = DateTime(2026, 12, 24, 10, 0); // Thursday 10 AM
      final saturdayMorning = DateTime(2026, 12, 26, 10, 0); // Saturday 10 AM

      final weekdayIds = <String>{};
      final weekendIds = <String>{};
      for (int seed = 0; seed < 100; seed++) {
        weekdayIds.add(
          HomeGreetingComposer.generate(
            now: weekdayMorning,
            rawName: 'John',
            isAttendanceConnected: true,
            attendancePct: 62.0,
            attendanceTarget: 0.75,
            random: math.Random(seed),
          ).id,
        );
        weekendIds.add(
          HomeGreetingComposer.generate(
            now: saturdayMorning,
            rawName: 'John',
            isAttendanceConnected: true,
            attendancePct: 62.0,
            attendanceTarget: 0.75,
            random: math.Random(seed),
          ).id,
        );
      }

      expect(weekdayIds.contains('att_watch'), isTrue);
      expect(weekendIds.contains('att_watch'), isFalse);
    });
  });

  group('DynamicHomeGreeting widget', () {
    testWidgets('renders date label, highlighted name, and cycles on tap', (
      tester,
    ) async {
      final first = HomeGreetingComposer.generate(
        now: DateTime(2026, 12, 24, 19, 25),
        rawName: 'John',
        random: math.Random(1),
      );
      var current = first;
      var tapCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return DynamicHomeGreeting(
                  data: current,
                  onTap: () {
                    tapCount++;
                    setState(() {
                      current = HomeGreetingComposer.generate(
                        now: DateTime(2026, 12, 24, 19, 25),
                        rawName: 'John',
                        recentIds: [current.id],
                        random: math.Random(2),
                      );
                    });
                  },
                );
              },
            ),
          ),
        ),
      );

      expect(find.text('Thu, Dec 24'), findsOneWidget);
      expect(find.textContaining('John', findRichText: true), findsOneWidget);

      await tester.tap(find.byType(DynamicHomeGreeting));
      await tester.pumpAndSettle();

      expect(tapCount, 1);
      expect(current.id, isNot(first.id));
      expect(find.textContaining('John', findRichText: true), findsOneWidget);
    });
  });
}

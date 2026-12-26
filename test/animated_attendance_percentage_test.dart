import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/widgets/animated_attendance_percentage.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AttendanceIncreasePrefs.transitionNotifier.value =
        AttendanceIncreaseTransition.odometerRoll;
  });

  test('persists and loads selected transition preference', () async {
    await AttendanceIncreasePrefs.setTransition(
      AttendanceIncreaseTransition.blurBloom,
    );
    expect(
      AttendanceIncreasePrefs.transitionNotifier.value,
      AttendanceIncreaseTransition.blurBloom,
    );

    AttendanceIncreasePrefs.transitionNotifier.value =
        AttendanceIncreaseTransition.odometerRoll;
    await AttendanceIncreasePrefs.load(force: true);
    expect(
      AttendanceIncreasePrefs.transitionNotifier.value,
      AttendanceIncreaseTransition.blurBloom,
    );
  });

  testWidgets('all 5 transitions animate an increase and settle accurately', (
    tester,
  ) async {
    expect(AttendanceIncreaseTransition.values.length, 5);

    for (final transition in AttendanceIncreaseTransition.values) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AnimatedAttendancePercentage(
                value: 76.8,
                previousValue: 74.2,
                transitionOverride: transition,
                style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ),
      );

      // Initial frame starts at previous value
      await tester.pump();
      // Mid-animation frame exercises active transition rendering
      await tester.pump(const Duration(milliseconds: 550));
      expect(tester.takeException(), isNull);

      // Settle at target percentage
      await tester.pump(const Duration(milliseconds: 1600));
      expect(find.text('76.8%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('animates when value increases via didUpdateWidget and snaps on decrease', (
    tester,
  ) async {
    double pct = 75.0;
    late StateSetter outerSetState;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              outerSetState = setState;
              return AnimatedAttendancePercentage(
                value: pct,
                transitionOverride: AttendanceIncreaseTransition.velvetCount,
                style: const TextStyle(fontSize: 32),
              );
            },
          ),
        ),
      ),
    );

    expect(find.text('75.0%'), findsOneWidget);

    // Increase -> animates slowly
    outerSetState(() => pct = 78.4);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('78.4%'), findsNothing);

    await tester.pump(const Duration(milliseconds: 1750));
    expect(find.text('78.4%'), findsOneWidget);

    // Decrease -> snaps immediately without increase animation
    outerSetState(() => pct = 76.0);
    await tester.pump();
    expect(find.text('76.0%'), findsOneWidget);
  });

  testWidgets('preview testing sheet shows all 5 transitions and updates selection', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAttendanceAnimationStyleSheet(
                context,
                sampleCurrentPercentage: 84.2,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Attendance % animation'), findsOneWidget);
    expect(find.text('1 · Odometer Drum'), findsOneWidget);
    expect(find.text('2 · Velvet Glide'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('5 · Elastic Precision'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('5 · Elastic Precision'), findsOneWidget);

    await tester.tap(find.text('5 · Elastic Precision'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(
      AttendanceIncreasePrefs.transitionNotifier.value,
      AttendanceIncreaseTransition.springPop,
    );

    // Close sheet cleanly to cancel periodic loop timer
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'showAttendanceAnimationStyleSheet anchors flush to bottom under edge-to-edge padding',
    (tester) async {
      tester.view.physicalSize = const Size(400, 820);
      tester.view.devicePixelRatio = 1.0;
      tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
      tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewPadding();
        tester.view.resetPadding();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAttendanceAnimationStyleSheet(
                  context,
                  sampleCurrentPercentage: 84.2,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final sheetFinder = find.ancestor(
        of: find.text('Attendance % animation'),
        matching: find.byType(Material),
      ).first;
      final sheetRect = tester.getRect(sheetFinder);
      expect(sheetRect.bottom, closeTo(820.0, 0.5));
      expect(sheetRect.top, greaterThanOrEqualTo(44.0));

      // Close sheet cleanly to cancel periodic loop timer
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
    },
  );
}

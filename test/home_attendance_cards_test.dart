import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/widgets/home_attendance_cards.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    HomeAttendancePrefs.variantNotifier.value = HomeAttendanceVariant.gyroShip;
    HomeAttendancePrefs.colorByPercentageNotifier.value = true;
  });

  final sampleSnapshot = HomeAttendanceSnapshot(
    hasSelectedUniversity: true,
    isConnected: true,
    overallPercentage: 84.2,
    totalAttended: 155,
    totalClasses: 184,
    targetRatio: 0.75,
    lastFetched: DateTime(2026, 12, 15, 9, 30),
  );

  test('preloads custom style and cached snapshot from SharedPreferences', () async {
    SharedPreferences.setMockInitialValues({
      HomeAttendancePrefs.variantKey: HomeAttendanceVariant.gyroShip.storageKey,
      'attendance_target': 0.75,
      'attendance_cache_local_24A91A0501':
          '{"rollNumber":"24A91A0501","college":"aus","cachedAt":"2026-12-15T09:00:00.000","data":{"overallPercentage":84.2,"totalAttended":155,"totalClasses":184}}',
    });
    HomeAttendancePrefs.cachedSnapshot = null;

    await HomeAttendancePrefs.load(force: true);

    expect(
      HomeAttendancePrefs.variantNotifier.value,
      HomeAttendanceVariant.gyroShip,
    );
    expect(HomeAttendancePrefs.cachedSnapshot, isNotNull);
    expect(HomeAttendancePrefs.cachedSnapshot!.hasPercentage, isTrue);
    expect(HomeAttendancePrefs.cachedSnapshot!.overallPercentage, 84.2);
    expect(HomeAttendancePrefs.cachedSnapshot!.totalAttended, 155);
    expect(HomeAttendancePrefs.cachedSnapshot!.totalClasses, 184);
  });

  test('computes skip budget and recovery lines cleanly', () {
    expect(sampleSnapshot.missableClasses, 22);
    expect(sampleSnapshot.compactStatus, 'Can skip 22');
    expect(sampleSnapshot.budgetPhrase, 'Can skip 22 classes');

    const riskSnapshot = HomeAttendanceSnapshot(
      hasSelectedUniversity: true,
      isConnected: true,
      overallPercentage: 70.0,
      totalAttended: 70,
      totalClasses: 100,
      targetRatio: 0.75,
    );
    expect(riskSnapshot.classesNeeded, 20);
    expect(riskSnapshot.compactStatus, 'Attend next 20');
  });

  test('maps red, orange, yellow, green tiers and app theme fallback', () {
    final cs = ThemeData.dark(useMaterial3: true).colorScheme;

    expect(
      attendanceTierColor(cs, 62.0),
      const Color(0xFFF87171), // Red < 65
    );
    expect(
      attendanceTierColor(cs, 67.5),
      const Color(0xFFFB923C), // Orange 65–69.9
    );
    expect(
      attendanceTierColor(cs, 72.0),
      const Color(0xFFFACC15), // Yellow 70–74.9
    );
    expect(
      attendanceTierColor(cs, 84.2),
      const Color(0xFF34D399), // Green >= 75
    );
    expect(
      attendanceTierColor(cs, 62.0, colorByPercentage: false),
      cs.primary,
    );
  });

  testWidgets('switches cleanly across all 20 variants on desktop and mobile', (
    tester,
  ) async {
    expect(HomeAttendanceVariant.values.length, 20);

    for (final size in const [Size(1120, 720), Size(360, 760)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      var variant = HomeAttendanceVariant.editorialSplit;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: StatefulBuilder(
                builder: (context, setState) {
                  return HomeAttendanceCardHost(
                    variant: variant,
                    showSwitcher: true,
                    onVariantChanged: (next) => setState(() => variant = next),
                    snapshot: sampleSnapshot,
                    onTap: () {},
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 220));

      Future<void> selectTab(String label) async {
        final finder = find.text(label);
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'Rendered $label @ $size');
      }

      // 1 · Swiss [kept]
      expect(find.text('Can skip'), findsOneWidget);
      expect(find.text('22'), findsOneWidget);

      // 2 · Ink [kept]
      await selectTab('2 · Ink');
      expect(find.text('84.2%'), findsOneWidget);

      // 3 · Native [kept & restored to exact original text]
      await selectTab('3 · Native');
      expect(find.text('Synced 15 Dec'), findsOneWidget);
      expect(find.text('Can skip 22'), findsNothing);

      // 4 · Arc [kept, reduced text]
      await selectTab('4 · Arc');
      expect(find.text('Can skip 22'), findsOneWidget);
      expect(find.text('84.2%'), findsOneWidget);

      // 5 · Mist [kept]
      await selectTab('5 · Mist');
      expect(find.text('Can skip 22'), findsOneWidget);

      // 6 · Ledger [kept, reduced text]
      await selectTab('6 · Ledger');
      expect(find.text('155/184 · 22 skips'), findsOneWidget);

      // 7 · Groove [kept]
      await selectTab('7 · Groove');
      expect(find.text('Can skip 22 classes'), findsOneWidget);

      // 8 · Serif [kept]
      await selectTab('8 · Serif');
      expect(find.textContaining('Can skip 22'), findsOneWidget);

      // 9 · Ticks [kept]
      await selectTab('9 · Ticks');
      expect(find.text('Can skip 22 classes'), findsOneWidget);

      // 10 · Ring [new]
      await selectTab('10 · Ring');
      expect(find.text('Can skip 22'), findsOneWidget);

      // 11 · Caliper [new]
      await selectTab('11 · Caliper');
      expect(find.text('Can skip 22'), findsOneWidget);

      // 12 · Wash [new]
      await selectTab('12 · Wash');
      expect(find.text('84.2%'), findsOneWidget);

      // 13 · Dots [new]
      await selectTab('13 · Dots');
      expect(find.textContaining('Can skip 22'), findsOneWidget);

      // 14 · Folio [new]
      await selectTab('14 · Folio');
      expect(find.text('Can skip 22 classes'), findsOneWidget);

      // 15 · Ship [revived gyro wave & sailboat]
      await selectTab('15 · Ship');
      expect(find.text('Can skip 22'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 450));

      // 16 · Dunes [gyro desert dunes & caravan]
      await selectTab('16 · Dunes');
      expect(find.text('Can skip 22'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 250));

      // 17 · Orbit [parallax starfield & orbiting comet]
      await selectTab('17 · Orbit');
      expect(find.text('Can skip 22'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 250));

      // 18 · Aurora [northern lights & fireflies]
      await selectTab('18 · Aurora');
      expect(find.text('Can skip 22'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 250));

      // 19 · Skies [floating clouds & hot air balloon]
      await selectTab('19 · Skies');
      expect(find.text('Can skip 22'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 250));

      // 20 · Pond [rippling zen pond & swimming koi]
      await selectTab('20 · Pond');
      expect(find.text('Can skip 22'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 250));

      // Tap Pond to spawn extra pellet + ripple and pump multiple frames
      await tester.tap(find.text('Attendance'));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }

      expect(tester.takeException(), isNull);
    }
  });

  test('defaults to gyroShip and percentage colors', () async {
    SharedPreferences.setMockInitialValues({});
    await HomeAttendancePrefs.load(force: true);
    expect(HomeAttendancePrefs.variantNotifier.value, HomeAttendanceVariant.gyroShip);
    expect(HomeAttendancePrefs.colorByPercentageNotifier.value, isTrue);
  });

  testWidgets('Settings style sheet hides color toggle & selects from 20', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () => showAttendanceCardStyleSheet(
                  context,
                  previewSnapshot: sampleSnapshot,
                ),
                child: const Text('Open Picker'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Picker'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Attendance card style'), findsOneWidget);
    expect(find.text('20 styles · updates Home card live'), findsOneWidget);
    expect(find.text('Color by attendance %'), findsNothing);

    final listFinder = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(
      find.textContaining('6 · Ledger'),
      300,
      scrollable: listFinder,
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('155/184 · 22 skips'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      HomeAttendancePrefs.variantNotifier.value,
      HomeAttendanceVariant.cleanLedger,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arc handles enlarged OS text scaling without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: HomeAttendanceCardHost(
                variant: HomeAttendanceVariant.thinArc,
                snapshot: sampleSnapshot,
                onTap: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('84.2%'), findsOneWidget);
    expect(find.text('Can skip 22'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Serif handles enlarged OS text scaling on narrow width without clipping or overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: HomeAttendanceCardHost(
                variant: HomeAttendanceVariant.serifGlow,
                snapshot: sampleSnapshot,
                onTap: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Attendance'), findsOneWidget);
    expect(find.text('84.2%'), findsOneWidget);
    expect(find.textContaining('Can skip 22'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders unlinked Native state cleanly', (tester) async {
    const unlinked = HomeAttendanceSnapshot(
      hasSelectedUniversity: true,
      isConnected: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: HomeAttendanceCardHost(
              variant: HomeAttendanceVariant.utopiaNative,
              snapshot: unlinked,
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Connect portal'), findsOneWidget);
  });

  testWidgets(
    'showAttendanceCardStyleSheet anchors flush to bottom under edge-to-edge padding',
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
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showAttendanceCardStyleSheet(
                    context,
                    previewSnapshot: sampleSnapshot,
                  ),
                  child: const Text('Open Picker'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Picker'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final sheetFinder = find.ancestor(
        of: find.text('Attendance card style'),
        matching: find.byType(Material),
      ).first;
      final sheetRect = tester.getRect(sheetFinder);
      expect(sheetRect.bottom, closeTo(820.0, 0.5));
      expect(sheetRect.top, greaterThanOrEqualTo(44.0));

      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
    },
  );
}

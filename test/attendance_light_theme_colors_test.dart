import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:utopia_app/main.dart';
import 'package:utopia_app/screens/attendance_what_if_tab.dart';
import 'package:utopia_app/screens/total_attendance_screen.dart';
import 'package:utopia_app/theme/attendance_colors.dart';
import 'package:utopia_app/widgets/attendance_3d_chart.dart';
import 'package:utopia_app/widgets/dynamic_attendance_card.dart';
import 'package:utopia_app/widgets/home_attendance_cards.dart';

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  final lightThemes = [
    ...U.themesForBrightness(false),
    U.themeForKey('custom-light-4A66B8'), // Linen
    U.themeForKey('custom-light-2E7D70'), // Sage
    U.themeForKey('custom-light-8A5280'), // Petal
  ];

  test('AttendanceColors achieves WCAG AA contrast across all light themes', () {
    for (final theme in lightThemes) {
      final cs = theme.colorScheme;
      final cardBg = AttendanceColors.cardSurface(cs);
      final safe = AttendanceColors.safe(cs);
      final warn = AttendanceColors.warning(cs);
      final crit = AttendanceColors.critical(cs);

      // Clean luminous card surface in light mode.
      expect(
        cardBg.computeLuminance(),
        greaterThan(0.85),
        reason: '${theme.key} cardSurface should remain luminous',
      );

      // Semantic text/icon colors must stay legible on card surfaces and badges.
      for (final fg in [safe, warn, crit]) {
        expect(
          _contrastRatio(fg, cardBg),
          greaterThanOrEqualTo(4.3),
          reason: '${theme.key} contrast on cardSurface for $fg',
        );
        final badgeBg = AttendanceColors.badgeFill(cs, fg);
        expect(
          _contrastRatio(fg, badgeBg),
          greaterThanOrEqualTo(4.0),
          reason: '${theme.key} contrast on badgeFill for $fg',
        );
      }

      // Hero gradient stops in light mode are opaque and high-luminance.
      for (final accent in [safe, warn, crit, cs.primary]) {
        final stops = AttendanceColors.heroGradientColors(cs, accent);
        expect(stops.length, 2);
        for (final stop in stops) {
          expect((stop.a * 255).round(), 255);
          expect(stop.computeLuminance(), greaterThan(0.75));
        }
      }

      // 4-tier home card colors remain legible on light cards.
      for (final pct in [90.0, 72.0, 67.0, 52.0]) {
        final tier = AttendanceColors.tierColor(cs, pct, targetRatio: 0.75);
        expect(
          _contrastRatio(tier, cardBg),
          greaterThanOrEqualTo(4.2),
          reason: '${theme.key} tierColor contrast for $pct%',
        );
      }
    }
  });

  testWidgets('Attendance cards render cleanly across light themes', (
    tester,
  ) async {
    const sampleSnapshot = HomeAttendanceSnapshot(
      hasSelectedUniversity: true,
      isConnected: true,
      overallPercentage: 72.8,
      totalAttended: 75,
      totalClasses: 103,
      targetRatio: 0.75,
    );

    final sampleData = <String, dynamic>{
      'overallPercentage': 72.8,
      'totalAttended': 75,
      'totalClasses': 103,
      'studentName': 'Student',
      'subjects': [
        {
          'subject': 'Numerical Methods',
          'attendedClasses': 6,
          'totalClasses': 9,
          'percentage': 66.7,
        },
        {
          'subject': 'Dynamics Of Machinery',
          'attendedClasses': 12,
          'totalClasses': 12,
          'percentage': 100.0,
        },
      ],
    };

    for (final theme in [
      U.themeForKey('interceptor-default-light'),
      U.themeForKey('custom-light-4A66B8'),
      U.themeForKey('antique-white-light'),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, colorScheme: theme.colorScheme),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  HomeAttendanceCardHost(
                    variant: HomeAttendanceVariant.editorialSplit,
                    snapshot: sampleSnapshot,
                    onTap: () {},
                  ),
                  DynamicMotionAttendanceCard(
                    isConnected: true,
                    attendancePct: 72.8,
                    studentName: 'Student',
                  ),
                  Attendance3DChartCard(
                    subjects: (sampleData['subjects'] as List<dynamic>)
                        .cast<Map<String, dynamic>>(),
                    overallPercentage: 72.8,
                    totalAttended: 75,
                    totalClasses: 103,
                    targetPercentage: 75,
                    isColoredMode: true,
                  ),
                  SizedBox(
                    height: 500,
                    child: AttendanceWhatIfTab(
                      attendanceData: sampleData,
                      targetPercentage: 75,
                      isColoredMode: true,
                      isClassicUi: true,
                    ),
                  ),
                  SizedBox(
                    height: 500,
                    child: TotalAttendanceScreen(
                      attendanceData: sampleData,
                      credentials: const {
                        'rollNumber': '24A91A0501',
                        'password': 'pass',
                        'college': 'aus',
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
  });
}

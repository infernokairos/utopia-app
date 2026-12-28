import 'dart:async';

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
import 'package:utopia_app/utils/wave_haptics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const hapticsChannel = MethodChannel('utopia_app/haptics');
  const secureStorageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );

  final hapticsCalls = <String>[];
  final platformHapticTypes = <String>[];
  bool nativeHandlesSmoothSuccess = true;
  final secureStorageStore = <String, String>{};

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() {
    hapticsCalls.clear();
    platformHapticTypes.clear();
    nativeHandlesSmoothSuccess = true;
    secureStorageStore.clear();

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    messenger.setMockMethodCallHandler(hapticsChannel, (call) async {
      hapticsCalls.add(call.method);
      if (call.method == 'smoothSuccess') {
        return nativeHandlesSmoothSuccess;
      }
      return null;
    });

    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        platformHapticTypes.add((call.arguments ?? '').toString());
      }
      return null;
    });

    messenger.setMockMethodCallHandler(secureStorageChannel, (call) async {
      final args = (call.arguments as Map?)?.cast<dynamic, dynamic>() ?? {};
      final key = args['key']?.toString();
      switch (call.method) {
        case 'read':
          return key == null ? null : secureStorageStore[key];
        case 'write':
          if (key != null && args['value'] != null) {
            secureStorageStore[key] = args['value'].toString();
          }
          return null;
        case 'delete':
          if (key != null) secureStorageStore.remove(key);
          return null;
        case 'deleteAll':
          secureStorageStore.clear();
          return null;
        case 'readAll':
          return Map<String, String>.from(secureStorageStore);
      }
      return null;
    });
  });

  tearDown(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(hapticsChannel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(secureStorageChannel, null);

    AttendanceService.debugLiveFetcherOverride = null;
    AttendanceService.debugMarksFetcherOverride = null;
    AttendanceNetworkProbe.debugProbeOverride = null;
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

  Map<String, dynamic> sampleAttendanceResult({double pct = 84.0}) => {
    'overallPercentage': pct,
    'totalClasses': 50,
    'totalAttended': 42,
    'studentName': 'TEST STUDENT',
    'hasReport': true,
    'subjects': [
      {
        'subject': 'Operating Systems',
        'totalClasses': 25,
        'attendedClasses': 21,
        'percentage': 84.0,
      },
      {
        'subject': 'Algorithms',
        'totalClasses': 25,
        'attendedClasses': 21,
        'percentage': 84.0,
      },
    ],
  };

  group('WaveHaptics.smoothSuccess', () {
    test('uses native smoothSuccess channel on Android when handled', () async {
      nativeHandlesSmoothSuccess = true;

      await WaveHaptics.smoothSuccess();

      expect(hapticsCalls, ['smoothSuccess']);
      expect(platformHapticTypes, isEmpty);
    });

    test('falls back to HapticFeedback.lightImpact when native returns false', () async {
      nativeHandlesSmoothSuccess = false;

      await WaveHaptics.smoothSuccess();

      expect(hapticsCalls, ['smoothSuccess']);
      expect(platformHapticTypes, ['HapticFeedbackType.lightImpact']);
    });
  });

  group('Attendance fetch success haptic triggers', () {
    testWidgets(
      'triggers smoothSuccess after initial attendance fetch succeeds',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'attendance_ui_style': 'minimal',
        });

        final fetchGate = Completer<void>();
        AttendanceService.debugLiveFetcherOverride = (
          rollNumber,
          password, {
          required college,
          required fromDate,
          required toDate,
          required mode,
          onStatus,
        }) async {
          await fetchGate.future;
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
        await tester.pump(const Duration(milliseconds: 200));

        final fields = find.byType(TextField);
        await tester.enterText(fields.at(0), '24A91A0501');
        await tester.pump();
        await tester.enterText(fields.at(1), 'secret123');
        await tester.pump();

        await tester.tap(find.text('Connect AUS'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(hapticsCalls, isEmpty);

        fetchGate.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(hapticsCalls, ['smoothSuccess']);
      },
    );

    testWidgets(
      'does not trigger smoothSuccess when attendance fetch fails',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'attendance_ui_style': 'minimal',
        });
        AttendanceNetworkProbe.debugProbeOverride = (_) async =>
            const AttendanceNetworkDetails(
              connectionLabels: ['Wi-Fi'],
              isDeviceOffline: false,
              portalDnsResolved: true,
              portalResolvedIp: '1.2.3.4',
              generalInternetReachable: true,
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
          throw Exception('Invalid roll number or password');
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
        await tester.pump(const Duration(milliseconds: 200));

        final fields = find.byType(TextField);
        await tester.enterText(fields.at(0), '24A91A0501');
        await tester.pump();
        await tester.enterText(fields.at(1), 'wrongpwd');
        await tester.pump();

        await tester.tap(find.text('Connect AUS'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 4));

        expect(hapticsCalls, isEmpty);
      },
    );

    testWidgets(
      'TotalAttendanceScreen triggers smoothSuccess on live refresh only',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        AttendanceService.debugLiveFetcherOverride = (
          rollNumber,
          password, {
          required college,
          required fromDate,
          required toDate,
          required mode,
          onStatus,
        }) async => sampleAttendanceResult(pct: 86.0);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildTestTheme(),
            home: TotalAttendanceScreen(
              attendanceData: sampleAttendanceResult(pct: 84.0),
              credentials: const {
                'rollNumber': '24A91A0501',
                'password': 'secret',
                'college': 'aus',
              },
            ),
          ),
        );
        await tester.pump();

        expect(hapticsCalls, isEmpty);

        await tester.tap(find.byTooltip('Refresh'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(hapticsCalls, ['smoothSuccess']);
      },
    );

    testWidgets(
      'TotalAttendanceScreen does not trigger smoothSuccess on failure',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        AttendanceNetworkProbe.debugProbeOverride = (_) async =>
            const AttendanceNetworkDetails(
              connectionLabels: ['Wi-Fi'],
              isDeviceOffline: false,
              portalDnsResolved: true,
              portalResolvedIp: '1.2.3.4',
              generalInternetReachable: true,
            );
        AttendanceService.debugLiveFetcherOverride = (
          rollNumber,
          password, {
          required college,
          required fromDate,
          required toDate,
          required mode,
          onStatus,
        }) async => throw Exception('Portal unavailable');

        await tester.pumpWidget(
          MaterialApp(
            theme: buildTestTheme(),
            home: TotalAttendanceScreen(
              attendanceData: sampleAttendanceResult(pct: 84.0),
              credentials: const {
                'rollNumber': '24A91A0501',
                'password': 'secret',
                'college': 'aus',
              },
            ),
          ),
        );
        await tester.pump();

        await tester.tap(find.byTooltip('Refresh'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 4));

        expect(hapticsCalls, isEmpty);
      },
    );
  });
}

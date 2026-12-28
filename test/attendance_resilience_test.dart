import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:utopia_app/main.dart';
import 'package:utopia_app/models/university_model.dart';
import 'package:utopia_app/services/attendance_cache_service.dart';
import 'package:utopia_app/services/attendance_service.dart';
import 'package:utopia_app/services/email_service.dart';
import 'package:utopia_app/services/secure_storage_service.dart';
import 'package:utopia_app/widgets/attendance_failure_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureStorageChannel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, null);
    AttendanceNetworkProbe.debugProbeOverride = null;
    AttendanceDeviceProbe.debugProbeOverride = null;
    EmailService.debugHttpClientOverride = null;
    EmailService.debugIdTokenOverride = null;
    EmailService.debugMailLauncherOverride = null;
  });

  group('SecureStorageService fallback & timeout resilience', () {
    test(
      'falls back to SharedPreferences when secure storage throws',
      () async {
        SharedPreferences.setMockInitialValues({
          'attendance_roll': '24A91A0501',
          'attendance_pwd': 'secret',
          'college': 'aus',
        });

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(secureStorageChannel, (call) async {
          throw PlatformException(code: 'KEYSTORE_ERROR', message: 'AEAD failed');
        });

        final creds = await SecureStorageService.getCredentials();
        expect(creds, isNotNull);
        expect(creds!['rollNumber'], '24A91A0501');
        expect(creds['password'], 'secret');
        expect(creds['college'], 'aus');
        expect(SecureStorageService.lastReadUsedFallback, isTrue);
        expect(SecureStorageService.lastReadDiagnostic, contains('PlatformException'));
      },
    );

    test(
      'falls back to SharedPreferences when secure storage hangs past timeout',
      () async {
        SharedPreferences.setMockInitialValues({
          'attendance_roll': '24P31A0502',
          'attendance_pwd': 'pwd2',
          'college': 'acet',
        });

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(secureStorageChannel, (call) async {
          await Future<void>.delayed(const Duration(seconds: 5));
          return null;
        });

        final creds = await SecureStorageService.getCredentials();
        expect(creds, isNotNull);
        expect(creds!['rollNumber'], '24P31A0502');
        expect(creds['college'], 'acet');
        expect(SecureStorageService.lastReadUsedFallback, isTrue);
        expect(SecureStorageService.lastReadDiagnostic, 'secure_storage_timeout');
      },
    );
  });

  group('AttendanceCacheService corrupt cache recovery', () {
    test('clears corrupt local cache JSON and returns null instead of throwing',
        () async {
      SharedPreferences.setMockInitialValues({
        'attendance_cache_local_24A91A0599': '{not-valid-json',
      });

      final loaded = await AttendanceCacheService.load('24A91A0599');
      expect(loaded, isNull);
      expect(AttendanceCacheService.lastLoadNote, startsWith('local_error:'));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('attendance_cache_local_24A91A0599'), isNull);
    });

    test('normalizes mixed/non-map entries inside cached subjects safely',
        () async {
      SharedPreferences.setMockInitialValues({
        'attendance_cache_local_24A91A0588':
            '{"cachedAt":"2026-12-27T10:00:00.000","data":{"overallPercentage":81.0,"totalClasses":20,"totalAttended":16,"subjects":[null,"bad",{"subject":"Math","totalClasses":20,"attendedClasses":16,"percentage":80.0}]}}',
      });

      final loaded = await AttendanceCacheService.load('24A91A0588');
      expect(loaded, isNotNull);
      expect(AttendanceCacheService.lastLoadNote, 'local_hit');
      final subjects = loaded!.data['subjects'] as List<Map<String, dynamic>>;
      expect(subjects.length, 1);
      expect(subjects.first['subject'], 'Math');
    });
  });

  group('Campus matching for Aditya colleges', () {
    test('recognizes AUS, AEC, ACET, and Aditya names/ids', () {
      expect(U.isAdityaCollege('aus', 'AUS'), isTrue);
      expect(U.isAdityaCollege('aec', 'AEC'), isTrue);
      expect(U.isAdityaCollege('acet', 'ACET'), isTrue);
      expect(U.isAdityaCollege('custom_id', 'Aditya University'), isTrue);
      expect(U.isAdityaCollege('jntuk', 'JNTUK'), isFalse);

      expect(
        UniversityModel(id: 'aus', name: 'AUS', shortName: 'AUS').isAditya,
        isTrue,
      );
      expect(
        UniversityModel(id: 'aec', name: 'AEC', shortName: 'AEC').isAditya,
        isTrue,
      );
      expect(
        UniversityModel(id: 'other', name: 'Other', shortName: 'OTH').isAditya,
        isFalse,
      );
    });
  });

  group('Failure report diagnostics & sharing UI', () {
    test('enrichWithNetwork populates device diagnostics into copyable report',
        () async {
      AttendanceNetworkProbe.debugProbeOverride = (_) async =>
          const AttendanceNetworkDetails(
            connectionLabels: ['Wi-Fi'],
            isDeviceOffline: false,
            portalDnsResolved: true,
            portalResolvedIp: '1.2.3.4',
            generalInternetReachable: true,
          );
      AttendanceDeviceProbe.debugProbeOverride = () async =>
          const AttendanceDeviceDiagnostics(
            appVersion: '5.1.2+51',
            deviceModel: 'Xiaomi 2201117TI',
            osVersion: 'Android 13 (SDK 33)',
            abi: 'arm64-v8a',
            webViewSummary: 'com.google.android.webview 131.0.6778.200',
            webViewReady: true,
            storageNote: 'Prefs fallback used',
          );

      final base = AttendanceFailure(
        category: AttendanceErrorCategory.authFlowError,
        title: 'Security check took too long',
        summary: 'The portal security check did not finish in time.',
        suggestion: 'Try again.',
        failedStage: AttendanceFetchStage.solvingCaptcha,
        college: 'aus',
        portalHost: 'info.aec.edu.in',
        timestamp: DateTime(2026, 12, 27, 19, 0),
        stepDetail: 'WebView Turnstile token wait',
      );

      final enriched = await AttendanceFailureClassifier.enrichWithNetwork(
        base,
        cacheNote: 'local_miss_cloud_miss',
      );
      final report = enriched.toCopyableReport();

      expect(report, contains('App: 5.1.2+51'));
      expect(report, contains('Device: Xiaomi 2201117TI'));
      expect(report, contains('OS: Android 13 (SDK 33) [arm64-v8a]'));
      expect(
        report,
        contains('WebView: com.google.android.webview 131.0.6778.200 (ready=true)'),
      );
      expect(report, contains('Storage: Prefs fallback used'));
      expect(report, contains('Cache: local_miss_cloud_miss'));
      expect(report, contains('Portal DNS: Resolved (1.2.3.4)'));
    });

    testWidgets(
        'report dialog hides WHAT WE CHECKED box and sends mail via EmailService',
        (tester) async {
      String? postedBody;
      EmailService.debugIdTokenOverride = () async => 'fake_id_token';
      EmailService.debugHttpClientOverride = MockClient((request) async {
        postedBody = request.body;
        expect(request.headers['Authorization'], 'Bearer fake_id_token');
        return http.Response('{"ok":true}', 200);
      });

      final failure = AttendanceFailure(
        category: AttendanceErrorCategory.authFlowError,
        title: 'Security check took too long',
        summary: 'The portal check stalled.',
        suggestion: 'Tap Try again.',
        failedStage: AttendanceFetchStage.solvingCaptcha,
        college: 'aus',
        portalHost: 'info.aec.edu.in',
        timestamp: DateTime(2026, 12, 27, 19, 0),
        deviceDiagnostics: const AttendanceDeviceDiagnostics(
          deviceModel: 'Vivo V29',
          webViewSummary: 'com.google.android.webview 130.0',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAttendanceFailureReportDialog(
                  context,
                  failure: failure,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('WHAT WE CHECKED'), findsNothing);
      expect(find.text('Vivo V29'), findsNothing);
      expect(find.text('Copy'), findsNothing);
      expect(find.text('Send Report'), findsOneWidget);

      await tester.tap(find.text('Send Report'));
      await tester.pumpAndSettle();

      expect(find.text('Sent'), findsOneWidget);
      expect(postedBody, contains('send_support_email'));
      expect(postedBody, contains('Device: Vivo V29'));
      expect(postedBody, contains('WebView: com.google.android.webview 130.0'));
      expect(postedBody, contains('noreply@utopia.app'));
    });

    test('EmailService falls back to EmailJS and surfaces HTTP error details',
        () async {
      EmailService.debugIdTokenOverride = () async => null;
      EmailService.debugHttpClientOverride = MockClient((request) async {
        expect(request.url.host, 'api.emailjs.com');
        return http.Response(
          'Gmail_API: Invalid grant. Please reconnect your Gmail account',
          412,
        );
      });

      final result = await EmailService().sendIssueReportDetailed(
        userName: '',
        userEmail: 'anonymous',
        title: 'Support Test',
        description: 'Cannot open attendance',
        imageUrls: '',
      );

      expect(result.success, isFalse);
      expect(result.statusCode, 412);
      expect(
        result.errorMessage,
        contains('Gmail_API: Invalid grant'),
      );
    });
  });
}

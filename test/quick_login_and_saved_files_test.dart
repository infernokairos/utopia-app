import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:utopia_app/main.dart';
import 'package:utopia_app/models/academic_resource_model.dart';
import 'package:utopia_app/models/saved_file_model.dart';
import 'package:utopia_app/screens/academic_resource_detail_screen.dart';
import 'package:utopia_app/screens/academics_screen.dart';
import 'package:utopia_app/screens/login_screen.dart';
import 'package:utopia_app/screens/saved_files_screen.dart';
import 'package:utopia_app/services/device_download_service.dart';
import 'package:utopia_app/services/quick_auth_service.dart';
import 'package:utopia_app/widgets/academics_widgets.dart';

Widget _wrapTestApp(Widget child) {
  final cs = ColorScheme.fromSeed(
    seedColor: const Color(0xFFD0BCFF),
    brightness: Brightness.dark,
  );
  return MaterialApp(
    theme: ThemeData(useMaterial3: true, colorScheme: cs),
    home: child,
  );
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('QuickAuthService validation & normalization', () {
    test('normalizes @ prefix, whitespace, and casing', () {
      expect(QuickAuthService.normalizeUsername('  @John_Doe  '), 'john_doe');
      expect(QuickAuthService.normalizeUsername('Alice.25'), 'alice.25');
    });

    test('validates username rules strictly', () {
      expect(QuickAuthService.validateUsername('ab'), isNotNull);
      expect(QuickAuthService.validateUsername('_alice'), isNotNull);
      expect(QuickAuthService.validateUsername('alice.'), isNotNull);
      expect(QuickAuthService.validateUsername('al..ice'), isNotNull);
      expect(QuickAuthService.validateUsername('alice bob'), isNotNull);
      expect(QuickAuthService.validateUsername('john_42'), isNull);
      expect(QuickAuthService.validateUsername('cs.student-1'), isNull);
    });

    test('validates password length and whitespace', () {
      expect(QuickAuthService.validatePassword('123'), isNotNull);
      expect(QuickAuthService.validatePassword('    '), isNotNull);
      expect(QuickAuthService.validatePassword('utp9'), isNull);
    });

    test('generates readable 8-char password', () {
      final pw = QuickAuthService.generateReadablePassword();
      expect(pw.length, 8);
      expect(QuickAuthService.validatePassword(pw), isNull);
    });
  });

  group('DeviceDownloadService helpers', () {
    test('sanitizes unsafe path characters and infers mime types', () {
      expect(
        DeviceDownloadService.sanitizeFileName('lab/notes:v1?.pdf'),
        'lab_notes_v1_.pdf',
      );
      expect(
        DeviceDownloadService.inferMimeType('notes.pdf'),
        'application/pdf',
      );
      expect(
        DeviceDownloadService.inferMimeType('diagram.PNG'),
        'image/png',
      );
      expect(
        DeviceDownloadService.inferMimeType('archive.zip'),
        'application/zip',
      );
    });
  });

  group('LoginScreen Quick Login & Join flow', () {
    testWidgets('shows Quick Login below Google Login and submits Login', (tester) async {
      String? capturedUser;
      String? capturedPass;

      await tester.pumpWidget(
        _wrapTestApp(
          LoginScreen(
            supportsGoogleSignInOverride: true,
            enableAmbientAnimations: false,
            onQuickSignInOverride: (username, password) async {
              capturedUser = username;
              capturedPass = password;
            },
            onQuickJoinOverride: (username, password, name) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.text('Quick Login'), findsOneWidget);

      await tester.tap(find.text('Quick Login'));
      await tester.pumpAndSettle();

      expect(find.text('Quick login'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Username'),
        '@Lab_Student',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Password'),
        'pass1234',
      );

      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();

      expect(capturedUser, 'lab_student');
      expect(capturedPass, 'pass1234');
      expect(find.text('Quick login'), findsNothing);
    });

    testWidgets('switches to Join mode and creates account', (tester) async {
      String? joinedUser;
      String? joinedPass;
      String? joinedName;

      await tester.pumpWidget(
        _wrapTestApp(
          LoginScreen(
            supportsGoogleSignInOverride: true,
            enableAmbientAnimations: false,
            onQuickSignInOverride: (username, password) async {},
            onQuickJoinOverride: (username, password, displayName) async {
              joinedUser = username;
              joinedPass = password;
              joinedName = displayName;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Quick Login'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Join'));
      await tester.pumpAndSettle();

      expect(find.text('Join with username'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Your name (optional)'),
        'Surya',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Username'),
        'surya_cse',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Password'),
        'mycode99',
      );

      await tester.tap(find.text('Join & Sign in'));
      await tester.pumpAndSettle();

      expect(joinedUser, 'surya_cse');
      expect(joinedPass, 'mycode99');
      expect(joinedName, 'Surya');
    });
  });

  group('SavedFilesScreen UI', () {
    testWidgets('renders empty state and file/note list with search', (tester) async {
      await tester.pumpWidget(
        _wrapTestApp(
          const SavedFilesScreen(initialItemsOverride: []),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('saved files.'), findsOneWidget);
      expect(find.text('No saved files yet'), findsOneWidget);
      expect(find.text('Send first file'), findsOneWidget);

      final items = [
        SavedFileItem(
          id: '1',
          name: 'OS_Lab_Record.pdf',
          kind: 'file',
          fileUrl: 'https://example.com/os.pdf',
          fileExtension: 'pdf',
          sizeBytes: 1024 * 512,
          sourceDevice: 'Android',
          createdAt: DateTime.now(),
        ),
        SavedFileItem(
          id: '2',
          name: 'Lab IP Address',
          kind: 'note',
          textContent: 'http://192.168.1.10:8080',
          sourceDevice: 'Web',
          createdAt: DateTime.now(),
        ),
      ];

      await tester.pumpWidget(
        _wrapTestApp(
          SavedFilesScreen(initialItemsOverride: items),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('OS_Lab_Record.pdf'), findsOneWidget);
      expect(find.text('Lab IP Address'), findsOneWidget);
      expect(find.byIcon(Icons.download_rounded), findsOneWidget);
      expect(find.byIcon(Icons.copy_rounded), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Search saved files...'),
        'OS_Lab',
      );
      await tester.pumpAndSettle();

      expect(find.text('OS_Lab_Record.pdf'), findsOneWidget);
      expect(find.text('Lab IP Address'), findsNothing);
    });

    testWidgets('renders without overflow on narrow mobile (320px) and 1.3x text scale', (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;

      final items = [
        SavedFileItem(
          id: '1',
          name: 'Very_Long_Computer_Networks_Assignment_Unit_4_Final_v2.pdf',
          kind: 'file',
          fileUrl: 'https://example.com/cn.pdf',
          fileExtension: 'pdf',
          sizeBytes: 2400000,
          sourceDevice: 'Windows',
          createdAt: DateTime.now(),
        ),
      ];

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: _wrapTestApp(
            SavedFilesScreen(initialItemsOverride: items),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Send File'), findsOneWidget);
      expect(find.text('Note / Link'), findsOneWidget);
    });
  });

  group('Academics course folder back navigation', () {
    testWidgets('steps out of course folder before returning to Home tab', (tester) async {
      bool Function()? academicsBackHandler;
      bool switchedToHome = false;

      final resources = [
        AcademicResource(
          id: 'r1',
          universityId: 'aditya-university',
          branch: 'CSE',
          semester: 4,
          title: 'Deadlocks Notes',
          subject: 'Operating Systems',
          type: AcademicResourceType.text,
          uploaderUid: 'u1',
          uploaderName: 'Alice',
          createdAt: DateTime(2026, 12, 1),
          updatedAt: DateTime(2026, 12, 1),
        ),
        AcademicResource(
          id: 'r2',
          universityId: 'aditya-university',
          branch: 'CSE',
          semester: 4,
          title: 'Normalization Notes',
          subject: 'DBMS',
          type: AcademicResourceType.text,
          uploaderUid: 'u1',
          uploaderName: 'Alice',
          createdAt: DateTime(2026, 12, 1),
          updatedAt: DateTime(2026, 12, 1),
        ),
      ];

      await tester.pumpWidget(
        _wrapTestApp(
          PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) {
                if (academicsBackHandler?.call() ?? false) return;
                switchedToHome = true;
              }
            },
            child: AcademicsScreen(
              initialBranchOverride: 'CSE',
              initialSemesterOverride: 4,
              initialOfflineOverride: false,
              initialResourcesOverride: resources,
              onRegisterBackHandler: (h) => academicsBackHandler = h,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Enter Operating Systems course folder
      await tester.tap(find.text('Operating Systems'));
      await tester.pumpAndSettle();
      expect(find.text('Deadlocks Notes'), findsOneWidget);

      // Simulate system Back press inside course folder -> stays on Academics & exits folder
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(switchedToHome, isFalse);
      expect(find.text('Operating Systems'), findsOneWidget);
      expect(find.text('DBMS'), findsOneWidget);

      // Simulate system Back press at Academics root -> switches to Home
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(switchedToHome, isTrue);
    });
  });

  group('Academics UI refinements & styled names', () {
    test('sanitizeDisplayName preserves styled Unicode display names intact', () {
      expect(UtopiaApp.sanitizeDisplayName('john doe'), 'John Doe');
      expect(UtopiaApp.sanitizeDisplayName('𝓐𝓵𝓲𝓬𝓮 𝔎'), '𝓐𝓵𝓲𝓬𝓮 𝔎');
      expect(UtopiaApp.sanitizeDisplayName('𝒮𝒶𝓂✦'), '𝒮𝒶𝓂✦');
    });

    testWidgets('course cards hide pen button and resource long-press shows Change icon & Share', (tester) async {
      final linkResource = AcademicResource(
        id: 'link-1',
        universityId: 'aditya-university',
        branch: 'CSE',
        semester: 4,
        title: 'MIT OCW Notes',
        subject: 'Algorithms',
        type: AcademicResourceType.link,
        externalUrl: 'https://ocw.mit.edu',
        uploaderUid: 'u1',
        uploaderName: '𝓐𝓵𝓲𝓬𝓮',
        createdAt: DateTime(2026, 12, 1),
        updatedAt: DateTime(2026, 12, 1),
      );
      final otherCourseResource = AcademicResource(
        id: 'text-2',
        universityId: 'aditya-university',
        branch: 'CSE',
        semester: 4,
        title: 'SQL Basics',
        subject: 'Databases',
        type: AcademicResourceType.text,
        uploaderUid: 'u1',
        uploaderName: 'Alice',
        createdAt: DateTime(2026, 12, 1),
        updatedAt: DateTime(2026, 12, 1),
      );

      await tester.pumpWidget(
        _wrapTestApp(
          AcademicsScreen(
            initialBranchOverride: 'CSE',
            initialSemesterOverride: 4,
            initialOfflineOverride: false,
            initialResourcesOverride: [linkResource, otherCourseResource],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // No visible pen edit icon on course card
      expect(find.byType(AcademicCourseCard), findsNWidgets(2));
      expect(find.byIcon(Icons.edit_outlined), findsNothing);

      // Enter course folder and long-press the link card
      await tester.tap(find.text('Algorithms'));
      await tester.pumpAndSettle();
      expect(find.text('MIT OCW Notes'), findsOneWidget);

      await tester.longPress(find.text('MIT OCW Notes'));
      await tester.pumpAndSettle();

      expect(find.text('Change icon'), findsOneWidget);
      expect(find.text('Share'), findsOneWidget);
    });

    testWidgets('detail screen hides visible File ID, avoids Visit duplicate button, and preserves styled author text', (tester) async {
      final linkResource = AcademicResource(
        id: 'link-detail-1',
        universityId: 'aditya-university',
        branch: 'CSE',
        semester: 4,
        title: 'Gate Smashers OS Playlist',
        subject: 'Operating Systems',
        type: AcademicResourceType.link,
        externalUrl: 'https://youtube.com/playlist?list=123',
        tags: ['exam'],
        uploaderUid: 'u1',
        uploaderName: '𝓐𝓵𝓲𝓬𝓮 𝔎',
        createdAt: DateTime(2026, 12, 1),
        updatedAt: DateTime(2026, 12, 1),
      );

      await tester.pumpWidget(
        _wrapTestApp(
          AcademicResourceDetailScreen(
            resource: linkResource,
            isOfflineMode: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('𝓐𝓵𝓲𝓬𝓮 𝔎'), findsOneWidget);
      expect(find.text('Open Link'), findsOneWidget);
      expect(find.text('Visit'), findsNothing);
      expect(find.text('Save Offline'), findsNothing);
      expect(find.text('File ID: link-detail-1'), findsNothing);
      expect(find.text('#exam'), findsOneWidget);

      // File ID remains available inside 3-dots menu
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Copy File ID'), findsOneWidget);
      expect(find.text('Change icon'), findsOneWidget);
    });
  });
}

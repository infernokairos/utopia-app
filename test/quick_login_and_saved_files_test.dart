import 'dart:async';
import 'dart:typed_data';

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
import 'package:utopia_app/services/file_upload_service.dart';
import 'package:utopia_app/services/quick_auth_service.dart';
import 'package:utopia_app/services/saved_files_service.dart';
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

    test('parses quickExpiresAt and formats remaining time', () {
      final now = DateTime(2026, 12, 26, 12, 0);
      final future = now.add(const Duration(hours: 5, minutes: 30));
      expect(
        QuickAuthService.quickExpiresAt({'quickExpiresAt': future}),
        future,
      );
      expect(
        QuickAuthService.quickExpiresAt({
          'quickExpiresAt': future.millisecondsSinceEpoch,
        }),
        future,
      );
      expect(
        QuickAuthService.formatRemainingTime(future, now: now),
        '5h 30m',
      );
      expect(
        QuickAuthService.formatRemainingTime(
          now.subtract(const Duration(minutes: 1)),
          now: now,
        ),
        'Expired',
      );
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
      expect(
        find.textContaining('Expires in 24 hours'),
        findsOneWidget,
      );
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

      expect(find.text('Temporary 24-hour account'), findsOneWidget);
      await tester.tap(find.text('Create 24h account'));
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
      expect(find.text('Send Files'), findsOneWidget);
      expect(find.text('Note / Link'), findsOneWidget);
    });

    testWidgets('supports drag-to-reload and header reload button', (tester) async {
      var fetchCount = 0;
      final pcUploadedItem = SavedFileItem(
        id: 'pc-1',
        name: 'Lab_Manual_PC.pdf',
        kind: 'file',
        fileUrl: 'https://example.com/lab_manual.pdf',
        fileExtension: 'pdf',
        sizeBytes: 1024 * 256,
        sourceDevice: 'Web',
        createdAt: DateTime.now(),
      );

      await tester.pumpWidget(
        _wrapTestApp(
          SavedFilesScreen(
            initialItemsOverride: const [],
            onRefreshOverride: () async {
              fetchCount++;
              return [pcUploadedItem];
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No saved files yet'), findsOneWidget);

      // Drag down from empty state to trigger RefreshIndicator
      await tester.fling(
        find.byType(CustomScrollView),
        const Offset(0, 320),
        1000,
      );
      await tester.pumpAndSettle();

      expect(fetchCount, 1);
      expect(find.text('Lab_Manual_PC.pdf'), findsOneWidget);

      // Tap header Reload button
      await tester.tap(find.byTooltip('Reload'));
      await tester.pumpAndSettle();

      expect(fetchCount, 2);
      expect(find.text('Lab_Manual_PC.pdf'), findsOneWidget);
    });

    testWidgets('shows error state with retry when reload fails on empty list', (tester) async {
      var shouldFail = true;
      final recoveredItem = SavedFileItem(
        id: 'pc-2',
        name: 'Recovered_Notes.txt',
        kind: 'file',
        fileUrl: 'https://example.com/notes.txt',
        fileExtension: 'txt',
        sizeBytes: 512,
        sourceDevice: 'Windows',
        createdAt: DateTime.now(),
      );

      await tester.pumpWidget(
        _wrapTestApp(
          SavedFilesScreen(
            initialItemsOverride: const [],
            onRefreshOverride: () async {
              if (shouldFail) {
                throw Exception('Network unavailable');
              }
              return [recoveredItem];
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Reload'));
      await tester.pumpAndSettle();

      expect(find.text('Could not sync saved files'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      shouldFail = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.text('Recovered_Notes.txt'), findsOneWidget);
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

  group('SavedFiles Drive features (folders, move, rename, chat share)', () {
    test('sortDriveItems, breadcrumbsFor, collectDescendantIds, and canMoveItem behave like GDrive', () {
      final now = DateTime(2026, 12, 24);
      final folderB = SavedFileItem(
        id: 'f-b',
        name: 'Zulu Folder',
        kind: 'folder',
        createdAt: now,
      );
      final folderA = SavedFileItem(
        id: 'f-a',
        name: 'Alpha Folder',
        kind: 'folder',
        createdAt: now.subtract(const Duration(days: 1)),
      );
      final subFolder = SavedFileItem(
        id: 'f-sub',
        name: 'Week 1',
        kind: 'folder',
        parentId: 'f-a',
        createdAt: now,
      );
      final oldFile = SavedFileItem(
        id: 'file-1',
        name: 'old.pdf',
        kind: 'file',
        fileUrl: 'https://example.com/old.pdf',
        createdAt: now.subtract(const Duration(hours: 5)),
      );
      final newFile = SavedFileItem(
        id: 'file-2',
        name: 'new.pdf',
        kind: 'file',
        parentId: 'f-sub',
        fileUrl: 'https://example.com/new.pdf',
        createdAt: now,
      );

      final all = [oldFile, folderB, newFile, subFolder, folderA];

      // Folders first A-Z, then files newest first
      final sorted = SavedFilesService.sortDriveItems(all);
      expect(
        sorted.map((e) => e.id).toList(),
        ['f-a', 'f-sub', 'f-b', 'file-2', 'file-1'],
      );

      // Breadcrumbs from root -> Alpha Folder -> Week 1
      final crumbs = SavedFilesService.breadcrumbsFor('f-sub', all);
      expect(crumbs.map((e) => e.name).toList(), ['Alpha Folder', 'Week 1']);

      // Descendant collection
      expect(
        SavedFilesService.collectDescendantIds(all, 'f-a'),
        {'f-sub', 'file-2'},
      );

      // Cycle & no-op move guards
      expect(
        SavedFilesService.canMoveItem(
          item: folderA,
          targetFolderId: 'f-sub',
          allItems: all,
        ),
        isFalse,
      );
      expect(
        SavedFilesService.canMoveItem(
          item: folderA,
          targetFolderId: 'f-a',
          allItems: all,
        ),
        isFalse,
      );
      expect(
        SavedFilesService.canMoveItem(
          item: oldFile,
          targetFolderId: null,
          allItems: all,
        ),
        isFalse,
      );
      expect(
        SavedFilesService.canMoveItem(
          item: oldFile,
          targetFolderId: 'f-sub',
          allItems: all,
        ),
        isTrue,
      );
      expect(
        SavedFilesService.canMoveItem(
          item: newFile,
          targetFolderId: null,
          allItems: all,
        ),
        isTrue,
      );
    });

    testWidgets('create folder, navigate breadcrumbs, rename, move, delete, and share to friend', (tester) async {
      final now = DateTime(2026, 12, 24);
      final initialItems = [
        SavedFileItem(
          id: 'folder-1',
          name: 'OS Lab',
          kind: 'folder',
          createdAt: now,
        ),
        SavedFileItem(
          id: 'file-1',
          name: 'Scheduling.pdf',
          kind: 'file',
          fileUrl: 'https://example.com/sched.pdf',
          fileExtension: 'pdf',
          sizeBytes: 2048,
          sourceDevice: 'Android',
          createdAt: now,
        ),
      ];

      String? createdFolderName;
      String? renamedTo;
      String? movedToFolderId;
      String? deletedId;
      String? sharedFriendUid;
      List<SavedFileItem>? sharedItems;

      await tester.pumpWidget(
        _wrapTestApp(
          SavedFilesScreen(
            initialItemsOverride: initialItems,
            onCreateFolderOverride: (name, parentId) async {
              createdFolderName = name;
              return SavedFileItem(
                id: 'folder-new',
                name: name,
                kind: 'folder',
                parentId: parentId,
                createdAt: DateTime.now(),
              );
            },
            onRenameItemOverride: (item, newName) async {
              renamedTo = newName;
            },
            onMoveItemOverride: (item, targetFolderId) async {
              movedToFolderId = targetFolderId;
            },
            onDeleteItemOverride: (item) async {
              deletedId = item.id;
            },
            friendsStreamOverride: Stream.value([
              {
                'uid': 'friend-1',
                'displayName': 'Riya Sharma',
                'branch': 'CSE',
              },
            ]),
            onSendToFriendOverride: (uid, name, items) async {
              sharedFriendUid = uid;
              sharedItems = items;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Create folder
      await tester.tap(find.byTooltip('New folder'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'DBMS');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(createdFolderName, 'DBMS');
      expect(find.text('DBMS'), findsOneWidget);

      // 2. Rename file via More actions
      await tester.tap(find.byTooltip('More actions').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'CPU_Scheduling.pdf');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(renamedTo, 'CPU_Scheduling.pdf');
      expect(find.text('CPU_Scheduling.pdf'), findsOneWidget);

      // 3. Move file into OS Lab folder
      await tester.tap(find.byTooltip('More actions').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to folder'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OS Lab').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move here'));
      await tester.pumpAndSettle();
      expect(movedToFolderId, 'folder-1');
      expect(find.text('CPU_Scheduling.pdf'), findsNothing);

      // 4. Open OS Lab folder & see moved file + breadcrumbs
      await tester.tap(find.text('OS Lab'));
      await tester.pumpAndSettle();
      expect(find.text('My Files'), findsOneWidget);
      expect(find.text('CPU_Scheduling.pdf'), findsOneWidget);

      // 5. Share file to friend via chat sheet
      await tester.tap(find.byTooltip('Share to friend').first);
      await tester.pumpAndSettle();
      expect(find.text('Share to friend'), findsOneWidget);
      expect(find.text('Riya Sharma'), findsOneWidget);
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      expect(sharedFriendUid, 'friend-1');
      expect(sharedItems?.map((e) => e.id).toList(), ['file-1']);
      expect(find.text('Sent'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();

      // 6. Navigate back to My Files via breadcrumb & delete DBMS folder
      await tester.tap(find.text('My Files'));
      await tester.pumpAndSettle();
      expect(find.text('DBMS'), findsOneWidget);

      await tester.tap(find.byTooltip('More actions').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(deletedId, 'folder-new');
      expect(find.text('DBMS'), findsNothing);
    });

    testWidgets('folders and files render without overflow at 320px and 1.3x text scale', (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;

      final items = [
        SavedFileItem(
          id: 'f1',
          name: 'Very_Long_Folder_Name_For_Semester_Four_Lab_Records',
          kind: 'folder',
          createdAt: DateTime.now(),
        ),
        SavedFileItem(
          id: 'i1',
          name: 'Long_Filename_Unit_4_Revision_Notes_Final.pdf',
          kind: 'file',
          fileUrl: 'https://example.com/u4.pdf',
          fileExtension: 'pdf',
          sizeBytes: 512000,
          sourceDevice: 'Web',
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
    });

    testWidgets('uploads multiple selected files sequentially with progress and partial-skip handling', (tester) async {
      final uploadedNames = <String>[];
      final uploadCompleters = <String, Completer<SavedFileItem>>{};

      await tester.pumpWidget(
        _wrapTestApp(
          SavedFilesScreen(
            initialItemsOverride: const [],
            onPickFilesOverride: () async => MultiPickResult(
              files: [
                PickedFileData(
                  bytes: Uint8List.fromList([1, 2, 3]),
                  fileName: 'Lecture_1.pdf',
                  sizeBytes: 3,
                ),
                PickedFileData(
                  bytes: Uint8List.fromList([4, 5, 6]),
                  fileName: 'Diagram.png',
                  sizeBytes: 3,
                ),
                PickedFileData(
                  bytes: Uint8List.fromList([7, 8, 9]),
                  fileName: 'Notes.txt',
                  sizeBytes: 3,
                ),
              ],
            ),
            onUploadFileOverride: (picked, {parentId, onProgress}) {
              uploadedNames.add(picked.fileName);
              onProgress?.call(0.5);
              final completer = Completer<SavedFileItem>();
              uploadCompleters[picked.fileName] = completer;
              return completer.future;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Send Files'));
      await tester.pump();

      expect(find.textContaining('Uploading 1/3 · Lecture_1.pdf'), findsOneWidget);

      uploadCompleters['Lecture_1.pdf']!.complete(
        SavedFileItem(
          id: 'up-1',
          name: 'Lecture_1.pdf',
          kind: 'file',
          fileUrl: 'https://example.com/1.pdf',
          fileExtension: 'pdf',
          sizeBytes: 3,
          createdAt: DateTime(2026, 12, 27, 10, 0),
        ),
      );
      await tester.pump();

      expect(find.text('Lecture_1.pdf'), findsOneWidget);
      expect(find.textContaining('Uploading 2/3 · Diagram.png'), findsOneWidget);

      uploadCompleters['Diagram.png']!.complete(
        SavedFileItem(
          id: 'up-2',
          name: 'Diagram.png',
          kind: 'file',
          fileUrl: 'https://example.com/2.png',
          fileExtension: 'png',
          sizeBytes: 3,
          createdAt: DateTime(2026, 12, 27, 10, 1),
        ),
      );
      await tester.pump();

      expect(find.textContaining('Uploading 3/3 · Notes.txt'), findsOneWidget);

      uploadCompleters['Notes.txt']!.complete(
        SavedFileItem(
          id: 'up-3',
          name: 'Notes.txt',
          kind: 'file',
          fileUrl: 'https://example.com/3.txt',
          fileExtension: 'txt',
          sizeBytes: 3,
          createdAt: DateTime(2026, 12, 27, 10, 2),
        ),
      );
      await tester.pumpAndSettle();

      expect(uploadedNames, ['Lecture_1.pdf', 'Diagram.png', 'Notes.txt']);
      expect(find.text('Lecture_1.pdf'), findsOneWidget);
      expect(find.text('Diagram.png'), findsOneWidget);
      expect(find.text('Notes.txt'), findsOneWidget);
      expect(find.text('Uploaded 3 files'), findsOneWidget);
    });

    testWidgets('uploads valid files and reports skipped oversized file in multi-pick', (tester) async {
      await tester.pumpWidget(
        _wrapTestApp(
          SavedFilesScreen(
            initialItemsOverride: const [],
            onPickFilesOverride: () async => MultiPickResult(
              files: [
                PickedFileData(
                  bytes: Uint8List.fromList([1, 2]),
                  fileName: 'Valid.pdf',
                  sizeBytes: 2,
                ),
              ],
              errors: ['"Huge.zip" is too large (20.0 MB). Maximum allowed is 15 MB.'],
            ),
            onUploadFileOverride: (picked, {parentId, onProgress}) async {
              return SavedFileItem(
                id: 'up-valid',
                name: picked.fileName,
                kind: 'file',
                fileUrl: 'https://example.com/valid.pdf',
                fileExtension: 'pdf',
                sizeBytes: picked.sizeBytes,
                createdAt: DateTime(2026, 12, 27, 11, 0),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Send Files'));
      await tester.pumpAndSettle();

      expect(find.text('Valid.pdf'), findsOneWidget);
      expect(find.textContaining('Uploaded 1 file (1 skipped:'), findsOneWidget);
    });

    testWidgets('shows full file name without truncation and opens Metadata sheet with detailed info', (tester) async {
      const longFileName =
          'Computer_Networks_Unit_4_Complete_Lecture_Notes_And_Solved_Papers_Final_2026.pdf';
      final folder = SavedFileItem(
        id: 'folder-cn',
        name: 'Semester 4 Notes',
        kind: 'folder',
        createdAt: DateTime(2026, 12, 20, 9, 0),
      );
      final file = SavedFileItem(
        id: 'file-cn-1',
        name: longFileName,
        kind: 'file',
        parentId: 'folder-cn',
        fileUrl: 'https://example.com/files/cn_unit_4.pdf',
        fileExtension: 'pdf',
        sizeBytes: 2457600,
        sourceDevice: 'Windows',
        createdAt: DateTime(2026, 12, 25, 14, 30),
      );

      await tester.pumpWidget(
        _wrapTestApp(
          SavedFilesScreen(
            initialItemsOverride: [folder, file],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open folder to inspect the long-named file tile
      await tester.tap(find.text('Semester 4 Notes'));
      await tester.pumpAndSettle();

      final tileNameFinder = find.text(longFileName);
      expect(tileNameFinder, findsOneWidget);
      final tileTextWidget = tester.widget<Text>(tileNameFinder);
      expect(tileTextWidget.maxLines, isNull);
      expect(tileTextWidget.overflow, isNull);

      // Open More actions -> Metadata
      await tester.tap(find.byTooltip('More actions').first);
      await tester.pumpAndSettle();
      expect(find.text('Metadata'), findsOneWidget);

      await tester.tap(find.text('Metadata'));
      await tester.pumpAndSettle();

      expect(find.text('File metadata'), findsOneWidget);
      expect(find.text('Full name'), findsOneWidget);
      expect(find.text('Format'), findsOneWidget);
      expect(find.text('PDF File'), findsOneWidget);
      expect(find.text('MIME type'), findsOneWidget);
      expect(find.text('application/pdf'), findsOneWidget);
      expect(find.text('Size'), findsOneWidget);
      expect(find.textContaining('2.34 MB (2,457,600 bytes)'), findsOneWidget);
      expect(find.text('Location'), findsOneWidget);
      expect(find.text('My Files / Semester 4 Notes'), findsOneWidget);
      expect(find.text('Uploaded from'), findsOneWidget);
      expect(find.text('Windows'), findsOneWidget);
      expect(find.text('File URL'), findsOneWidget);
      expect(
        find.text('https://example.com/files/cn_unit_4.pdf'),
        findsOneWidget,
      );
      expect(find.text('Item ID'), findsOneWidget);
      expect(find.text('file-cn-1'), findsOneWidget);
      expect(find.text('Copy all metadata'), findsOneWidget);

      await tester.tap(find.text('Copy all metadata'));
      await tester.pumpAndSettle();
      expect(find.text('Copied all metadata'), findsOneWidget);
    });

    testWidgets('Metadata sheet shows folder and note details cleanly on narrow mobile', (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;

      final folder = SavedFileItem(
        id: 'folder-1',
        name: 'Lab Records',
        kind: 'folder',
        sourceDevice: 'Android',
        createdAt: DateTime(2026, 12, 22, 11, 15),
      );
      final insideFile = SavedFileItem(
        id: 'file-inside',
        name: 'Experiment_1.png',
        kind: 'file',
        parentId: 'folder-1',
        fileUrl: 'https://example.com/exp1.png',
        fileExtension: 'png',
        sizeBytes: 1024,
        createdAt: DateTime(2026, 12, 22, 11, 20),
      );
      final note = SavedFileItem(
        id: 'note-1',
        name: 'Quick Exam Checklist',
        kind: 'note',
        textContent: 'Revise deadlocks and paging',
        sourceDevice: 'Web',
        createdAt: DateTime(2026, 12, 23, 18, 0),
      );

      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData.fromView(tester.view).copyWith(
            textScaler: const TextScaler.linear(1.3),
          ),
          child: _wrapTestApp(
            SavedFilesScreen(
              initialItemsOverride: [folder, insideFile, note],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Metadata for folder (first item in root list)
      await tester.tap(find.byTooltip('More actions').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Metadata'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Folder metadata'), findsOneWidget);
      expect(find.textContaining('1 direct · 1 total (1 file, 0 folders)'), findsOneWidget);
      expect(find.text('Total size'), findsOneWidget);
      expect(find.text('1.0 KB (1,024 bytes)'), findsOneWidget);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // Open Metadata for note (second item in root list)
      await tester.tap(find.byTooltip('More actions').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Metadata'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Note metadata'), findsOneWidget);
      expect(find.text('Saved Note / Link'), findsOneWidget);
      expect(find.text('27 chars · 4 words · 1 line'), findsOneWidget);
    });
  });
}

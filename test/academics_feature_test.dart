import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:utopia_app/main.dart' show U;
import 'package:utopia_app/models/academic_resource_model.dart';
import 'package:utopia_app/screens/academic_resource_detail_screen.dart';
import 'package:utopia_app/screens/academics_screen.dart';
import 'package:utopia_app/screens/academics_upload_screen.dart';
import 'package:utopia_app/services/academics_offline_service.dart';
import 'package:utopia_app/services/pdf_preview_service.dart';
import 'package:utopia_app/widgets/m3_expressive_shape_loader.dart';
import 'package:utopia_app/widgets/minimal_media_viewers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  AcademicResource buildSample({
    required String id,
    required String title,
    String universityId = 'aditya-university',
    String branch = 'CSE',
    int semester = 4,
    String subject = 'CS401',
    AcademicResourceType type = AcademicResourceType.file,
    List<String> tags = const ['Notes'],
    String description = '',
    String? fileName,
    String? fileExtension,
    String? fileUrl,
    String? localFilePath,
    bool isDownloadedLocally = false,
    bool isHidden = false,
    int reportCount = 0,
  }) {
    final now = DateTime(2026, 11, 27, 12, 0);
    final resolvedExt = fileExtension ??
        (type == AcademicResourceType.file
            ? 'pdf'
            : type == AcademicResourceType.image
                ? 'png'
                : null);
    final resolvedName = fileName ??
        (resolvedExt != null ? '$id.$resolvedExt' : null);
    return AcademicResource(
      id: id,
      universityId: universityId,
      branch: branch,
      semester: semester,
      title: title,
      description: description,
      subject: subject,
      type: type,
      tags: tags,
      fileUrl: fileUrl,
      fileName: resolvedName,
      fileExtension: resolvedExt,
      fileSizeBytes: 1024 * 500,
      localFilePath: localFilePath,
      uploaderUid: 'uploader_1',
      uploaderName: 'Alice',
      createdAt: now,
      updatedAt: now,
      isDownloadedLocally: isDownloadedLocally,
      isHidden: isHidden,
      reportCount: reportCount,
      totalReportCount: reportCount,
    );
  }

  group('AcademicResource moderation & model logic', () {
    test('auto-hides on exactly the 5th unique report', () {
      var res = buildSample(id: 'res_1', title: 'Unit 2 OS Notes');

      for (int i = 1; i <= 4; i++) {
        res = res.applyReport('user_$i');
        expect(res.reportCount, i);
        expect(res.isHidden, isFalse);
        expect(res.autoHidden, isFalse);
      }

      // Duplicate report by same user does not advance count
      res = res.applyReport('user_1');
      expect(res.reportCount, 4);
      expect(res.isHidden, isFalse);

      // 5th unique report triggers auto-hide
      res = res.applyReport('user_5');
      expect(res.reportCount, 5);
      expect(res.totalReportCount, 5);
      expect(res.isHidden, isTrue);
      expect(res.autoHidden, isTrue);
      expect(res.hiddenReason, contains('5'));
    });

    test('superuser moderation toggle unhides and re-hides cleanly', () {
      var res = buildSample(id: 'res_2', title: 'Flagged PDF');
      for (int i = 1; i <= 5; i++) {
        res = res.applyReport('u_$i');
      }
      expect(res.isHidden, isTrue);

      // Superuser unhides
      res = res.applyModerationToggle(hide: false, moderatorUid: 'super_1');
      expect(res.isHidden, isFalse);
      expect(res.autoHidden, isFalse);
      expect(res.reportCount, 0);
      expect(res.totalReportCount, 5);
      expect(res.moderatedByUid, 'super_1');

      // Superuser re-hides
      res = res.applyModerationToggle(hide: true, moderatorUid: 'super_1');
      expect(res.isHidden, isTrue);
    });

    test('matchesFilters handles This Sem vs All Sem, branch, tags, and hidden', () {
      final sem4Cse = buildSample(
        id: 'a',
        title: 'DBMS ER Diagrams',
        branch: 'CSE',
        semester: 4,
        tags: ['Mid-1', 'Notes'],
      );
      final sem6Cse = buildSample(
        id: 'b',
        title: 'Compiler Design PYQs',
        branch: 'CSE',
        semester: 6,
        tags: ['PYQs'],
      );
      final sem4Ece = buildSample(
        id: 'c',
        title: 'Signals & Systems',
        branch: 'ECE',
        semester: 4,
        tags: ['Notes'],
      );
      final hidden = buildSample(
        id: 'd',
        title: 'Hidden Spam',
        branch: 'CSE',
        semester: 4,
        isHidden: true,
      );

      // This Sem (Sem 4, CSE)
      expect(
        sem4Cse.matchesFilters(
          query: '',
          activeSemester: 4,
          searchScope: AcademicSearchScope.currentSemester,
          selectedBranch: 'CSE',
        ),
        isTrue,
      );
      expect(
        sem6Cse.matchesFilters(
          query: '',
          activeSemester: 4,
          searchScope: AcademicSearchScope.currentSemester,
          selectedBranch: 'CSE',
        ),
        isFalse,
      );

      // All Semesters search finds Sem 6 item for CSE
      expect(
        sem6Cse.matchesFilters(
          query: 'compiler',
          activeSemester: 4,
          searchScope: AcademicSearchScope.allSemesters,
          selectedBranch: 'CSE',
        ),
        isTrue,
      );

      // Branch filtering isolates ECE from CSE
      expect(
        sem4Ece.matchesFilters(
          query: '',
          activeSemester: 4,
          searchScope: AcademicSearchScope.allSemesters,
          selectedBranch: 'CSE',
        ),
        isFalse,
      );

      // Hidden item never appears in student feed
      expect(
        hidden.matchesFilters(
          query: '',
          activeSemester: 4,
          searchScope: AcademicSearchScope.allSemesters,
          selectedBranch: 'CSE',
        ),
        isFalse,
      );
    });

    test('JSON serialization round-trip preserves all fields', () {
      final original = buildSample(
        id: 'rt_1',
        title: 'Lab Manual',
        branch: 'ECE',
        semester: 5,
        type: AcademicResourceType.image,
        tags: ['Lab Manual', 'Viva'],
        description: 'Experiment 1-8 circuit diagrams',
        isDownloadedLocally: true,
      );

      final restored = AcademicResource.fromMap(original.toJsonMap());
      expect(restored.id, original.id);
      expect(restored.title, original.title);
      expect(restored.branch, 'ECE');
      expect(restored.semester, 5);
      expect(restored.type, AcademicResourceType.image);
      expect(restored.tags, ['Lab Manual', 'Viva']);
      expect(restored.isDownloadedLocally, isTrue);
    });

    test('detects PDF attachments across extension, filename, and URL', () {
      final byExt = buildSample(
        id: 'p1',
        title: 'Ext PDF',
        type: AcademicResourceType.file,
        fileExtension: 'pdf',
        fileName: 'attachment',
      );
      final byName = buildSample(
        id: 'p2',
        title: 'Name PDF',
        type: AcademicResourceType.file,
        fileExtension: '',
        fileName: 'Lecture_Notes.PDF',
      );
      final byUrl = buildSample(
        id: 'p3',
        title: 'URL PDF',
        type: AcademicResourceType.file,
        fileExtension: '',
        fileName: 'blob',
        fileUrl: 'https://res.cloudinary.com/demo/raw/upload/unit1.pdf?dl=1',
      );
      final nonPdf = buildSample(
        id: 'img1',
        title: 'Diagram',
        type: AcademicResourceType.image,
      );

      expect(byExt.isPdfAttachment, isTrue);
      expect(byName.isPdfAttachment, isTrue);
      expect(byUrl.isPdfAttachment, isTrue);
      expect(nonPdf.isPdfAttachment, isFalse);
    });

    test('offlinePairKey isolates branch-semester keys per university', () {
      final keyA = AcademicsOfflineService.offlinePairKey('Uni-A', 'CSE', 4);
      final keyB = AcademicsOfflineService.offlinePairKey('uni-b', 'cse', 4);
      final keyANormalized =
          AcademicsOfflineService.offlinePairKey(' uni-a ', ' CSE ', 4);

      expect(keyA, isNot(equals(keyB)));
      expect(keyA, equals(keyANormalized));
    });
  });

  group('AcademicsScreen & M3ExpressiveShapeLoader UI tests', () {
    testWidgets('minimal layout shows context subtitle, switches 8 semesters, branch, and search scope', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 980));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final resources = [
        buildSample(
          id: '1',
          title: 'Sem 4 OS Deadlocks',
          branch: 'CSE',
          semester: 4,
          type: AcademicResourceType.text,
          tags: ['Notes'],
        ),
        buildSample(
          id: '2',
          title: 'Sem 7 Cloud Computing',
          branch: 'CSE',
          semester: 7,
          type: AcademicResourceType.text,
          tags: ['PYQs'],
        ),
        buildSample(
          id: '3',
          title: 'ECE Analog Circuits',
          branch: 'ECE',
          semester: 7,
          type: AcademicResourceType.text,
          tags: ['Notes'],
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: AcademicsScreen(
            initialBranchOverride: 'CSE',
            initialSemesterOverride: 4,
            initialOfflineOverride: false,
            initialResourcesOverride: resources,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Quiet context subtitle replaces heavy semester grid on main view
      expect(find.text('Sem 4 • CSE'), findsOneWidget);
      expect(find.text('Sem 4 OS Deadlocks'), findsOneWidget);
      expect(find.text('Sem 7 Cloud Computing'), findsNothing);

      // Online shows Upload FAB
      expect(find.byIcon(Icons.add_rounded), findsOneWidget);

      // Inline search scope pill flips between Sem 4 and All Sem
      await tester.tap(find.text('Sem 4'));
      await tester.pumpAndSettle();
      expect(find.text('All Sem'), findsOneWidget);
      expect(find.text('Sem 7 Cloud Computing'), findsOneWidget);

      // Flip back to Sem 4
      await tester.tap(find.text('All Sem'));
      await tester.pumpAndSettle();

      // Open Semester & Branch context sheet -> verify all 8 semesters -> switch to Sem 7
      await tester.tap(find.text('Sem 4 • CSE'));
      await tester.pumpAndSettle();
      for (int i = 1; i <= 8; i++) {
        expect(find.text('Sem $i'), findsAtLeastNWidgets(1));
      }
      await tester.tap(find.text('Sem 7').last);
      await tester.pumpAndSettle();
      expect(find.text('Sem 7 • CSE'), findsOneWidget);
      expect(find.text('Sem 7 Cloud Computing'), findsOneWidget);
      expect(find.text('Sem 4 OS Deadlocks'), findsNothing);

      // Open Context Sheet -> Switch Branch from CSE to ECE
      await tester.tap(find.text('Sem 7 • CSE'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Switch'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Filter branches...'),
        'ECE',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('ECE').last);
      await tester.pumpAndSettle();
      expect(find.text('Sem 7 • ECE'), findsOneWidget);
      expect(find.text('ECE Analog Circuits'), findsOneWidget);
      expect(find.text('Sem 7 Cloud Computing'), findsNothing);
    });

    testWidgets('offline mode auto-hides Upload & Links and shows only downloaded resources', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 980));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final resources = [
        buildSample(
          id: 'dl_1',
          title: 'Downloaded Offline Note',
          branch: 'CSE',
          semester: 3,
          type: AcademicResourceType.text,
          isDownloadedLocally: true,
        ),
        buildSample(
          id: 'cloud_2',
          title: 'Cloud Only Note',
          branch: 'CSE',
          semester: 3,
          type: AcademicResourceType.text,
          isDownloadedLocally: false,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: AcademicsScreen(
            initialBranchOverride: 'CSE',
            initialSemesterOverride: 3,
            initialOfflineOverride: true,
            initialResourcesOverride: resources,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Upload FAB and Links filter are hidden in Offline Mode
      expect(find.byIcon(Icons.add_rounded), findsNothing);
      expect(find.text('Links'), findsNothing);

      // Offline banner & downloaded item visible; cloud-only item hidden
      expect(find.text('Offline • Downloaded only'), findsOneWidget);
      expect(find.text('Downloaded Offline Note'), findsOneWidget);
      expect(find.byIcon(Icons.offline_pin_rounded), findsAtLeastNWidgets(1));
      expect(find.text('Cloud Only Note'), findsNothing);
    });

    testWidgets('M3ExpressiveShapeLoader and wavy progress render smoothly', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                M3ExpressiveShapeLoader(size: 56, label: 'Morphing...'),
                M3ExpressiveWavyProgress(progress: 0.0),
                M3ExpressiveWavyProgress(progress: 0.65),
                M3ExpressiveWavyProgress(progress: 1.0),
                M3ExpressiveWavyProgress(progress: null),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Morphing...'), findsOneWidget);
      expect(find.byType(M3ExpressiveShapeLoader), findsOneWidget);
      expect(find.byType(M3ExpressiveWavyProgress), findsNWidgets(4));
    });

    testWidgets('switching college updates AcademicsScreen resources and context sheet', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 980));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      addTearDown(() => U.clearCachedUniversity(notify: false));

      U.setCachedUniversity('uni-a', 'Alpha Institute', notify: false);

      final resources = [
        buildSample(
          id: 'a1',
          universityId: 'uni-a',
          title: 'Alpha Notes',
          branch: 'CSE',
          semester: 4,
          type: AcademicResourceType.text,
        ),
        buildSample(
          id: 'b1',
          universityId: 'uni-b',
          title: 'Beta Notes',
          branch: 'CSE',
          semester: 4,
          type: AcademicResourceType.text,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: AcademicsScreen(
            initialBranchOverride: 'CSE',
            initialSemesterOverride: 4,
            initialOfflineOverride: false,
            initialResourcesOverride: resources,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Alpha Notes'), findsOneWidget);
      expect(find.text('Beta Notes'), findsNothing);

      // Context sheet shows the active college name
      await tester.tap(find.text('Sem 4 • CSE'));
      await tester.pumpAndSettle();
      expect(find.text('Alpha Institute'), findsOneWidget);
      Navigator.of(tester.element(find.text('Alpha Institute'))).pop();
      await tester.pumpAndSettle();

      // Switch college via U.universityNotifier
      U.setCachedUniversity('uni-b', 'Beta University');
      await tester.pumpAndSettle();

      expect(find.text('Alpha Notes'), findsNothing);
      expect(find.text('Beta Notes'), findsOneWidget);

      await tester.tap(find.text('Sem 4 • CSE'));
      await tester.pumpAndSettle();
      expect(find.text('Beta University'), findsOneWidget);
    });

    testWidgets('zoomable image viewer and minimal PDF viewer render cleanly', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 980));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final tmpDir = Directory.systemTemp.createTempSync('utopia_media_test_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));
      final imgFile = File('${tmpDir.path}/sample.png');
      imgFile.writeAsBytesSync(Uint8List.fromList([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
        0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
        0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
        0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
        0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
        0x42, 0x60, 0x82,
      ]));

      final imgResource = buildSample(
        id: 'img_zoom',
        title: 'Zoomable Notes Photo',
        type: AcademicResourceType.image,
        localFilePath: imgFile.path,
        isDownloadedLocally: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: AcademicResourceDetailScreen(
            resource: imgResource,
            isOfflineMode: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ZoomableImageView), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);

      await tester.tap(find.byIcon(Icons.open_in_full_rounded));
      await tester.pumpAndSettle();
      expect(find.byType(MinimalImageViewerScreen), findsOneWidget);
    });

    testWidgets('minimal PDF viewer renders fallback gracefully when native renderer is unavailable', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 980));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: const MinimalPdfViewerScreen(
            title: 'Unit 1 PDF',
            localPdfPath: 'nonexistent_sample.pdf',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Unit 1 PDF'), findsOneWidget);
      expect(find.text('Preview unavailable on this platform'), findsOneWidget);
      expect(find.text('Open File'), findsOneWidget);
    });

    test('PdfPreviewService.isValidPdfFile distinguishes real PDFs from HTML error payloads', () async {
      final tmpDir = Directory.systemTemp.createTempSync('utopia_pdf_check_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final validPdf = File('${tmpDir.path}/valid.pdf')
        ..writeAsBytesSync('%PDF-1.4\n1 0 obj\n<<>>\nendobj\n'.codeUnits);
      final htmlError = File('${tmpDir.path}/error.pdf')
        ..writeAsStringSync('<html><body>401 Unauthorized</body></html>');

      expect(await PdfPreviewService.instance.isValidPdfFile(validPdf.path), isTrue);
      expect(await PdfPreviewService.instance.isValidPdfFile(htmlError.path), isFalse);
      expect(
        await PdfPreviewService.instance.isValidPdfFile('${tmpDir.path}/missing.pdf'),
        isFalse,
      );
    });
  });

  group('Simplified Interceptor AcademicsUploadScreen tests', () {
    testWidgets('opens from AcademicsScreen FAB with calm context trigger and switches types cleanly', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: const AcademicsScreen(
            initialBranchOverride: 'CSE',
            initialSemesterOverride: 4,
            initialOfflineOverride: false,
            initialResourcesOverride: [],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.add_rounded));
      await tester.pumpAndSettle();

      expect(find.byType(AcademicsUploadScreen), findsOneWidget);
      expect(find.text('Sem 4 • CSE'), findsOneWidget);
      expect(find.text('Publish to Sem 4'), findsOneWidget);
      expect(find.text('Choose a file'), findsOneWidget);
      // Heavy inline 8-semester grid stays tucked into the destination sheet.
      expect(find.text('Sem 1'), findsNothing);

      await tester.tap(find.text('Image'));
      await tester.pumpAndSettle();
      expect(find.text('Gallery'), findsOneWidget);
      expect(find.text('Camera'), findsOneWidget);

      await tester.tap(find.text('Link'));
      await tester.pumpAndSettle();
      expect(find.text('https://drive.google.com/...'), findsOneWidget);

      await tester.tap(find.text('Note'));
      await tester.pumpAndSettle();
      expect(
        find.text('Write formulas, important questions, or study notes (Markdown supported)...'),
        findsOneWidget,
      );

      await tester.tap(find.text('File'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a file'), findsOneWidget);
    });

    testWidgets('supports destination sheet, optional note, custom tags, and validation', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const MaterialApp(
          home: AcademicsUploadScreen(
            initialBranch: 'CSE',
            initialSemester: 4,
            branches: ['CSE', 'ECE'],
            universityId: 'aditya-university',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch semester via quiet context trigger.
      await tester.tap(find.text('Sem 4 • CSE'));
      await tester.pumpAndSettle();
      expect(find.text('Publish to'), findsOneWidget);
      await tester.tap(find.text('Sem 6'));
      await tester.pumpAndSettle();
      expect(find.text('Sem 6 • CSE'), findsOneWidget);
      expect(find.text('Publish to Sem 6'), findsOneWidget);

      // Reveal optional note in File mode.
      await tester.tap(find.text('+ Add note'));
      await tester.pumpAndSettle();
      expect(find.text('Optional context or instructions...'), findsOneWidget);

      // Add a custom tag via the inline pill.
      await tester.tap(find.text('+ Tag'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Custom tag (e.g. Unit-4, R23)'),
        'Unit-4',
      );
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(find.text('#Unit-4'), findsOneWidget);

      // Validation checks.
      await tester.tap(find.text('Publish to Sem 6'));
      await tester.pumpAndSettle();
      expect(find.text('Please add a clear title.'), findsOneWidget);

      await tester.tap(find.text('Note'));
      await tester.pumpAndSettle();
      expect(find.text('Please add a clear title.'), findsNothing);
      await tester.enterText(
        find.widgetWithText(TextField, 'Title (e.g. Important Exam Formulas)'),
        'OS Formulas',
      );
      await tester.tap(find.text('Publish to Sem 6'));
      await tester.pumpAndSettle();
      expect(
        find.text('Please enter the study notes content.'),
        findsOneWidget,
      );

      await tester.tap(find.text('Link'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'https://drive.google.com/...'),
        'not-a-valid-url',
      );
      await tester.tap(find.text('Publish to Sem 6'));
      await tester.pumpAndSettle();
      expect(
        find.text('Please enter a valid URL starting with http:// or https://.'),
        findsOneWidget,
      );
    });

    testWidgets('renders live Markdown via Write/Live toggle on compact screens and side-by-side on big screens', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const MaterialApp(
          home: AcademicsUploadScreen(
            initialBranch: 'CSE',
            initialSemester: 4,
            branches: ['CSE', 'ECE'],
            universityId: 'aditya-university',
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Note'));
      await tester.pumpAndSettle();

      expect(find.text('Write'), findsOneWidget);
      expect(find.text('Live'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(
          TextField,
          'Write formulas, important questions, or study notes (Markdown supported)...',
        ),
        '# Euler Identity\n\nImportant formula for exam',
      );
      await tester.pump();

      await tester.tap(find.text('Live'));
      await tester.pumpAndSettle();

      expect(find.byType(MinimalMarkdownView), findsOneWidget);
      expect(find.text('Euler Identity'), findsOneWidget);
      expect(find.text('Important formula for exam'), findsOneWidget);

      // Wide / big screen automatically renders Write + Live Preview side-by-side.
      await tester.binding.setSurfaceSize(const Size(1100, 820));
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('wide_upload_app'),
          theme: ThemeData(useMaterial3: true),
          home: const AcademicsUploadScreen(
            initialBranch: 'CSE',
            initialSemester: 4,
            branches: ['CSE', 'ECE'],
            universityId: 'aditya-university',
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Note'));
      await tester.pumpAndSettle();

      expect(find.text('Live Preview'), findsOneWidget);
      expect(find.byType(MinimalMarkdownView), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(
          TextField,
          'Write formulas, important questions, or study notes (Markdown supported)...',
        ),
        '# Big Screen Live\n\nRendered side by side instantly',
      );
      await tester.pump();

      expect(find.text('Big Screen Live'), findsOneWidget);
      expect(find.text('Rendered side by side instantly'), findsOneWidget);
    });

    testWidgets('uses 2-column grid on AcademicsScreen and split reader on DetailScreen for big screens', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final resources = [
        buildSample(
          id: 'g1',
          title: 'Grid Item 1',
          type: AcademicResourceType.text,
        ),
        buildSample(
          id: 'g2',
          title: 'Grid Item 2',
          type: AcademicResourceType.text,
        ),
        buildSample(
          id: 'g3',
          title: 'Grid Item 3',
          type: AcademicResourceType.text,
        ),
        buildSample(
          id: 'g4',
          title: 'Grid Item 4',
          type: AcademicResourceType.text,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: AcademicsScreen(
            initialBranchOverride: 'CSE',
            initialSemesterOverride: 4,
            initialOfflineOverride: false,
            initialResourcesOverride: resources,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SliverGrid), findsOneWidget);
      expect(find.text('Grid Item 1'), findsOneWidget);
      expect(find.text('Grid Item 4'), findsOneWidget);

      final tmpDir = Directory.systemTemp.createTempSync('utopia_wide_detail_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));
      final imgFile = File('${tmpDir.path}/wide.png');
      imgFile.writeAsBytesSync(Uint8List.fromList([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
        0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
        0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
        0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
        0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
        0x42, 0x60, 0x82,
      ]));

      final wideResource = buildSample(
        id: 'wide_1',
        title: 'OS Memory Diagram',
        type: AcademicResourceType.image,
        description: '# Unit 3 Paging\n\nPage table lookup breakdown.',
        localFilePath: imgFile.path,
        isDownloadedLocally: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('wide_detail_app'),
          theme: ThemeData(useMaterial3: true),
          home: AcademicResourceDetailScreen(
            resource: wideResource,
            isOfflineMode: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ZoomableImageView), findsOneWidget);
      expect(find.byType(MinimalMarkdownView), findsOneWidget);
      expect(find.text('Unit 3 Paging'), findsOneWidget);

      await tester.tap(find.byTooltip('Reader view'));
      await tester.pumpAndSettle();
      expect(find.byType(MinimalMarkdownReaderScreen), findsOneWidget);
      expect(find.text('Unit 3 Paging'), findsOneWidget);
    });
  });

  group('Course grouping & upload course selector tests', () {
    test('matchesFilters filters by subject case-insensitively with General fallback', () {
      final db = buildSample(
        id: 'db1',
        title: 'Normalization Notes',
        subject: 'DBMS',
      );
      final general = buildSample(
        id: 'g1',
        title: 'Academic Calendar',
        subject: '',
      );

      expect(
        db.matchesFilters(
          query: '',
          activeSemester: 4,
          searchScope: AcademicSearchScope.currentSemester,
          selectedBranch: 'CSE',
          subjectFilter: 'dbms',
        ),
        isTrue,
      );
      expect(
        db.matchesFilters(
          query: '',
          activeSemester: 4,
          searchScope: AcademicSearchScope.currentSemester,
          selectedBranch: 'CSE',
          subjectFilter: 'BEEE',
        ),
        isFalse,
      );
      expect(
        general.matchesFilters(
          query: '',
          activeSemester: 4,
          searchScope: AcademicSearchScope.currentSemester,
          selectedBranch: 'CSE',
          subjectFilter: AcademicResource.generalSubjectLabel,
        ),
        isTrue,
      );
    });

    testWidgets('shows Course Cards when 2+ courses exist and drills down cleanly', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 980));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final resources = [
        buildSample(
          id: 'c1',
          title: 'ER Diagrams',
          branch: 'CSE',
          semester: 3,
          subject: 'DBMS',
        ),
        buildSample(
          id: 'c2',
          title: 'SQL Joins',
          branch: 'CSE',
          semester: 3,
          subject: 'DBMS',
        ),
        buildSample(
          id: 'c3',
          title: 'Search Algorithms',
          branch: 'CSE',
          semester: 3,
          subject: 'AI',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: AcademicsScreen(
            initialBranchOverride: 'CSE',
            initialSemesterOverride: 3,
            initialOfflineOverride: false,
            initialResourcesOverride: resources,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Course Cards view shows grouped courses instead of flat files
      expect(find.text('Courses (2)'), findsOneWidget);
      expect(find.text('AI'), findsOneWidget);
      expect(find.text('DBMS'), findsOneWidget);
      expect(find.text('2 resources'), findsOneWidget);
      expect(find.text('ER Diagrams'), findsNothing);

      // Tap DBMS course card -> drills into DBMS resources
      await tester.tap(find.text('DBMS'));
      await tester.pumpAndSettle();
      expect(find.text('ER Diagrams'), findsOneWidget);
      expect(find.text('SQL Joins'), findsOneWidget);
      expect(find.text('Search Algorithms'), findsNothing);

      // Tap Courses back pill -> returns to Course Cards
      await tester.tap(find.widgetWithText(InkWell, 'Courses'));
      await tester.pumpAndSettle();
      expect(find.text('Courses (2)'), findsOneWidget);
      expect(find.text('AI'), findsOneWidget);
    });

    testWidgets('upload screen shows existing course chips or new-course prompt for empty sem', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 980));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // Populated semester: shows existing course chips + New course
      await tester.pumpWidget(
        const MaterialApp(
          home: AcademicsUploadScreen(
            initialBranch: 'CSE',
            initialSemester: 3,
            branches: ['CSE', 'ECE'],
            universityId: 'aditya-university',
            existingSubjects: ['DBMS', 'AI'],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('DBMS'), findsOneWidget);
      expect(find.text('AI'), findsOneWidget);
      expect(find.text('New course'), findsOneWidget);

      // Empty semester: shows new-course prompt without chips
      await tester.pumpWidget(
        const MaterialApp(
          key: ValueKey('empty_sem_upload'),
          home: AcademicsUploadScreen(
            initialBranch: 'CSE',
            initialSemester: 5,
            branches: ['CSE', 'ECE'],
            universityId: 'aditya-university',
            existingSubjects: [],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('New course'), findsNothing);
      expect(
        find.text('Course name (e.g. Operating Systems)'),
        findsOneWidget,
      );
    });

    testWidgets('pasting ID or utopia link in search shows matched resource card across semesters', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 980));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final resources = [
        buildSample(
          id: 'resAlpha123456',
          title: 'Current Sem DBMS',
          branch: 'CSE',
          semester: 3,
          subject: 'DBMS',
        ),
        buildSample(
          id: 'shareDoc987654xyz',
          title: 'Shared Compiler Notes',
          branch: 'CSE',
          semester: 6,
          subject: 'CD',
        ),
      ];

      expect(
        AcademicResource.extractPastedResourceId('utopia://academic/shareDoc987654xyz'),
        'shareDoc987654xyz',
      );
      expect(
        AcademicResource.extractPastedResourceId('shareDoc987654xyz'),
        'shareDoc987654xyz',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: AcademicsScreen(
            initialBranchOverride: 'CSE',
            initialSemesterOverride: 3,
            initialOfflineOverride: false,
            initialResourcesOverride: resources,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        'utopia://academic/shareDoc987654xyz',
      );
      await tester.pumpAndSettle();

      expect(find.text('Matched by ID'), findsOneWidget);
      expect(find.text('Shared Compiler Notes'), findsOneWidget);
    });

    testWidgets('header back returns from course drill-in to course directory before popping route', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 980));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final resources = [
        buildSample(
          id: 'c1',
          title: 'ER Diagrams',
          branch: 'CSE',
          semester: 3,
          subject: 'DBMS',
        ),
        buildSample(
          id: 'c2',
          title: 'Search Algorithms',
          branch: 'CSE',
          semester: 3,
          subject: 'AI',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => AcademicsScreen(
                          initialBranchOverride: 'CSE',
                          initialSemesterOverride: 3,
                          initialOfflineOverride: false,
                          initialResourcesOverride: resources,
                        ),
                      ),
                    );
                  },
                  child: const Text('Open Academics'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Academics'));
      await tester.pumpAndSettle();

      expect(find.text('Courses (2)'), findsOneWidget);
      await tester.tap(find.text('DBMS'));
      await tester.pumpAndSettle();
      expect(find.text('ER Diagrams'), findsOneWidget);

      // Header back icon should return to Courses directory, not exit to Home!
      await tester.tap(find.widgetWithIcon(IconButton, Icons.arrow_back_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Courses (2)'), findsOneWidget);
      expect(find.text('Open Academics'), findsNothing);

      // Second back tap pops out of AcademicsScreen back to home screen
      await tester.tap(find.widgetWithIcon(IconButton, Icons.arrow_back_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Open Academics'), findsOneWidget);
    });

    testWidgets('edit mode pre-populates title, course, notes, tags, and existing file metadata', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 980));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final existingFile = buildSample(
        id: 'edit_file_1',
        title: 'OS Deadlocks PDF',
        branch: 'CSE',
        semester: 4,
        subject: 'Operating Systems',
        type: AcademicResourceType.file,
        tags: const ['Notes', 'Important'],
        description: 'Covers **Bankers** algorithm.',
        fileName: 'deadlocks_v1.pdf',
        fileUrl: 'https://example.com/deadlocks_v1.pdf',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: AcademicsUploadScreen(
            initialBranch: existingFile.branch,
            initialSemester: existingFile.semester,
            branches: const ['CSE', 'ECE'],
            universityId: existingFile.universityId,
            existingSubjects: const ['Operating Systems', 'DBMS'],
            editingResource: existingFile,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Save changes'), findsOneWidget);
      expect(find.text('OS Deadlocks PDF'), findsOneWidget);
      expect(find.text('deadlocks_v1.pdf'), findsOneWidget);
      expect(find.textContaining('Uploaded (tap to replace)'), findsOneWidget);
      expect(find.text('Covers **Bankers** algorithm.'), findsOneWidget);
      expect(find.text('Tags (2)'), findsOneWidget);

      // Edit a text note too
      final existingNote = buildSample(
        id: 'edit_note_1',
        title: 'DBMS Normalization Summary',
        branch: 'CSE',
        semester: 4,
        subject: 'DBMS',
        type: AcademicResourceType.text,
        tags: const ['Notes', 'Sem Exam'],
        description: '# 3NF\nNo transitive dependencies.',
      );

      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('edit_text_note'),
          theme: ThemeData(useMaterial3: true),
          home: AcademicsUploadScreen(
            initialBranch: existingNote.branch,
            initialSemester: existingNote.semester,
            branches: const ['CSE', 'ECE'],
            universityId: existingNote.universityId,
            existingSubjects: const ['Operating Systems', 'DBMS'],
            editingResource: existingNote,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Save changes'), findsOneWidget);
      expect(find.text('DBMS Normalization Summary'), findsOneWidget);
      expect(find.text('# 3NF\nNo transitive dependencies.'), findsOneWidget);
    });
  });

  group('Academic sharing UI, friends-only list, and File ID copy/search', () {
    test('extractPastedResourceId handles raw IDs, ID prefixes, and URIs', () {
      expect(
        AcademicResource.extractPastedResourceId('resShare77889900'),
        'resShare77889900',
      );
      expect(
        AcademicResource.extractPastedResourceId('ID: resShare77889900'),
        'resShare77889900',
      );
      expect(
        AcademicResource.extractPastedResourceId('utopia://academic/resShare77889900'),
        'resShare77889900',
      );
      expect(
        AcademicResource.extractPastedResourceId('https://utopia.app/academic/resShare77889900'),
        'resShare77889900',
      );
      expect(AcademicResource.extractPastedResourceId('os notes'), isNull);
    });

    testWidgets('detail screen copies File ID and Academics search finds it', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      String? clipboardText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardText = (call.arguments as Map)['text'] as String?;
        } else if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': clipboardText};
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final targetResource = buildSample(
        id: 'fileCopyId998877',
        title: 'Distributed Systems Unit 4',
        branch: 'ECE',
        semester: 6,
        subject: 'DS',
        type: AcademicResourceType.text,
        description: 'Consensus notes.',
      );
      final currentSemResource = buildSample(
        id: 'currSem112233',
        title: 'Sem 3 Algorithms',
        branch: 'CSE',
        semester: 3,
        subject: 'DAA',
        type: AcademicResourceType.text,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: AcademicResourceDetailScreen(
            resource: targetResource,
            isOfflineMode: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('File ID: fileCopyId998877'), findsOneWidget);
      await tester.tap(find.text('Copy ID'));
      await tester.pump();
      expect(clipboardText, 'fileCopyId998877');
      expect(find.text('Copied'), findsOneWidget);

      // Pump past the 2-second copied timer before disposing widget
      await tester.pump(const Duration(seconds: 3));

      // Search copied ID in AcademicsScreen (different sem & branch) -> pops up!
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('academics_id_lookup_after_copy'),
          theme: ThemeData(useMaterial3: true),
          home: AcademicsScreen(
            initialBranchOverride: 'CSE',
            initialSemesterOverride: 3,
            initialOfflineOverride: false,
            initialResourcesOverride: [currentSemResource, targetResource],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), clipboardText!);
      await tester.pumpAndSettle();

      expect(find.text('Matched by ID'), findsOneWidget);
      expect(find.text('Distributed Systems Unit 4'), findsOneWidget);
    });

    testWidgets('AcademicShareSheet shows friends only, supports search, copy ID, campus share, DM send, and keyboard inset', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 860));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      String? clipboardText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final resource = buildSample(
        id: 'shareSheetRes42',
        title: 'Compiler Design Mid-1 Notes',
        branch: 'CSE',
        semester: 6,
        subject: 'CD',
        type: AcademicResourceType.file,
      );

      final sentTo = <String>[];
      var sharedToCampus = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(
            body: AcademicShareSheet(
              resource: resource,
              currentUidOverride: 'me_uid',
              friendsStreamOverride: Stream.value([
                {
                  'uid': 'me_uid',
                  'displayName': 'Myself',
                  'branch': 'CSE',
                },
                {
                  'uid': 'friend_1',
                  'displayName': 'Aarav Sharma',
                  'branch': 'CSE',
                },
                {
                  'uid': 'friend_2',
                  'displayName': 'Diya Nair',
                  'branch': 'ECE',
                },
              ]),
              onSendToFriendOverride: (uid, name) async {
                sentTo.add(uid);
              },
              onShareToCampusChatOverride: () async {
                sharedToCampus = true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Shows Friends-only badge and excludes self
      expect(find.text('Friends only'), findsOneWidget);
      expect(find.text('Aarav Sharma'), findsOneWidget);
      expect(find.text('Diya Nair'), findsOneWidget);
      expect(find.text('Myself'), findsNothing);

      // Copy File ID inside share sheet
      expect(find.text('ID: shareSheetRes42'), findsOneWidget);
      await tester.tap(find.text('Copy ID'));
      await tester.pump();
      expect(clipboardText, 'shareSheetRes42');
      expect(find.text('Copied'), findsOneWidget);

      // Share to Campus Chat
      await tester.tap(find.text('Share to Campus Chat'));
      await tester.pumpAndSettle();
      expect(sharedToCampus, isTrue);
      expect(find.text('Shared to Campus Chat'), findsOneWidget);

      // Search friends narrows list cleanly
      await tester.enterText(
        find.widgetWithText(TextField, 'Search friends...'),
        'diya',
      );
      await tester.pumpAndSettle();
      expect(find.text('Diya Nair'), findsOneWidget);
      expect(find.text('Aarav Sharma'), findsNothing);

      // Send to filtered friend
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      expect(sentTo, ['friend_2']);
      expect(find.text('Sent'), findsOneWidget);

      // Empty state when search has no matching friends
      await tester.enterText(
        find.widgetWithText(TextField, 'Search friends...'),
        'nonexistent',
      );
      await tester.pumpAndSettle();
      expect(find.text('No friends match "nonexistent"'), findsOneWidget);

      // Clear search button restores friends
      await tester.tap(find.text('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Aarav Sharma'), findsOneWidget);

      // Simulate open soft keyboard viewInsets -> no overflow
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Pump past the 2-second copied timer
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('PC desktop Academics detail & upload layout tests', () {
    testWidgets('PC desktop detail screen groups operations, attachment card, and reference panel cleanly', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final tmpDir = Directory.systemTemp.createTempSync('utopia_pc_detail_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));
      final imgFile = File('${tmpDir.path}/courses.png');
      imgFile.writeAsBytesSync(Uint8List.fromList([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
        0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
        0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
        0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
        0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
        0x42, 0x60, 0x82,
      ]));

      final resource = buildSample(
        id: 'pcDetailRes123',
        title: 'Semester 4 Courses',
        type: AcademicResourceType.image,
        fileName: 'scaled_1000282461.jpg',
        fileExtension: 'jpg',
        fileUrl: 'https://example.com/scaled_1000282461.jpg',
        localFilePath: imgFile.path,
        isDownloadedLocally: true,
        tags: const ['academics'],
      ).copyWith(fileSizeBytes: 175820);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: AcademicResourceDetailScreen(
            resource: resource,
            isOfflineMode: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Semester 4 Courses'), findsOneWidget);
      expect(find.text('View Fullscreen'), findsOneWidget);
      expect(find.text('scaled_1000282461.jpg'), findsOneWidget);
      expect(find.text('File ID: pcDetailRes123'), findsOneWidget);
      expect(find.text('Copy ID'), findsOneWidget);
      expect(find.text('#academics'), findsOneWidget);
      expect(find.byType(ZoomableImageView), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PC desktop upload composer uses 2-column sidebar layout with Destination, Browse, and wrapped Tags', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: const AcademicsUploadScreen(
            initialBranch: 'Mechanical Engg',
            initialSemester: 4,
            branches: ['CSE', 'Mechanical Engg'],
            universityId: 'aditya-university',
            existingSubjects: ['2025-2029'],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Destination'), findsOneWidget);
      expect(find.text('Change'), findsOneWidget);
      expect(find.text('Browse'), findsOneWidget);
      expect(find.text('Choose file icon (Google Icons)'), findsOneWidget);
      expect(find.text('Pick icon'), findsOneWidget);
      expect(find.text('Choose a file'), findsOneWidget);
      expect(find.text('Publish to Sem 4'), findsOneWidget);
      expect(find.text('#Cheat Sheet'), findsOneWidget);
      expect(find.text('+ Add note'), findsOneWidget);

      // Change destination via right sidebar Change button
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
      expect(find.text('Publish to'), findsOneWidget);
      await tester.tap(find.text('Sem 5'));
      await tester.pumpAndSettle();
      expect(find.text('Publish to Sem 5'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:utopia_app/models/academic_resource_model.dart';
import 'package:utopia_app/screens/academic_resource_detail_screen.dart';
import 'package:utopia_app/services/link_metadata_service.dart';
import 'package:utopia_app/widgets/academics_widgets.dart';
import 'package:utopia_app/widgets/minimal_media_viewers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  // 1x1 transparent PNG bytes for deterministic offline image page rendering.
  final samplePng = Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
    0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
    0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
    0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
    0x42, 0x60, 0x82,
  ]);

  group('Academics neat URL previews', () {
    test('youtubeThumbnailFallback extracts thumbnails for watch, short, and live URLs', () {
      expect(
        LinkMetadataService.youtubeThumbnailFallback(
          'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        ),
        'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg',
      );
      expect(
        LinkMetadataService.youtubeThumbnailFallback(
          'https://youtu.be/abc123XYZ09',
        ),
        'https://i.ytimg.com/vi/abc123XYZ09/hqdefault.jpg',
      );
      expect(
        LinkMetadataService.youtubeThumbnailFallback(
          'https://drive.google.com/file/d/12345/view',
        ),
        isNull,
      );
    });

    testWidgets('AcademicLinkPreviewCard renders rich metadata neatly', (tester) async {
      const url = 'https://docs.flutter.dev/get-started/install';
      LinkMetadataService.instance.seedCache(
        const LinkPreviewData(
          url: url,
          host: 'docs.flutter.dev',
          siteName: 'Flutter Docs',
          title: 'Install Flutter SDK',
          description: 'Step-by-step setup guide for Windows, macOS, and Linux.',
        ),
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: AcademicLinkPreviewCard(url: url),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Flutter Docs'), findsOneWidget);
      expect(find.text('Install Flutter SDK'), findsOneWidget);
      expect(
        find.text('Step-by-step setup guide for Windows, macOS, and Linux.'),
        findsOneWidget,
      );
      expect(find.text('docs.flutter.dev/get-started/install'), findsOneWidget);
      expect(find.byIcon(Icons.copy_rounded), findsOneWidget);
    });

    testWidgets('AcademicResourceCard & DetailScreen render neat URL previews', (tester) async {
      const url = 'https://github.com/flutter/flutter';
      LinkMetadataService.instance.seedCache(
        const LinkPreviewData(
          url: url,
          host: 'github.com',
          siteName: 'GitHub',
          title: 'flutter/flutter: Flutter makes it easy to build apps',
          description: 'Cross-platform UI toolkit repository.',
        ),
      );

      final now = DateTime(2026, 12, 24, 12, 0);
      final linkResource = AcademicResource(
        id: 'link_res_1',
        universityId: 'aditya-university',
        branch: 'CSE',
        semester: 4,
        title: 'Flutter Framework Source',
        subject: 'MAD',
        type: AcademicResourceType.link,
        tags: const ['Project'],
        externalUrl: url,
        uploaderUid: 'u1',
        uploaderName: 'Alice',
        createdAt: now,
        updatedAt: now,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AcademicResourceCard(
              resource: linkResource,
              isOfflineMode: false,
              onTap: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Flutter Framework Source'), findsOneWidget);
      expect(find.text('GitHub'), findsOneWidget);
      expect(
        find.text('flutter/flutter: Flutter makes it easy to build apps'),
        findsOneWidget,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: AcademicResourceDetailScreen(
            resource: linkResource,
            isOfflineMode: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AcademicLinkPreviewCard), findsOneWidget);
      expect(
        find.text('Cross-platform UI toolkit repository.'),
        findsOneWidget,
      );
    });
  });

  group('MinimalPdfViewerScreen fullpage, 2-finger zoom, auto-hide, modes & gestures', () {
    testWidgets('renders fullpage with zero corner rounding and supports immediate 2-finger zoom from 1.0x', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: MinimalPdfViewerScreen(
            title: 'OS Full Lecture Notes',
            localPdfPath: '',
            initialPagesOverride: [samplePng, samplePng, samplePng],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Zero rounded ClipRRect on PDF pages & zero padding on ListView
      final listView = tester.widget<ListView>(
        find.descendant(
          of: find.byType(InteractiveViewer),
          matching: find.byType(ListView),
        ),
      );
      expect(listView.padding, EdgeInsets.zero);
      expect(
        find.descendant(
          of: find.byType(InteractiveViewer),
          matching: find.byType(ClipRRect),
        ),
        findsNothing,
      );

      // Immediate 2-finger pinch zoom WITHOUT double-tapping first
      final ivFinder = find.byType(InteractiveViewer);
      final iv = tester.widget<InteractiveViewer>(ivFinder);
      final controller = iv.transformationController!;
      expect(controller.value.getMaxScaleOnAxis(), closeTo(1.0, 0.01));

      final g1 = await tester.startGesture(const Offset(180, 400));
      final g2 = await tester.startGesture(const Offset(220, 400));
      await tester.pump();
      await g1.moveBy(const Offset(-70, 0));
      await g2.moveBy(const Offset(70, 0));
      await tester.pump();
      await g1.up();
      await g2.up();
      await tester.pumpAndSettle();

      expect(controller.value.getMaxScaleOnAxis(), greaterThan(1.3));
      expect(find.byTooltip('Reset zoom'), findsOneWidget);
    });

    testWidgets('opens at normal brightness without bottom bar, preserves page on mode change, and supports G-Drive scrubber & gestures', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: MinimalPdfViewerScreen(
            title: 'DBMS Unit 3',
            localPdfPath: '',
            initialPagesOverride: [samplePng, samplePng, samplePng],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // No distracting bottom bar Sliders
      expect(find.byType(Slider), findsNothing);

      // Zero dark brightness overlay on initial open
      final blackDimContainers = tester.widgetList<Container>(find.byType(Container)).where(
            (c) => c.color != null && c.color!.toARGB32() != Colors.white.toARGB32() && c.color!.r == 0 && c.color!.g == 0 && c.color!.b == 0 && c.color!.a > 0 && c.color!.a < 0.7,
          );
      expect(blackDimContainers, isEmpty);

      // Top bar is visible initially; G-Drive scrubber pill is hidden until scroll
      bool isTopBarVisible() {
        final topOpacity = tester.widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity)).first;
        return topOpacity.opacity == 1.0;
      }

      expect(isTopBarVisible(), isTrue);

      // Slow scroll down (>10px, no fling) auto-hides the top bar and shows G-Drive `1 / 3` pill
      await tester.timedDrag(
        find.byType(InteractiveViewer),
        const Offset(0, -40),
        const Duration(milliseconds: 500),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(isTopBarVisible(), isFalse);
      expect(find.text('1 / 3'), findsOneWidget);

      // Wait for G-Drive pill auto-hide timer (1.5s) to verify it settles
      await tester.pump(const Duration(seconds: 2));

      // Tapping center restores top bar
      await tester.tapAt(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(isTopBarVisible(), isTrue);

      // Scroll to Page 2 using bottom-right corner tap (after hiding top bar)
      await tester.tapAt(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(isTopBarVisible(), isFalse);

      await tester.tapAt(const Offset(370, 760));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Page 2 / 3'), findsOneWidget);
      await tester.pumpAndSettle();

      // Record exact scroll offset on Page 2
      final listView = tester.widget<ListView>(
        find.descendant(
          of: find.byType(InteractiveViewer),
          matching: find.byType(ListView),
        ),
      );
      final scrollOffsetOnPage2 = listView.controller!.offset;
      expect(scrollOffsetOnPage2, greaterThan(150));

      // Switch reading mode via top-left corner tap (Normal -> Night) AND verify Page 2 offset is PRESERVED!
      await tester.tapAt(const Offset(30, 40));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Night mode'), findsOneWidget);
      expect(listView.controller!.offset, closeTo(scrollOffsetOnPage2, 0.5));
      expect(find.text('Page 2 of 3'), findsOneWidget);

      // Cycle reading mode via top-right corner tap (Night -> Comfort) AND verify Page 2 offset is STILL PRESERVED!
      await tester.tapAt(const Offset(370, 40));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Comfort mode'), findsOneWidget);
      expect(listView.controller!.offset, closeTo(scrollOffsetOnPage2, 0.5));

      // Also switch mode via top-bar PopupMenuButton -> Normal and verify Page 2 offset stays intact
      await tester.tapAt(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Reading mode'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Normal').last);
      await tester.pumpAndSettle();
      expect(listView.controller!.offset, closeTo(scrollOffsetOnPage2, 0.5));
      expect(find.text('Page 2 of 3'), findsOneWidget);

      // Hide top bar, test bottom-left corner tap returns to Page 1
      await tester.tapAt(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(30, 760));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Page 1 / 3'), findsOneWidget);
      await tester.pumpAndSettle();

      // Left-edge vertical slide adjusts brightness and shows % HUD
      final brightnessGesture = await tester.startGesture(const Offset(16, 500));
      await brightnessGesture.moveBy(const Offset(0, -160));
      await tester.pump();
      expect(find.text('100%'), findsOneWidget);
      await brightnessGesture.up();

      // Tap center to bring up UI & G-Drive scrubber thumb, then grab & drag thumb directly without teleporting
      await tester.tapAt(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();

      final thumbFinder = find.byKey(const ValueKey('pdf_gdrive_scrubber_thumb'));
      expect(thumbFinder, findsOneWidget);
      final thumbCenter = tester.getCenter(thumbFinder);
      final scrubGesture = await tester.startGesture(thumbCenter);
      await tester.pump();
      // Grabbing thumb at current spot must NOT teleport page
      expect(find.text('1 / 3'), findsOneWidget);

      await scrubGesture.moveBy(const Offset(0, 540));
      await tester.pump();
      expect(find.text('3 / 3'), findsOneWidget);
      expect(listView.controller!.offset, closeTo(listView.controller!.position.maxScrollExtent, 20));
      await scrubGesture.up();

      // Advance timers so transient HUD timers settle cleanly
      await tester.pump(const Duration(seconds: 2));
    });
  });
}

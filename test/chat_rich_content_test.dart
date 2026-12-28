import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:utopia_app/services/link_metadata_service.dart';
import 'package:utopia_app/widgets/chat_rich_content.dart';
import 'package:utopia_app/widgets/m3_expressive_shape_loader.dart';

void main() {
  group('LinkMetadataService.extractLinks', () {
    test('extracts https, http, and www links and trims trailing punctuation', () {
      const msg =
          'Check https://flutter.dev/docs, and also www.dart.dev/guides! '
          '(See http://example.org/test_(1)).';
      final links = LinkMetadataService.extractLinks(msg);

      expect(links.length, 3);
      expect(links[0].url, 'https://flutter.dev/docs');
      expect(links[1].url, 'https://www.dart.dev/guides');
      expect(links[2].url, 'http://example.org/test_(1)');
    });

    test('returns empty list when no valid URL exists', () {
      expect(LinkMetadataService.extractLinks('hello campus!'), isEmpty);
      expect(LinkMetadataService.extractLinks('just www.nothing'), isNotEmpty);
      expect(LinkMetadataService.normalizeUrl('not a url'), isNull);
    });

    test('formats host and path cleanly', () {
      expect(
        LinkMetadataService.displayHost('https://www.github.com/flutter/flutter'),
        'github.com',
      );
      expect(
        LinkMetadataService.displayPathSummary('https://github.com/flutter/flutter'),
        '/flutter/flutter',
      );
    });
  });

  group('ChatAdaptiveMetrics & groupedChatBubbleRadius', () {
    testWidgets('scales bubble and media widths across phone and desktop', (
      tester,
    ) async {
      late ChatAdaptiveMetrics phoneMetrics;
      late ChatAdaptiveMetrics desktopMetrics;

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(375, 812)),
          child: Builder(
            builder: (context) {
              phoneMetrics = ChatAdaptiveMetrics.fromConstraints(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(1280, 800)),
          child: Builder(
            builder: (context) {
              desktopMetrics = ChatAdaptiveMetrics.fromConstraints(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(phoneMetrics.isDesktop, isFalse);
      expect(phoneMetrics.maxBubbleWidth, lessThan(320));
      expect(desktopMetrics.isDesktop, isTrue);
      expect(desktopMetrics.maxContentWidth, 860.0);
      expect(desktopMetrics.maxBubbleWidth, lessThanOrEqualTo(520.0));
      expect(desktopMetrics.maxMediaWidth, lessThanOrEqualTo(360.0));
    });

    test('computes symmetric standalone and grouped bubble corners', () {
      final standalone = groupedChatBubbleRadius(
        isMe: true,
        isGroupedAbove: false,
        isGroupedBelow: false,
      );
      expect(standalone.topLeft.x, 20);
      expect(standalone.topRight.x, 20);
      expect(standalone.bottomLeft.x, 20);
      expect(standalone.bottomRight.x, 20);

      final groupedMiddle = groupedChatBubbleRadius(
        isMe: false,
        isGroupedAbove: true,
        isGroupedBelow: true,
      );
      expect(groupedMiddle.topLeft.x, 6);
      expect(groupedMiddle.bottomLeft.x, 6);
      expect(groupedMiddle.topRight.x, 20);
      expect(groupedMiddle.bottomRight.x, 20);
    });
  });

  group('ChatLinkedText widget', () {
    testWidgets('renders plain text and clickable link spans cleanly', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ChatLinkedText(
              text: 'Notes at https://example.com/notes today',
              style: TextStyle(fontSize: 14, color: Colors.black),
              linkColor: Colors.blue,
            ),
          ),
        ),
      );

      final richText = tester.widget<RichText>(find.byType(RichText));
      final outerSpan = richText.text as TextSpan;
      final innerSpan = outerSpan.children!.first as TextSpan;
      expect(innerSpan.children?.length, 3);
      expect(
        (innerSpan.children![1] as TextSpan).text,
        'https://example.com/notes',
      );
      expect((innerSpan.children![1] as TextSpan).recognizer, isNotNull);
    });
  });

  group('ChatBorderlessImageBubble optimistic upload UI', () {
    testWidgets('shows loading animation and clock icon badge while uploading', (
      tester,
    ) async {
      final tempDir = Directory.systemTemp.createTempSync('utopia_img_test_');
      final imageFile = File('${tempDir.path}/sample.png');
      // Minimal valid 1x1 transparent PNG
      imageFile.writeAsBytesSync(<int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
        0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
        0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
        0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
        0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
      ]);

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ChatBorderlessImageBubble(
                imageUrl: '',
                localFile: imageFile,
                heroTag: 'test_hero_upload',
                isMe: true,
                bubbleRadius: BorderRadius.circular(20),
                maxWidth: 280,
                maxHeight: 280,
                caption: '',
                isDarkTheme: false,
                isUploading: true,
                uploadProgress: 0.45,
                overlayBadge: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('8:30 PM'),
                    SizedBox(width: 4),
                    Icon(Icons.schedule_rounded, size: 12),
                  ],
                ),
                onTap: () {},
              ),
            ),
          ),
        );

        await tester.pump();

        expect(find.byType(Image), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.byType(M3ExpressiveShapeLoader), findsOneWidget);
        expect(find.byIcon(Icons.schedule_rounded), findsOneWidget);
        expect(find.text('8:30 PM'), findsOneWidget);
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });

    testWidgets('shows retry and remove actions when uploadError is set', (
      tester,
    ) async {
      final tempDir = Directory.systemTemp.createTempSync('utopia_img_err_');
      final imageFile = File('${tempDir.path}/sample.png');
      imageFile.writeAsBytesSync(<int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
        0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
        0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
        0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
        0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
      ]);

      var retried = false;
      var removed = false;

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ChatBorderlessImageBubble(
                imageUrl: '',
                localFile: imageFile,
                heroTag: 'test_hero_error',
                isMe: true,
                bubbleRadius: BorderRadius.circular(20),
                maxWidth: 280,
                maxHeight: 280,
                caption: 'Test caption',
                isDarkTheme: false,
                uploadError: 'Network error',
                onRetryUpload: () => retried = true,
                onRemoveUpload: () => removed = true,
                onTap: () {},
              ),
            ),
          ),
        );

        await tester.pump();

        expect(find.text('Retry'), findsOneWidget);
        expect(find.text('Remove'), findsOneWidget);
        expect(find.text('Test caption'), findsOneWidget);

        await tester.tap(find.text('Retry'));
        await tester.tap(find.text('Remove'));
        expect(retried, isTrue);
        expect(removed, isTrue);
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });
  });
}

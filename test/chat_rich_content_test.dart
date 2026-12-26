import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:utopia_app/services/link_metadata_service.dart';
import 'package:utopia_app/widgets/chat_rich_content.dart';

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
}

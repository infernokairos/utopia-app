import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:utopia_app/services/uni_chat_service.dart';
import 'package:utopia_app/widgets/chat_media_picker.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('UniChatService ownership and unsend rules', () {
    test('allows only exact matching non-AI sender to own a message', () {
      expect(
        UniChatService.isOwnMessage({'senderId': 'user_1'}, 'user_1'),
        isTrue,
      );
      expect(
        UniChatService.isOwnMessage({'senderId': 'user_2'}, 'user_1'),
        isFalse,
      );
      expect(
        UniChatService.isOwnMessage({'senderId': ''}, ''),
        isFalse,
      );
      expect(
        UniChatService.isOwnMessage({'senderId': 'user_1', 'isLuna': true}, 'user_1'),
        isFalse,
      );
      expect(
        UniChatService.isOwnMessage({'senderId': 'user_1', 'isAi': true}, 'user_1'),
        isFalse,
      );
      expect(
        UniChatService.isOwnMessage({'senderId': 'luna_ai'}, 'luna_ai'),
        isFalse,
      );
      expect(
        UniChatService.isOwnMessage(
          {'senderId': 'user_1', 'isAnonymous': true},
          'user_1',
        ),
        isTrue,
      );
    });
  });

  group('UniChatService anonymous messaging rules', () {
    test('detects anonymous human messages and excludes AI messages', () {
      expect(
        UniChatService.isAnonymousMessage({'isAnonymous': true, 'senderId': 'u1'}),
        isTrue,
      );
      expect(
        UniChatService.isAnonymousMessage({'isAnonymous': false, 'senderId': 'u1'}),
        isFalse,
      );
      expect(
        UniChatService.isAnonymousMessage({'senderId': 'u1'}),
        isFalse,
      );
      expect(
        UniChatService.isAnonymousMessage(
          {'isAnonymous': true, 'isLuna': true, 'senderId': 'u1'},
        ),
        isFalse,
      );
      expect(
        UniChatService.isAnonymousMessage(
          {'isAnonymous': true, 'isAi': true, 'senderId': 'u1'},
        ),
        isFalse,
      );
      expect(
        UniChatService.isAnonymousMessage(
          {'isAnonymous': true, 'senderId': 'luna_ai'},
        ),
        isFalse,
      );
    });

    test('builds anonymous message payload without leaking name, email, or photo', () {
      final payload = UniChatService.buildMessageBasePayload(
        senderId: 'uid_secret',
        senderName: 'John Doe',
        senderEmail: 'john@campus.edu',
        senderPhotoUrl: 'https://example.com/avatar.png',
        isAnonymous: true,
      );

      expect(payload['senderId'], 'uid_secret');
      expect(payload['senderName'], UniChatService.anonymousDisplayName);
      expect(payload['isAnonymous'], isTrue);
      expect(payload.containsKey('senderEmail'), isFalse);
      expect(payload.containsKey('senderPhotoUrl'), isFalse);
      expect(payload['views'], ['uid_secret']);
      expect(payload['viewCount'], 1);
    });

    test('builds public message payload with sender metadata intact', () {
      final payload = UniChatService.buildMessageBasePayload(
        senderId: 'uid_1',
        senderName: 'Jane Doe',
        senderEmail: 'jane@campus.edu',
        senderPhotoUrl: 'https://example.com/jane.png',
        isAnonymous: false,
      );

      expect(payload['senderId'], 'uid_1');
      expect(payload['senderName'], 'Jane Doe');
      expect(payload['senderEmail'], 'jane@campus.edu');
      expect(payload['senderPhotoUrl'], 'https://example.com/jane.png');
      expect(payload.containsKey('isAnonymous'), isFalse);
    });

    test('uses provided local timestamp for instant optimistic ordering', () {
      final ts = Timestamp.fromMillisecondsSinceEpoch(1700000000000);
      final payload = UniChatService.buildMessageBasePayload(
        senderId: 'uid_1',
        senderName: 'Jane Doe',
        senderEmail: 'jane@campus.edu',
        isAnonymous: false,
        timestamp: ts,
      );

      expect(payload['timestamp'], ts);
    });

    test('redacts target sender name and id when replying to an anonymous message', () {
      final reply = UniChatService.buildReplyPayload(
        targetMessageId: 'msg_99',
        targetData: {
          'senderId': 'uid_hidden',
          'senderName': 'Should Not Leak',
          'isAnonymous': true,
          'text': 'Anonymous thought',
        },
      );

      expect(reply['id'], 'msg_99');
      expect(reply['senderName'], UniChatService.anonymousDisplayName);
      expect(reply['senderId'], '');
      expect(reply['isAnonymous'], isTrue);
      expect(reply['text'], 'Anonymous thought');
    });

    test('preserves sender name and id when replying to a public message', () {
      final reply = UniChatService.buildReplyPayload(
        targetMessageId: 'msg_100',
        targetData: {
          'senderId': 'uid_public',
          'senderName': 'Alex',
          'text': 'Hello!',
        },
      );

      expect(reply['id'], 'msg_100');
      expect(reply['senderName'], 'Alex');
      expect(reply['senderId'], 'uid_public');
      expect(reply.containsKey('isAnonymous'), isFalse);
    });
  });

  group('UniChatService reporting and 5+ auto-hide rules', () {
    test('tracks unique reporters and keeps message visible under 5 reports', () {
      final msg = <String, dynamic>{
        'senderId': 'author_1',
        'text': 'Hello campus',
      };

      for (var i = 1; i <= 4; i++) {
        final update = UniChatService.buildReportUpdate(
          data: msg,
          uid: 'reporter_$i',
          reason: 'Spam or scam',
        );
        expect(update, isNotNull);
        expect(update!['reportCount'], i);
        expect(update.containsKey('isHidden'), isFalse);

        // Apply incremental state as Firestore would
        msg['reportedBy'] = update['reportedBy'];
        msg['reportCount'] = update['reportCount'];
        msg['reportsByUser'] = update['reportsByUser'];

        expect(UniChatService.isMessageHidden(msg), isFalse);
      }
    });

    test('prevents duplicate reports from the same user', () {
      final msg = <String, dynamic>{
        'senderId': 'author_1',
        'reportedBy': ['reporter_1'],
        'reportCount': 1,
      };

      expect(UniChatService.hasUserReported(msg, 'reporter_1'), isTrue);
      expect(UniChatService.hasUserReported(msg, 'reporter_2'), isFalse);

      final duplicateUpdate = UniChatService.buildReportUpdate(
        data: msg,
        uid: 'reporter_1',
        reason: 'Spam or scam',
      );
      expect(duplicateUpdate, isNull);
    });

    test('immediately hides message when reports reach 5 without deleting', () {
      final msg = <String, dynamic>{
        'senderId': 'author_1',
        'reportedBy': ['u1', 'u2', 'u3', 'u4'],
        'reportCount': 4,
      };

      final fifthUpdate = UniChatService.buildReportUpdate(
        data: msg,
        uid: 'u5',
        reason: 'Harassment or bullying',
        details: 'Abusive message',
      );

      expect(fifthUpdate, isNotNull);
      expect(fifthUpdate!['reportCount'], 5);
      expect(fifthUpdate['isHidden'], isTrue);
      expect(fifthUpdate['hiddenReason'], 'community_reports');

      msg.addAll(fifthUpdate);
      expect(UniChatService.isMessageHidden(msg), isTrue);
    });

    test('treats messages with 5+ reports or isHidden flag as hidden', () {
      expect(UniChatService.isMessageHidden({'isHidden': true}), isTrue);
      expect(UniChatService.isMessageHidden({'reportCount': 5}), isTrue);
      expect(UniChatService.isMessageHidden({'reportCount': 7}), isTrue);
      expect(
        UniChatService.isMessageHidden({
          'reportedBy': ['a', 'b', 'c', 'd', 'e'],
        }),
        isTrue,
      );
      expect(UniChatService.isMessageHidden({'reportCount': 4}), isFalse);
    });
  });

  group('ChatMediaPickerSheet UI', () {
    testWidgets('renders GIFs and Stickers tabs and excludes Emoji section', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatMediaPickerSheet(
              onSelectGif: (_) {},
              onSelectSticker: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('GIFs'), findsOneWidget);
      expect(find.text('Stickers'), findsOneWidget);
      expect(find.text('Search GIFs...'), findsOneWidget);
      expect(find.text('Emoji'), findsNothing);
      expect(find.text('Search emojis...'), findsNothing);
    });
  });
}

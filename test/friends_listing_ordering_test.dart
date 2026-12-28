import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:utopia_app/screens/friends_screen.dart';
import 'package:utopia_app/services/chat_service.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('ChatService.mergeChatsWithLocalOverrides', () {
    test('immediately surfaces a newly messaged chat not yet in Firestore snapshot', () {
      final sentAt = Timestamp.fromMillisecondsSinceEpoch(1700000500000);
      final merged = ChatService.mergeChatsWithLocalOverrides(
        const {},
        {
          'me_zara': {
            'participants': ['me', 'zara'],
            'lastMessage': 'Hey Zara!',
            'lastMessageRaw': 'Hey Zara!',
            'lastMessageSenderId': 'me',
            'lastMessageRead': false,
            'lastMessageTime': sentAt,
            'unreadCount_me': 0,
            '_seq': 1,
          },
        },
      );

      expect(merged.containsKey('me_zara'), isTrue);
      expect(merged['me_zara']!['lastMessage'], 'Hey Zara!');
      expect(
        ChatService.extractLastMessageTimeMillis(merged['me_zara']),
        1700000500000,
      );
      expect(merged['me_zara']!.containsKey('_seq'), isFalse);
    });

    test('updates existing chat preview and time when local message is newer', () {
      final older = Timestamp.fromMillisecondsSinceEpoch(1700000100000);
      final newer = Timestamp.fromMillisecondsSinceEpoch(1700000900000);
      final merged = ChatService.mergeChatsWithLocalOverrides(
        {
          'alice_me': {
            'participants': ['alice', 'me'],
            'lastMessage': 'Old message',
            'lastMessageTime': older,
          },
        },
        {
          'alice_me': {
            'participants': ['alice', 'me'],
            'lastMessage': 'Just sent!',
            'lastMessageTime': newer,
            'lastMessageSenderId': 'me',
            '_seq': 2,
          },
        },
      );

      expect(merged['alice_me']!['lastMessage'], 'Just sent!');
      expect(
        ChatService.extractLastMessageTimeMillis(merged['alice_me']),
        1700000900000,
      );
    });

    test('does not overwrite a newer remote message with an older local override', () {
      final newerRemote = Timestamp.fromMillisecondsSinceEpoch(1700001000000);
      final olderLocal = Timestamp.fromMillisecondsSinceEpoch(1700000200000);
      final merged = ChatService.mergeChatsWithLocalOverrides(
        {
          'bob_me': {
            'participants': ['bob', 'me'],
            'lastMessage': 'New reply from Bob',
            'lastMessageTime': newerRemote,
          },
        },
        {
          'bob_me': {
            'participants': ['bob', 'me'],
            'lastMessage': 'My older message',
            'lastMessageTime': olderLocal,
            '_seq': 3,
          },
        },
      );

      expect(merged['bob_me']!['lastMessage'], 'New reply from Bob');
      expect(
        ChatService.extractLastMessageTimeMillis(merged['bob_me']),
        1700001000000,
      );
    });

    test('applies read-only update without reverting newer incoming messages', () {
      final merged = ChatService.mergeChatsWithLocalOverrides(
        {
          'bob_me': {
            'participants': ['bob', 'me'],
            'lastMessage': 'Latest',
            'lastMessageTime': Timestamp.fromMillisecondsSinceEpoch(1700000500000),
            'unreadCount_me': 2,
            'lastMessageRead': false,
          },
        },
        {
          'bob_me': {
            '_readOnlyUpdate': true,
            '_readUid': 'me',
            '_readSyncTimeMillis': 1700000600000,
            'unreadCount_me': 0,
            'lastMessageRead': true,
          },
        },
      );

      expect(merged['bob_me']!['unreadCount_me'], 0);
      expect(merged['bob_me']!['lastMessageRead'], isTrue);
    });

    test('applies clearChatHistory override until a newer message arrives', () {
      final cleared = ChatService.mergeChatsWithLocalOverrides(
        {
          'alice_me': {
            'participants': ['alice', 'me'],
            'lastMessage': 'Old text',
            'lastMessageTime': Timestamp.fromMillisecondsSinceEpoch(1700000100000),
          },
        },
        {
          'alice_me': {
            '_clearedAtMillis': 1700000200000,
          },
        },
      );

      expect(cleared['alice_me']!['lastMessage'], '');
      expect(
        ChatService.extractLastMessageTimeMillis(cleared['alice_me']),
        isNull,
      );

      final withNewerMsg = ChatService.mergeChatsWithLocalOverrides(
        {
          'alice_me': {
            'participants': ['alice', 'me'],
            'lastMessage': 'Brand new',
            'lastMessageTime': Timestamp.fromMillisecondsSinceEpoch(1700000300000),
          },
        },
        {
          'alice_me': {
            '_clearedAtMillis': 1700000200000,
          },
        },
      );

      expect(withNewerMsg['alice_me']!['lastMessage'], 'Brand new');
    });
  });

  group('ChatService.rankChatsByLatestMessage & FriendsScreen.sortFriendUsers', () {
    test('ranks chats strictly by latest message timestamp descending', () {
      final ranks = ChatService.rankChatsByLatestMessage(
        {
          'alice_me': {
            'participants': ['alice', 'me'],
            'lastMessageTime': Timestamp.fromMillisecondsSinceEpoch(1000),
          },
          'zara_me': {
            'participants': ['me', 'zara'],
            'lastMessageTime': Timestamp.fromMillisecondsSinceEpoch(5000),
          },
          'bob_me': {
            'participants': ['bob', 'me'],
            'lastMessageTime': 3000,
          },
        },
        'me',
      );

      expect(ranks['zara'], 0);
      expect(ranks['bob'], 1);
      expect(ranks['alice'], 2);
    });

    test('orders friends by latest timed message first, then alphabetical for unmessaged', () {
      final friends = [
        {'uid': 'u1', 'displayName': 'Alice'},
        {'uid': 'u2', 'displayName': 'Charlie'},
        {'uid': 'u3', 'displayName': 'Bob'},
        {'uid': 'u4', 'displayName': 'Zara'},
      ];

      // Initially no chats -> alphabetical: Alice, Bob, Charlie, Zara
      final initialSorted = FriendsScreen.sortFriendUsers(
        friends,
        (_) => null,
      );
      expect(
        initialSorted.map((u) => u['displayName']).toList(),
        ['Alice', 'Bob', 'Charlie', 'Zara'],
      );

      // After messaging Zara (latest) and Charlie (older), Zara & Charlie move up
      final times = <String, int?>{
        'u4': 1700000900000, // Zara - newest
        'u2': 1700000500000, // Charlie - older
      };
      final dynamicSorted = FriendsScreen.sortFriendUsers(
        friends,
        (uid) => times[uid],
      );
      expect(
        dynamicSorted.map((u) => u['displayName']).toList(),
        ['Zara', 'Charlie', 'Alice', 'Bob'],
      );

      // Messaging Alice later moves Alice above Zara
      times['u1'] = 1700001200000;
      final afterAliceMsg = FriendsScreen.sortFriendUsers(
        friends,
        (uid) => times[uid],
      );
      expect(
        afterAliceMsg.map((u) => u['displayName']).toList(),
        ['Alice', 'Zara', 'Charlie', 'Bob'],
      );
    });
  });
}

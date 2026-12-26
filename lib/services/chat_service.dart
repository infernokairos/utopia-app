import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../models/saved_file_model.dart';
import 'notification_service.dart';

class ChatService {
  static final ChatService _instance = ChatService._internal();
  factory ChatService() => _instance;
  ChatService._internal();

  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  DateTime? _lastPresenceUpdateAt;
  String? _lastPresenceUid;

  String chatIdFor(String uidA, String uidB) {
    final ids = [uidA.trim(), uidB.trim()]..sort();
    return '${ids.first}_${ids.last}';
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> usersStream() {
    return _firestore.collection('users').orderBy('displayName').snapshots();
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> messagesStream(String chatId) {
    return _firestore
        .collection('chats')
        .doc(chatId)
        .collection('messages')
        .orderBy('timestamp', descending: true)
        .snapshots();
  }

  Stream<Map<String, Map<String, dynamic>>> recentChatsStream() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || uid.isEmpty) {
      return Stream<Map<String, Map<String, dynamic>>>.value(const {});
    }

    return _firestore
        .collection('chats')
        .where('participants', arrayContains: uid)
        .snapshots()
        .map((snapshot) {
          final data = <String, Map<String, dynamic>>{};
          for (final doc in snapshot.docs) {
            data[doc.id] = doc.data();
          }
          return data;
        });
  }

  Stream<Map<String, int>> recentChatRanksStream() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || uid.isEmpty) {
      return Stream<Map<String, int>>.value(const {});
    }

    return _firestore
        .collection('chats')
        .where('participants', arrayContains: uid)
        .snapshots()
        .map((snapshot) {
          final docs = [...snapshot.docs];
          docs.sort((a, b) {
            final timeA = a.data()['lastMessageTime'] as Timestamp?;
            final timeB = b.data()['lastMessageTime'] as Timestamp?;
            if (timeA != null && timeB != null) {
              return timeB.compareTo(timeA);
            }
            if (timeA != null) {
              return -1;
            }
            if (timeB != null) {
              return 1;
            }
            return a.id.compareTo(b.id);
          });

          final ranks = <String, int>{};
          for (var index = 0; index < docs.length; index++) {
            final participants =
                (docs[index].data()['participants'] as List<dynamic>? ??
                        const [])
                    .map((value) => value.toString())
                    .toList();
            final otherUid = participants.firstWhere(
              (participant) => participant != uid,
              orElse: () => '',
            );
            if (otherUid.isNotEmpty) {
              ranks[otherUid] = index;
            }
          }
          return ranks;
        });
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> chatStream(String chatId) {
    return _firestore.collection('chats').doc(chatId).snapshots();
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> userStream(String uid) {
    return _firestore.collection('users').doc(uid).snapshots();
  }

  Stream<int> unreadCountStream() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || uid.isEmpty) {
      return Stream<int>.value(0);
    }

    return _firestore
        .collection('chats')
        .where('participants', arrayContains: uid)
        .snapshots()
        .map((snapshot) {
          var total = 0;
          for (final doc in snapshot.docs) {
            final value = doc.data()['unreadCount_$uid'];
            if (value is int) {
              total += value;
            }
          }
          return total;
        });
  }

  Future<void> syncCurrentUserProfile({String? displayName}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return;
    }

    try {
      await _firestore.collection('users').doc(user.uid).set({
        'displayName': displayName ?? user.displayName ?? '',
        'email': user.email ?? '',
        'photoUrl': user.photoURL,
        'lastSeen': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      rethrow;
    }
  }

  Future<void> touchPresence({bool force = false}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return;
    }

    final now = DateTime.now();
    final sameUser = _lastPresenceUid == user.uid;
    final recentlyUpdated =
        _lastPresenceUpdateAt != null &&
        now.difference(_lastPresenceUpdateAt!) < const Duration(minutes: 1);
    if (!force && sameUser && recentlyUpdated) {
      return;
    }

    try {
      await _firestore.collection('users').doc(user.uid).set({
        'displayName': user.displayName ?? '',
        'email': user.email ?? '',
        'photoUrl': user.photoURL,
        'lastSeen': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      _lastPresenceUid = user.uid;
      _lastPresenceUpdateAt = now;
    } catch (e) {
      rethrow;
    }
  }

  String _buildPreviewText({
    required String text,
    String? mediaUrl,
    String? mediaType,
    String? fileName,
  }) {
    final trimmed = text.trim();
    final isMedia = mediaUrl != null && mediaUrl.isNotEmpty;
    if (!isMedia) return trimmed;

    switch (mediaType) {
      case 'gif':
        return '👾 GIF';
      case 'sticker':
        return '🎨 Sticker';
      case 'image':
        return trimmed.isNotEmpty ? '📷 $trimmed' : '📷 Photo';
      case 'file':
        final cleanName = (fileName ?? '').trim();
        return cleanName.isNotEmpty ? '📎 $cleanName' : '📎 File';
      default:
        return trimmed.isNotEmpty ? trimmed : 'Media';
    }
  }

  Future<void> sendMessage({
    required String otherUserId,
    required String text,
    Map<String, dynamic>? replyTo,
    String? mediaUrl,
    String? mediaType,
    String? fileName,
    int? fileSizeBytes,
    String? fileSizeLabel,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    final trimmed = text.trim();
    final isMedia = mediaUrl != null && mediaUrl.isNotEmpty;
    if (user == null || (trimmed.isEmpty && !isMedia)) {
      return;
    }

    final chatId = chatIdFor(user.uid, otherUserId);
    final chatRef = _firestore.collection('chats').doc(chatId);
    final messageRef = chatRef.collection('messages').doc();
    final sentAt = Timestamp.now();
    final previewText = _buildPreviewText(
      text: trimmed,
      mediaUrl: mediaUrl,
      mediaType: mediaType,
      fileName: fileName,
    );

    try {
      final batch = _firestore.batch();
      final messageData = <String, dynamic>{
        'senderId': user.uid,
        'text': isMedia && trimmed.isEmpty ? previewText : trimmed,
        'timestamp': sentAt,
        'read': false,
      };
      if (isMedia) {
        messageData['mediaUrl'] = mediaUrl;
        messageData['mediaType'] = mediaType ?? 'gif';
        if (trimmed.isNotEmpty &&
            (mediaType == 'image' || mediaType == 'file')) {
          messageData['caption'] = trimmed;
        }
      }
      if (fileName != null && fileName.isNotEmpty) {
        messageData['fileName'] = fileName;
      }
      if (fileSizeBytes != null) {
        messageData['fileSizeBytes'] = fileSizeBytes;
      }
      if (fileSizeLabel != null && fileSizeLabel.isNotEmpty) {
        messageData['fileSizeLabel'] = fileSizeLabel;
      }
      if (replyTo != null) {
        messageData['replyTo'] = replyTo;
      }

      batch.set(messageRef, messageData);

      batch.set(chatRef, {
        'participants': [user.uid, otherUserId]..sort(),
        'lastMessageRaw': previewText,
        'lastMessage': previewText,
        'lastMessageSenderId': user.uid,
        'lastMessageRead': false,
        'lastMessageTime': sentAt,
        'unreadCount_${user.uid}': 0,
        'unreadCount_$otherUserId': FieldValue.increment(1),
      }, SetOptions(merge: true));
      await batch.commit();
      debugPrint(
        '[CHAT] Message committed to Firestore: chatId=$chatId, sender=${user.uid}, recipient=$otherUserId, text="$previewText"',
      );
    } catch (e) {
      debugPrint('[CHAT] Error in sendMessage: $e');
      rethrow;
    }
  }

  Future<void> sendMedia({
    required String otherUserId,
    required String mediaUrl,
    required String mediaType,
    String? caption,
    String? fileName,
    int? fileSizeBytes,
    String? fileSizeLabel,
    Map<String, dynamic>? replyTo,
  }) async {
    return sendMessage(
      otherUserId: otherUserId,
      text: caption ?? '',
      replyTo: replyTo,
      mediaUrl: mediaUrl,
      mediaType: mediaType,
      fileName: fileName,
      fileSizeBytes: fileSizeBytes,
      fileSizeLabel: fileSizeLabel,
    );
  }

  /// Sends a [SavedFileItem] (image, file, or note) to a friend's DM chat.
  Future<void> sendSavedFileItem({
    required String otherUserId,
    required SavedFileItem item,
  }) async {
    if (otherUserId.trim().isEmpty || item.isFolder) return;

    if (item.hasFile) {
      await sendMedia(
        otherUserId: otherUserId,
        mediaUrl: item.fileUrl!,
        mediaType: item.isImage ? 'image' : 'file',
        fileName: item.name,
        fileSizeBytes: item.sizeBytes,
        fileSizeLabel: item.formattedSize,
      );
      return;
    }

    if (item.isNote) {
      final cleanText = item.textContent.trim();
      final cleanName = item.name.trim();
      if (cleanText.isEmpty && cleanName.isEmpty) return;

      final isTitleRedundant = cleanName.isEmpty ||
          cleanText == cleanName ||
          (cleanName.endsWith('...') &&
              cleanText.startsWith(
                cleanName.substring(0, cleanName.length - 3),
              ));

      final payload = isTitleRedundant
          ? (cleanText.isNotEmpty ? cleanText : cleanName)
          : '$cleanName\n\n$cleanText';

      await sendMessage(
        otherUserId: otherUserId,
        text: payload,
      );
    }
  }

  /// Sends a rich academic resource card into a DM chat.
  Future<void> sendAcademicResourceShare({
    required String otherUserId,
    required String resourceId,
    required String title,
    required String resourceType,
    required String branch,
    required int semester,
    required String subject,
    required String uploaderName,
    String? thumbnailUrl,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || otherUserId.trim().isEmpty || otherUserId == user.uid) {
      return;
    }

    final chatId = chatIdFor(user.uid, otherUserId);
    final chatRef = _firestore.collection('chats').doc(chatId);
    final messageRef = chatRef.collection('messages').doc();
    final sentAt = Timestamp.now();
    final previewText = '📚 $title';

    try {
      final batch = _firestore.batch();
      batch.set(messageRef, {
        'senderId': user.uid,
        'text': previewText,
        'timestamp': sentAt,
        'read': false,
        'type': 'academic_resource',
        'academicResource': {
          'resourceId': resourceId,
          'title': title,
          'resourceType': resourceType,
          'branch': branch,
          'semester': semester,
          'subject': subject,
          'uploaderName': uploaderName,
          if (thumbnailUrl != null && thumbnailUrl.isNotEmpty)
            'thumbnailUrl': thumbnailUrl,
        },
      });
      batch.set(chatRef, {
        'participants': [user.uid, otherUserId]..sort(),
        'lastMessageRaw': previewText,
        'lastMessage': previewText,
        'lastMessageSenderId': user.uid,
        'lastMessageRead': false,
        'lastMessageTime': sentAt,
        'unreadCount_${user.uid}': 0,
        'unreadCount_$otherUserId': FieldValue.increment(1),
      }, SetOptions(merge: true));
      await batch.commit();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> sendNoteShare({
    required String otherUserId,
    required String noteTitle,
    required String filePath,
    String? folderPath,
    required String segmentId,
    required String segmentPreview,
    required String segmentType,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return;
    }

    final chatId = chatIdFor(user.uid, otherUserId);
    final chatRef = _firestore.collection('chats').doc(chatId);
    final messageRef = chatRef.collection('messages').doc();
    final sentAt = Timestamp.now();
    final previewText = 'Shared $noteTitle';

    try {
      final batch = _firestore.batch();
      batch.set(messageRef, {
        'senderId': user.uid,
        'text': previewText,
        'timestamp': sentAt,
        'read': false,
        'type': 'note_share',
        'noteShare': {
          'noteTitle': noteTitle,
          'filePath': filePath,
          'folderPath': folderPath,
          'segmentId': segmentId,
          'segmentPreview': segmentPreview,
          'segmentType': segmentType,
        },
      });

      batch.set(chatRef, {
        'participants': [user.uid, otherUserId]..sort(),
        'lastMessageRaw': previewText,
        'lastMessage': previewText,
        'lastMessageSenderId': user.uid,
        'lastMessageRead': false,
        'lastMessageTime': sentAt,
        'unreadCount_${user.uid}': 0,
        'unreadCount_$otherUserId': FieldValue.increment(1),
      }, SetOptions(merge: true));

      await batch.commit();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> markChatRead(String otherUserId) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return;
    }

    final chatId = chatIdFor(user.uid, otherUserId);
    final chatRef = _firestore.collection('chats').doc(chatId);

    // Immediately clear active Android notification and clear accumulated history
    unawaited(NotificationService.clearChatNotification(chatId));

    try {
      final unreadMessages = await chatRef
          .collection('messages')
          .where('senderId', isEqualTo: otherUserId)
          .where('read', isEqualTo: false)
          .get();

      final chatSnap = await chatRef.get();
      final chatData = chatSnap.data();
      final currentUnread =
          (chatData?['unreadCount_${user.uid}'] as num?)?.toInt() ?? 0;
      final lastSender = (chatData?['lastMessageSenderId'] ?? '').toString();
      final lastRead = chatData?['lastMessageRead'] == true;

      final needsLastReadUpdate =
          chatSnap.exists && lastSender == otherUserId && !lastRead;
      if (unreadMessages.docs.isEmpty &&
          currentUnread == 0 &&
          !needsLastReadUpdate) {
        return;
      }

      final batch = _firestore.batch();
      for (final doc in unreadMessages.docs) {
        batch.update(doc.reference, {'read': true});
      }
      final chatUpdate = <String, dynamic>{
        'unreadCount_${user.uid}': 0,
      };
      if (needsLastReadUpdate) {
        chatUpdate['lastMessageRead'] = true;
      }
      batch.set(chatRef, chatUpdate, SetOptions(merge: true));

      await batch.commit();
    } catch (e) {
      rethrow;
    }
  }

  Future<void> clearChatHistory(String otherUserId) async {
    final user = FirebaseAuth.instance.currentUser;
    final trimmedOtherId = otherUserId.trim();
    if (user == null || trimmedOtherId.isEmpty) {
      return;
    }

    final chatId = chatIdFor(user.uid, trimmedOtherId);
    final chatRef = _firestore.collection('chats').doc(chatId);
    final messagesRef = chatRef.collection('messages');

    final chatSnap = await chatRef.get();
    final chatExists = chatSnap.exists;

    unawaited(NotificationService.clearChatNotification(chatId));

    DocumentSnapshot? cursor;
    var useSoftDelete = false;

    while (true) {
      Query<Map<String, dynamic>> query =
          messagesRef.orderBy(FieldPath.documentId).limit(300);
      if (cursor != null) {
        query = query.startAfterDocument(cursor);
      }

      final snapshot = await query.get();
      if (snapshot.docs.isEmpty) {
        break;
      }

      if (!useSoftDelete) {
        try {
          final batch = _firestore.batch();
          for (final doc in snapshot.docs) {
            batch.delete(doc.reference);
          }
          await batch.commit();
        } on FirebaseException catch (e) {
          if (e.code != 'permission-denied') {
            rethrow;
          }
          // Fall back to marking messages deleted when deployed rules disallow hard deletes.
          useSoftDelete = true;
          await _softDeleteMessageBatch(snapshot.docs);
        }
      } else {
        await _softDeleteMessageBatch(snapshot.docs);
      }

      if (snapshot.docs.length < 300) {
        break;
      }

      cursor = snapshot.docs.last;
    }

    if (chatExists) {
      await chatRef.set({
        'lastMessage': '',
        'lastMessageRaw': '',
        'lastMessageTime': FieldValue.delete(),
        'lastMessageSenderId': FieldValue.delete(),
        'lastMessageRead': FieldValue.delete(),
        'unreadCount_${user.uid}': 0,
        'unreadCount_$trimmedOtherId': 0,
      }, SetOptions(merge: true));
    }
  }

  Map<String, dynamic> _deletedMessagePayload({
    bool clearInteractionMetadata = false,
  }) {
    return {
      'deleted': true,
      'deletedAt': FieldValue.serverTimestamp(),
      'text': '',
      'type': 'text',
      'edited': false,
      'editedAt': FieldValue.delete(),
      'noteShare': FieldValue.delete(),
      'academicResource': FieldValue.delete(),
      'mediaUrl': FieldValue.delete(),
      'mediaType': FieldValue.delete(),
      'fileName': FieldValue.delete(),
      'fileSizeBytes': FieldValue.delete(),
      'fileSizeLabel': FieldValue.delete(),
      'caption': FieldValue.delete(),
      if (clearInteractionMetadata) ...{
        'replyTo': FieldValue.delete(),
        'reactions': FieldValue.delete(),
      },
    };
  }

  Future<void> _softDeleteMessageBatch(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  ) async {
    final toUpdate = docs.where((d) => d.data()['deleted'] != true).toList();
    if (toUpdate.isEmpty) return;

    final batch = _firestore.batch();
    final payload = _deletedMessagePayload(clearInteractionMetadata: true);
    for (final doc in toUpdate) {
      batch.update(doc.reference, payload);
    }
    await batch.commit();
  }

  Future<void> setTypingState({
    required String otherUserId,
    required bool isTyping,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return;
    }

    final chatId = chatIdFor(user.uid, otherUserId);
    final chatRef = _firestore.collection('chats').doc(chatId);

    try {
      await chatRef.set({
        'participants': [user.uid, otherUserId]..sort(),
        'typing_${user.uid}': isTyping,
        'typingUpdatedAt_${user.uid}': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      rethrow;
    }
  }

  Future<void> editMessage({
    required String otherUserId,
    required String messageId,
    required String text,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    final trimmed = text.trim();
    if (user == null || trimmed.isEmpty) {
      return;
    }

    final chatId = chatIdFor(user.uid, otherUserId);
    final messageRef = _firestore
        .collection('chats')
        .doc(chatId)
        .collection('messages')
        .doc(messageId);

    try {
      final snapshot = await messageRef.get();
      final data = snapshot.data();
      if (!snapshot.exists ||
          data == null ||
          (data['senderId'] ?? '').toString() != user.uid) {
        return;
      }

      await messageRef.update({
        'text': trimmed,
        'edited': true,
        'editedAt': FieldValue.serverTimestamp(),
      });
      await _refreshChatMeta(chatId);
    } catch (e) {
      rethrow;
    }
  }

  Future<void> unsendMessage({
    required String otherUserId,
    required String messageId,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return;
    }

    final chatId = chatIdFor(user.uid, otherUserId);
    final messageRef = _firestore
        .collection('chats')
        .doc(chatId)
        .collection('messages')
        .doc(messageId);

    try {
      final snapshot = await messageRef.get();
      final data = snapshot.data();
      if (!snapshot.exists ||
          data == null ||
          (data['senderId'] ?? '').toString() != user.uid) {
        return;
      }

      await messageRef.update(_deletedMessagePayload());
      await _refreshChatMeta(chatId);
    } catch (e) {
      rethrow;
    }
  }

  Future<void> _refreshChatMeta(String chatId) async {
    final chatRef = _firestore.collection('chats').doc(chatId);
    final latest = await _findLatestVisibleMessage(chatRef);

    if (latest == null) {
      await chatRef.set({
        'lastMessage': '',
        'lastMessageRaw': '',
        'lastMessageTime': FieldValue.delete(),
        'lastMessageSenderId': FieldValue.delete(),
        'lastMessageRead': FieldValue.delete(),
      }, SetOptions(merge: true));
      return;
    }

    final latestTimestamp = latest['timestamp'];
    final mediaUrl = latest['mediaUrl'] as String?;
    final mediaType = latest['mediaType'] as String?;
    final rawText = (latest['caption'] ?? latest['text'] ?? '').toString();
    final fileName = latest['fileName'] as String?;
    final previewText = _buildPreviewText(
      text: rawText,
      mediaUrl: mediaUrl,
      mediaType: mediaType,
      fileName: fileName,
    );

    await chatRef.set({
      'lastMessageRaw': previewText,
      'lastMessage': previewText,
      'lastMessageSenderId': (latest['senderId'] ?? '').toString(),
      'lastMessageRead': latest['read'] == true,
      'lastMessageTime': latestTimestamp,
    }, SetOptions(merge: true));
  }

  Future<Map<String, dynamic>?> _findLatestVisibleMessage(
    DocumentReference<Map<String, dynamic>> chatRef,
  ) async {
    QueryDocumentSnapshot<Map<String, dynamic>>? cursor;

    while (true) {
      var query = chatRef
          .collection('messages')
          .orderBy('timestamp', descending: true)
          .limit(25);
      if (cursor != null) {
        query = query.startAfterDocument(cursor);
      }

      final snapshot = await query.get();
      if (snapshot.docs.isEmpty) {
        return null;
      }

      for (final doc in snapshot.docs) {
        final data = doc.data();
        if ((data['deleted'] ?? false) != true) {
          return data;
        }
      }

      cursor = snapshot.docs.last;
    }
  }
}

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

  FirebaseFirestore get _firestore => FirebaseFirestore.instance;
  DateTime? _lastPresenceUpdateAt;
  String? _lastPresenceUid;

  final Map<String, Map<String, dynamic>> _localChatOverrides = {};
  final StreamController<void> _localMutationController =
      StreamController<void>.broadcast();
  int _localOverrideSeq = 0;

  static int? extractLastMessageTimeMillis(Map<String, dynamic>? meta) {
    if (meta == null) return null;
    final raw =
        meta['lastMessageTime'] ??
        meta['lastMessageTimestamp'] ??
        meta['timestamp'] ??
        meta['updatedAt'] ??
        meta['lastUpdated'];
    if (raw == null) return null;
    if (raw is Timestamp) return raw.toDate().millisecondsSinceEpoch;
    if (raw is DateTime) return raw.millisecondsSinceEpoch;
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return DateTime.tryParse(raw)?.millisecondsSinceEpoch;
    return null;
  }

  /// Merges Firestore chat docs with newer optimistic/local chat mutations so
  /// friends listings update immediately when a message is sent, read, or cleared.
  static Map<String, Map<String, dynamic>> mergeChatsWithLocalOverrides(
    Map<String, Map<String, dynamic>> firestoreChats,
    Map<String, Map<String, dynamic>> overrides,
  ) {
    final merged = <String, Map<String, dynamic>>{
      for (final entry in firestoreChats.entries)
        entry.key: Map<String, dynamic>.from(entry.value),
    };

    for (final entry in overrides.entries) {
      final chatId = entry.key;
      final override = entry.value;
      final existing = merged[chatId];
      final existingTime = extractLastMessageTimeMillis(existing);
      final clearedAtMillis = (override['_clearedAtMillis'] as num?)?.toInt();

      if (clearedAtMillis != null) {
        if (existing == null) continue;
        final existingMsg = (existing['lastMessage'] ?? '').toString().trim();
        if (existingTime == null && existingMsg.isEmpty) continue;
        if (existingTime != null && existingTime > clearedAtMillis) continue;
        merged[chatId] = {
          ...existing,
          'lastMessage': '',
          'lastMessageRaw': '',
          'lastMessageTime': null,
          'lastMessageSenderId': '',
          'lastMessageRead': false,
        };
        continue;
      }

      if (override['_readOnlyUpdate'] == true) {
        if (existing == null) continue;
        final syncMillis = (override['_readSyncTimeMillis'] as num?)?.toInt();
        if (existingTime != null &&
            syncMillis != null &&
            existingTime > syncMillis) {
          continue;
        }
        final cleanPatch = <String, dynamic>{
          for (final kv in override.entries)
            if (!kv.key.startsWith('_')) kv.key: kv.value,
        };
        merged[chatId] = {...existing, ...cleanPatch};
        continue;
      }

      final overrideTime = extractLastMessageTimeMillis(override);
      final existingMsg = (existing?['lastMessage'] ?? '').toString().trim();
      final overrideMsg = (override['lastMessage'] ?? '').toString().trim();
      final shouldApply =
          existing == null ||
          (overrideTime != null &&
              (existingTime == null || overrideTime >= existingTime)) ||
          (overrideMsg.isNotEmpty && existingMsg.isEmpty);

      if (shouldApply) {
        final cleanPatch = <String, dynamic>{
          for (final kv in override.entries)
            if (!kv.key.startsWith('_')) kv.key: kv.value,
        };
        merged[chatId] = {...?existing, ...cleanPatch};
      }
    }

    return merged;
  }

  /// Ranks peer UIDs by latest message timestamp descending (0 = most recent).
  static Map<String, int> rankChatsByLatestMessage(
    Map<String, Map<String, dynamic>> chats,
    String currentUid,
  ) {
    final entries = chats.entries.toList()
      ..sort((a, b) {
        final timeA = extractLastMessageTimeMillis(a.value);
        final timeB = extractLastMessageTimeMillis(b.value);
        if (timeA != null && timeB != null) {
          final cmp = timeB.compareTo(timeA);
          if (cmp != 0) return cmp;
        } else if (timeA != null) {
          return -1;
        } else if (timeB != null) {
          return 1;
        }
        return a.key.compareTo(b.key);
      });

    final ranks = <String, int>{};
    for (final entry in entries) {
      final participants =
          (entry.value['participants'] as List<dynamic>? ?? const [])
              .map((value) => value.toString())
              .toList();
      var otherUid = participants.firstWhere(
        (participant) => participant != currentUid && participant.isNotEmpty,
        orElse: () => '',
      );
      if (otherUid.isEmpty && entry.key.contains('_')) {
        final parts = entry.key.split('_');
        if (parts.length == 2) {
          if (parts[0] == currentUid) {
            otherUid = parts[1];
          } else if (parts[1] == currentUid) {
            otherUid = parts[0];
          }
        }
      }
      if (otherUid.isNotEmpty && !ranks.containsKey(otherUid)) {
        ranks[otherUid] = ranks.length;
      }
    }
    return ranks;
  }

  int _setLocalChatOverride(String chatId, Map<String, dynamic> patch) {
    final seq = ++_localOverrideSeq;
    _localChatOverrides[chatId] = {...patch, '_seq': seq};
    if (!_localMutationController.isClosed) {
      _localMutationController.add(null);
    }
    return seq;
  }

  void _rollbackLocalChatOverride(String chatId, int seq) {
    final current = _localChatOverrides[chatId];
    if (current != null && current['_seq'] == seq) {
      _localChatOverrides.remove(chatId);
      if (!_localMutationController.isClosed) {
        _localMutationController.add(null);
      }
    }
  }

  void _pruneSettledOverrides(Map<String, Map<String, dynamic>> firestoreChats) {
    final toRemove = <String>[];
    for (final entry in _localChatOverrides.entries) {
      final chatId = entry.key;
      final override = entry.value;
      final remote = firestoreChats[chatId];
      if (remote == null) continue;

      final remoteTime = extractLastMessageTimeMillis(remote);
      final remoteMsg = (remote['lastMessage'] ?? '').toString().trim();

      if (override['_clearedAtMillis'] != null) {
        final clearedAt = (override['_clearedAtMillis'] as num).toInt();
        if ((remoteTime == null && remoteMsg.isEmpty) ||
            (remoteTime != null && remoteTime > clearedAt)) {
          toRemove.add(chatId);
        }
        continue;
      }

      if (override['_readOnlyUpdate'] == true) {
        final readUid = (override['_readUid'] ?? '').toString();
        final remoteUnread =
            (remote['unreadCount_$readUid'] as num?)?.toInt() ?? 0;
        if (remoteUnread == 0) {
          toRemove.add(chatId);
        }
        continue;
      }

      final overrideTime = extractLastMessageTimeMillis(override);
      final overrideMsg = (override['lastMessage'] ?? '').toString().trim();
      if (remoteTime != null &&
          overrideTime != null &&
          remoteTime >= overrideTime &&
          (remoteTime > overrideTime || remoteMsg == overrideMsg)) {
        toRemove.add(chatId);
      }
    }
    for (final chatId in toRemove) {
      _localChatOverrides.remove(chatId);
    }
  }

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
        .snapshots(includeMetadataChanges: true);
  }

  String newMessageId(String otherUserId) {
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final chatId = chatIdFor(uid, otherUserId);
    return _firestore
        .collection('chats')
        .doc(chatId)
        .collection('messages')
        .doc()
        .id;
  }

  Stream<Map<String, Map<String, dynamic>>> recentChatsStream() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || uid.isEmpty) {
      return Stream<Map<String, Map<String, dynamic>>>.value(const {});
    }

    late final StreamController<Map<String, Map<String, dynamic>>> controller;
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? firestoreSub;
    StreamSubscription<void>? localSub;
    Map<String, Map<String, dynamic>>? latestFirestoreChats;

    void emitMerged() {
      if (controller.isClosed || latestFirestoreChats == null) return;
      controller.add(
        mergeChatsWithLocalOverrides(
          latestFirestoreChats!,
          _localChatOverrides,
        ),
      );
    }

    controller = StreamController<Map<String, Map<String, dynamic>>>(
      onListen: () {
        firestoreSub = _firestore
            .collection('chats')
            .where('participants', arrayContains: uid)
            .snapshots(includeMetadataChanges: true)
            .listen(
              (snapshot) {
                final data = <String, Map<String, dynamic>>{};
                for (final doc in snapshot.docs) {
                  data[doc.id] = doc.data();
                }
                latestFirestoreChats = data;
                _pruneSettledOverrides(data);
                emitMerged();
              },
              onError: (Object error, StackTrace stack) {
                if (!controller.isClosed) {
                  controller.addError(error, stack);
                }
              },
            );

        localSub = _localMutationController.stream.listen((_) {
          latestFirestoreChats ??= {};
          emitMerged();
        });
      },
      onCancel: () async {
        await firestoreSub?.cancel();
        await localSub?.cancel();
      },
    );

    return controller.stream;
  }

  Stream<Map<String, int>> recentChatRanksStream() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null || uid.isEmpty) {
      return Stream<Map<String, int>>.value(const {});
    }

    return recentChatsStream().map(
      (chats) => rankChatsByLatestMessage(chats, uid),
    );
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
    String? messageId,
    Timestamp? sentAt,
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
    final messageRef = (messageId != null && messageId.trim().isNotEmpty)
        ? chatRef.collection('messages').doc(messageId.trim())
        : chatRef.collection('messages').doc();
    final effectiveSentAt = sentAt ?? Timestamp.now();
    final previewText = _buildPreviewText(
      text: trimmed,
      mediaUrl: mediaUrl,
      mediaType: mediaType,
      fileName: fileName,
    );

    final localSeq = _setLocalChatOverride(chatId, {
      'participants': [user.uid, otherUserId]..sort(),
      'lastMessageRaw': previewText,
      'lastMessage': previewText,
      'lastMessageSenderId': user.uid,
      'lastMessageRead': false,
      'lastMessageTime': effectiveSentAt,
      'unreadCount_${user.uid}': 0,
    });

    try {
      final batch = _firestore.batch();
      final messageData = <String, dynamic>{
        'senderId': user.uid,
        'text': isMedia && trimmed.isEmpty ? previewText : trimmed,
        'timestamp': effectiveSentAt,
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
        'lastMessageTime': effectiveSentAt,
        'unreadCount_${user.uid}': 0,
        'unreadCount_$otherUserId': FieldValue.increment(1),
      }, SetOptions(merge: true));
      await batch.commit();
      debugPrint(
        '[CHAT] Message committed to Firestore: chatId=$chatId, sender=${user.uid}, recipient=$otherUserId, text="$previewText"',
      );
    } catch (e) {
      _rollbackLocalChatOverride(chatId, localSeq);
      debugPrint('[CHAT] Error in sendMessage: $e');
      rethrow;
    }
  }

  Future<void> sendMedia({
    required String otherUserId,
    required String mediaUrl,
    required String mediaType,
    String? messageId,
    Timestamp? sentAt,
    String? caption,
    String? fileName,
    int? fileSizeBytes,
    String? fileSizeLabel,
    Map<String, dynamic>? replyTo,
  }) async {
    return sendMessage(
      otherUserId: otherUserId,
      text: caption ?? '',
      messageId: messageId,
      sentAt: sentAt,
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

    final localSeq = _setLocalChatOverride(chatId, {
      'participants': [user.uid, otherUserId]..sort(),
      'lastMessageRaw': previewText,
      'lastMessage': previewText,
      'lastMessageSenderId': user.uid,
      'lastMessageRead': false,
      'lastMessageTime': sentAt,
      'unreadCount_${user.uid}': 0,
    });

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
      _rollbackLocalChatOverride(chatId, localSeq);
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

    final localSeq = _setLocalChatOverride(chatId, {
      'participants': [user.uid, otherUserId]..sort(),
      'lastMessageRaw': previewText,
      'lastMessage': previewText,
      'lastMessageSenderId': user.uid,
      'lastMessageRead': false,
      'lastMessageTime': sentAt,
      'unreadCount_${user.uid}': 0,
    });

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
      _rollbackLocalChatOverride(chatId, localSeq);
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
      _setLocalChatOverride(chatId, {
        '_readOnlyUpdate': true,
        '_readUid': user.uid,
        '_readSyncTimeMillis': DateTime.now().millisecondsSinceEpoch,
        ...chatUpdate,
      });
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
      _setLocalChatOverride(chatId, {
        '_clearedAtMillis': DateTime.now().millisecondsSinceEpoch,
        'unreadCount_${user.uid}': 0,
        'unreadCount_$trimmedOtherId': 0,
      });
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
      _setLocalChatOverride(chatId, {
        '_clearedAtMillis': DateTime.now().millisecondsSinceEpoch,
      });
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

    final refreshedMeta = <String, dynamic>{
      'lastMessageRaw': previewText,
      'lastMessage': previewText,
      'lastMessageSenderId': (latest['senderId'] ?? '').toString(),
      'lastMessageRead': latest['read'] == true,
      'lastMessageTime': latestTimestamp,
    };
    await chatRef.set(refreshedMeta, SetOptions(merge: true));
    _setLocalChatOverride(chatId, refreshedMeta);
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

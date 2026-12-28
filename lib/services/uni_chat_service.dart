import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CampusChatReportRecord {
  final String id;
  final String universityId;
  final String messageId;
  final String senderId;
  final String senderName;
  final String messageText;
  final String mediaType;
  final String mediaUrl;
  final String fileName;
  final String reporterUid;
  final String reporterName;
  final String reason;
  final String details;
  final String status; // 'open', 'resolved', 'dismissed'
  final int messageReportCount;
  final bool messageHidden;
  final DateTime? createdAt;
  final DateTime? reviewedAt;
  final String? reviewedBy;

  const CampusChatReportRecord({
    required this.id,
    required this.universityId,
    required this.messageId,
    required this.senderId,
    required this.senderName,
    required this.messageText,
    required this.mediaType,
    required this.mediaUrl,
    required this.fileName,
    required this.reporterUid,
    required this.reporterName,
    required this.reason,
    required this.details,
    required this.status,
    required this.messageReportCount,
    required this.messageHidden,
    required this.createdAt,
    required this.reviewedAt,
    required this.reviewedBy,
  });

  bool get isOpen => status == 'open';

  static DateTime? _parseTs(dynamic raw) {
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    if (raw is int) return DateTime.fromMillisecondsSinceEpoch(raw);
    if (raw is String) return DateTime.tryParse(raw);
    return null;
  }

  factory CampusChatReportRecord.fromDoc(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? const <String, dynamic>{};
    return CampusChatReportRecord(
      id: doc.id,
      universityId: (data['universityId'] ?? 'support').toString().trim(),
      messageId: (data['messageId'] ?? '').toString().trim(),
      senderId: (data['senderId'] ?? '').toString().trim(),
      senderName: (data['senderName'] ?? 'Student').toString().trim(),
      messageText: (data['messageText'] ?? '').toString().trim(),
      mediaType: (data['mediaType'] ?? '').toString().trim(),
      mediaUrl: (data['mediaUrl'] ?? '').toString().trim(),
      fileName: (data['fileName'] ?? '').toString().trim(),
      reporterUid: (data['reporterUid'] ?? '').toString().trim(),
      reporterName: (data['reporterName'] ?? 'Student').toString().trim(),
      reason: (data['reason'] ?? 'Other').toString().trim(),
      details: (data['details'] ?? '').toString().trim(),
      status: (data['status'] ?? 'open').toString().trim().toLowerCase(),
      messageReportCount: (data['messageReportCount'] as num?)?.toInt() ?? 1,
      messageHidden: data['messageHidden'] == true,
      createdAt: _parseTs(data['createdAt']),
      reviewedAt: _parseTs(data['reviewedAt']),
      reviewedBy: (data['reviewedBy'] as String?)?.trim(),
    );
  }
}

class UniChatReportResult {
  final bool alreadyReported;
  final bool hiddenNow;
  final int reportCount;

  const UniChatReportResult({
    required this.alreadyReported,
    required this.hiddenNow,
    required this.reportCount,
  });
}

class UniChatService {
  static final UniChatService _instance = UniChatService._internal();
  factory UniChatService() => _instance;
  UniChatService._internal();

  static const int kAutoHideReportThreshold = 5;
  static const String anonymousDisplayName = 'Anonymous';

  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  String? get _currentUid => FirebaseAuth.instance.currentUser?.uid;

  /// Returns true when a campus chat message was authored by Luna AI.
  static bool isAiMessage(Map<String, dynamic> data) {
    final senderId = (data['senderId'] ?? '').toString();
    return data['isLuna'] == true || data['isAi'] == true || senderId == 'luna_ai';
  }

  /// Returns true when a campus chat message was sent anonymously.
  static bool isAnonymousMessage(Map<String, dynamic> data) {
    if (isAiMessage(data)) return false;
    return data['isAnonymous'] == true;
  }

  /// Builds a sanitized `replyTo` payload for [targetMessageId] and [targetData].
  /// Redacts the target sender's name and ID when replying to an anonymous message.
  static Map<String, dynamic> buildReplyPayload({
    required String targetMessageId,
    required Map<String, dynamic> targetData,
  }) {
    final targetIsAnon = isAnonymousMessage(targetData);
    return <String, dynamic>{
      'id': targetMessageId,
      'text': targetData['text'] ?? '',
      'senderName': targetIsAnon
          ? anonymousDisplayName
          : (targetData['senderName'] ?? 'Student'),
      'senderId': targetIsAnon ? '' : (targetData['senderId'] ?? ''),
      if (targetIsAnon) 'isAnonymous': true,
      if (targetData['mediaUrl'] != null) 'mediaUrl': targetData['mediaUrl'],
      if (targetData['mediaType'] != null) 'mediaType': targetData['mediaType'],
      if (targetData['fileName'] != null) 'fileName': targetData['fileName'],
    };
  }

  /// Builds the base Firestore message payload for Campus Chat.
  ///
  /// When [isAnonymous] is true, [senderName] is replaced with [anonymousDisplayName]
  /// and [senderEmail] / [senderPhotoUrl] are omitted so other students cannot see
  /// the author's identity, while [senderId] is retained for Firestore ownership,
  /// unsend/edit, unread tracking, and anti-abuse moderation.
  static Map<String, dynamic> buildMessageBasePayload({
    required String senderId,
    required String senderName,
    required String senderEmail,
    String? senderPhotoUrl,
    required bool isAnonymous,
    Map<String, dynamic>? replyTo,
    Object? timestamp,
  }) {
    final cleanPhotoUrl = senderPhotoUrl?.trim() ?? '';
    return <String, dynamic>{
      'senderId': senderId,
      'senderName': isAnonymous ? anonymousDisplayName : senderName,
      if (!isAnonymous) 'senderEmail': senderEmail,
      if (!isAnonymous && cleanPhotoUrl.isNotEmpty)
        'senderPhotoUrl': cleanPhotoUrl,
      if (isAnonymous) 'isAnonymous': true,
      'timestamp': timestamp ?? FieldValue.serverTimestamp(),
      'views': [senderId],
      'viewCount': 1,
      'replyTo': ?replyTo,
    };
  }

  /// Returns true when a campus chat message has been hidden by community reports.
  static bool isMessageHidden(Map<String, dynamic> data) {
    if (data['isHidden'] == true || data['hidden'] == true) {
      return true;
    }
    return getReportCount(data) >= kAutoHideReportThreshold;
  }

  /// Returns the highest known unique report count on [data].
  static int getReportCount(Map<String, dynamic> data) {
    final count = (data['reportCount'] as num?)?.toInt() ?? 0;
    final reportedBy = data['reportedBy'];
    final uniqueCount = reportedBy is List ? reportedBy.length : 0;
    return uniqueCount > count ? uniqueCount : count;
  }

  /// Returns true when [uid] has already reported this message.
  static bool hasUserReported(Map<String, dynamic> data, String uid) {
    if (uid.isEmpty) return false;
    final reportedBy = data['reportedBy'];
    if (reportedBy is List && reportedBy.contains(uid)) {
      return true;
    }
    final reportsByUser = data['reportsByUser'];
    if (reportsByUser is Map && reportsByUser.containsKey(uid)) {
      return true;
    }
    return false;
  }

  /// Strictly checks whether [data] was authored by [currentUid] (excluding AI messages).
  static bool isOwnMessage(Map<String, dynamic> data, String currentUid) {
    if (currentUid.isEmpty) return false;
    if (data['isLuna'] == true || data['isAi'] == true) return false;
    final senderId = (data['senderId'] ?? '').toString();
    if (senderId.isEmpty || senderId == 'luna_ai') return false;
    return senderId == currentUid;
  }

  /// Computes the Firestore update payload for a report by [uid].
  /// Returns null if [uid] has already reported this message.
  static Map<String, dynamic>? buildReportUpdate({
    required Map<String, dynamic> data,
    required String uid,
    required String reason,
    String? details,
  }) {
    if (uid.isEmpty || hasUserReported(data, uid)) {
      return null;
    }

    final reportedBy = List<String>.from(
      (data['reportedBy'] as List?)?.map((e) => e.toString()) ?? const <String>[],
    );
    if (!reportedBy.contains(uid)) {
      reportedBy.add(uid);
    }

    final currentCount = (data['reportCount'] as num?)?.toInt() ?? 0;
    final nextCount =
        reportedBy.length > currentCount + 1 ? reportedBy.length : currentCount + 1;

    final reportsByUser = Map<String, dynamic>.from(
      data['reportsByUser'] is Map ? data['reportsByUser'] as Map : const {},
    );
    final trimmedDetails = details?.trim() ?? '';
    reportsByUser[uid] = {
      'reason': reason,
      if (trimmedDetails.isNotEmpty) 'details': trimmedDetails,
      'reportedAt': Timestamp.now(),
    };

    final shouldHide = nextCount >= kAutoHideReportThreshold;
    return <String, dynamic>{
      'reportedBy': reportedBy,
      'reportCount': nextCount,
      'reportsByUser': reportsByUser,
      'lastReportedAt': FieldValue.serverTimestamp(),
      if (shouldHide) 'isHidden': true,
      if (shouldHide) 'hiddenReason': 'community_reports',
      if (shouldHide && data['hiddenAt'] == null)
        'hiddenAt': FieldValue.serverTimestamp(),
    };
  }

  /// Submits a report for [messageId] and hides the message once reports reach 5+.
  Future<UniChatReportResult> reportMessage({
    required String universityId,
    required String messageId,
    required String reason,
    String? details,
  }) async {
    final uid = _currentUid;
    if (uid == null || uid.isEmpty) {
      throw StateError('Must be signed in to report a message.');
    }

    final cleanUniId = universityId.trim().toLowerCase();
    final resolvedUniId = cleanUniId.isNotEmpty ? cleanUniId : 'support';
    final messageRef = _firestore
        .collection('uni_chats')
        .doc(resolvedUniId)
        .collection('messages')
        .doc(messageId);

    Map<String, dynamic>? messageSnapshotData;
    final result = await _firestore.runTransaction((tx) async {
      final snap = await tx.get(messageRef);
      if (!snap.exists || snap.data() == null) {
        throw StateError('This message is no longer available.');
      }

      final data = snap.data()!;
      messageSnapshotData = data;
      if (isOwnMessage(data, uid)) {
        throw StateError('You cannot report your own message.');
      }

      final update = buildReportUpdate(
        data: data,
        uid: uid,
        reason: reason,
        details: details,
      );
      if (update == null) {
        return UniChatReportResult(
          alreadyReported: true,
          hiddenNow: isMessageHidden(data),
          reportCount: getReportCount(data),
        );
      }

      tx.update(messageRef, update);
      final newCount = (update['reportCount'] as num).toInt();
      return UniChatReportResult(
        alreadyReported: false,
        hiddenNow: newCount >= kAutoHideReportThreshold,
        reportCount: newCount,
      );
    });

    if (!result.alreadyReported && messageSnapshotData != null) {
      final data = messageSnapshotData!;
      final currentUser = FirebaseAuth.instance.currentUser;
      final reporterName = (currentUser?.displayName ?? '').trim().isNotEmpty
          ? currentUser!.displayName!.trim()
          : (currentUser?.email ?? 'Student').split('@').first;
      final previewText = (data['text'] ?? data['caption'] ?? '').toString().trim();
      await _firestore.collection(campusChatReportsCollection).add({
        'universityId': resolvedUniId,
        'messageId': messageId,
        'senderId': (data['senderId'] ?? '').toString().trim(),
        'senderName': (data['senderName'] ?? 'Student').toString().trim(),
        'messageText': previewText,
        'mediaType': (data['mediaType'] ?? '').toString().trim(),
        'mediaUrl': (data['mediaUrl'] ?? '').toString().trim(),
        'fileName': (data['fileName'] ?? '').toString().trim(),
        'reporterUid': uid,
        'reporterName': reporterName,
        'reason': reason.trim(),
        'details': (details ?? '').trim(),
        'status': 'open',
        'messageReportCount': result.reportCount,
        'messageHidden': result.hiddenNow,
        'createdAt': FieldValue.serverTimestamp(),
      });
    }

    return result;
  }

  static const String campusChatReportsCollection = 'campus_chat_reports';

  /// Streams reported Campus Chat messages newest-first for Admin & Superuser moderation.
  Stream<List<CampusChatReportRecord>> streamCampusChatReports() {
    return _firestore
        .collection(campusChatReportsCollection)
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snap) => snap.docs.map(CampusChatReportRecord.fromDoc).toList());
  }

  /// Streams the live count of open Campus Chat message reports.
  Stream<int> streamOpenCampusChatReportsCount() {
    return _firestore
        .collection(campusChatReportsCollection)
        .where('status', isEqualTo: 'open')
        .snapshots()
        .map((snap) => snap.docs.length);
  }

  /// Hides or restores a reported Campus Chat message and updates its report status.
  Future<void> setReportedMessageHidden({
    required CampusChatReportRecord report,
    required bool hide,
  }) async {
    final adminUid = _currentUid;
    if (adminUid == null || adminUid.isEmpty) {
      throw StateError('Must be signed in as admin or superuser.');
    }
    final msgRef = _firestore
        .collection('uni_chats')
        .doc(report.universityId.isNotEmpty ? report.universityId : 'support')
        .collection('messages')
        .doc(report.messageId);

    try {
      await msgRef.update({
        'isHidden': hide,
        if (hide) 'hiddenReason': 'moderator_action',
        if (!hide) 'hiddenReason': FieldValue.delete(),
        if (!hide) 'reportCount': 0,
        if (!hide) 'reportedBy': <String>[],
        if (!hide) 'reportsByUser': <String, dynamic>{},
        'moderatedAt': FieldValue.serverTimestamp(),
        'moderatedBy': adminUid,
      });
    } catch (_) {
      // Message may already be deleted; still update the report record.
    }

    await _firestore
        .collection(campusChatReportsCollection)
        .doc(report.id)
        .update({
      'messageHidden': hide,
      'status': 'resolved',
      'reviewedBy': adminUid,
      'reviewedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Permanently deletes a reported Campus Chat message and resolves the report.
  Future<void> deleteReportedMessage(CampusChatReportRecord report) async {
    final adminUid = _currentUid;
    if (adminUid == null || adminUid.isEmpty) {
      throw StateError('Must be signed in as admin or superuser.');
    }
    final msgRef = _firestore
        .collection('uni_chats')
        .doc(report.universityId.isNotEmpty ? report.universityId : 'support')
        .collection('messages')
        .doc(report.messageId);

    try {
      await msgRef.delete();
    } catch (_) {
      // Ignore if already deleted.
    }

    await _firestore
        .collection(campusChatReportsCollection)
        .doc(report.id)
        .update({
      'messageHidden': true,
      'status': 'resolved',
      'reviewedBy': adminUid,
      'reviewedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Resolves or dismisses a Campus Chat message report without deleting the message.
  Future<void> resolveCampusChatReport({
    required String reportId,
    required String status,
  }) async {
    final adminUid = _currentUid;
    if (adminUid == null || adminUid.isEmpty) {
      throw StateError('Must be signed in as admin or superuser.');
    }
    await _firestore
        .collection(campusChatReportsCollection)
        .doc(reportId)
        .update({
      'status': status,
      'reviewedBy': adminUid,
      'reviewedAt': FieldValue.serverTimestamp(),
    });
  }

  /// Mark the chat for [universityId] as seen by the current user.
  /// Stores in Firestore user document under `lastSeenUniChat.{universityId}`
  /// and local SharedPreferences so it persists across device sessions and relogins.
  Future<void> markAsSeen(String universityId) async {
    final cleanUniId = universityId.trim().toLowerCase();
    final uid = _currentUid;
    final nowMillis = DateTime.now().millisecondsSinceEpoch;

    // Fast local persistence
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('last_seen_unichat_${cleanUniId}_millis', nowMillis);
    } catch (_) {}

    // Cross-session & relogin persistence in Firestore user document
    if (uid != null && uid.isNotEmpty) {
      try {
        await _firestore.collection('users').doc(uid).set({
          'lastSeenUniChat': {
            cleanUniId: FieldValue.serverTimestamp(),
          },
        }, SetOptions(merge: true));
      } catch (_) {}
    }
  }

  /// Mark a single message as viewed by [userId] in [universityId].
  Future<void> markMessageAsViewed({
    required String universityId,
    required String messageId,
    required String userId,
  }) async {
    final cleanUniId = universityId.trim().toLowerCase();
    if (userId.isEmpty || cleanUniId.isEmpty || messageId.isEmpty) return;
    try {
      await _firestore
          .collection('uni_chats')
          .doc(cleanUniId)
          .collection('messages')
          .doc(messageId)
          .update({
        'views': FieldValue.arrayUnion([userId]),
        'viewCount': FieldValue.increment(1),
      });
    } catch (_) {}
  }

  /// Batch mark multiple messages as viewed by [userId] in [universityId].
  Future<void> markMessagesAsViewed({
    required String universityId,
    required List<String> messageIds,
    required String userId,
  }) async {
    final cleanUniId = universityId.trim().toLowerCase();
    if (userId.isEmpty || cleanUniId.isEmpty || messageIds.isEmpty) return;
    try {
      final batch = _firestore.batch();
      final collection = _firestore
          .collection('uni_chats')
          .doc(cleanUniId)
          .collection('messages');
      for (final id in messageIds.take(20)) {
        batch.update(collection.doc(id), {
          'views': FieldValue.arrayUnion([userId]),
          'viewCount': FieldValue.increment(1),
        });
      }
      await batch.commit();
    } catch (_) {}
  }

  final Map<String, Stream<bool>> _unreadStreams = {};

  /// Real-time stream indicating whether the current user has unread messages
  /// in [universityId] chat.
  ///
  /// Evaluates to `false` if:
  /// - User is logged out
  /// - There are no messages
  /// - The latest message was authored by the current user
  /// - The latest message timestamp is <= user's lastSeen timestamp (from Firestore or local fallback)
  ///
  /// Evaluates to `true` if:
  /// - There is a message authored by another user with timestamp > lastSeen timestamp
  /// - The user has never viewed the chat yet and there are messages from others
  Stream<bool> unreadStatusStream(String universityId) {
    final cleanUniId = universityId.trim().toLowerCase();
    final uid = _currentUid;
    if (uid == null || uid.isEmpty) {
      return Stream.value(false);
    }

    final cacheKey = '${uid}_$cleanUniId';
    if (_unreadStreams.containsKey(cacheKey)) {
      return _unreadStreams[cacheKey]!;
    }

    final userDocStream = _firestore.collection('users').doc(uid).snapshots();
    final latestMessageStream = _firestore
        .collection('uni_chats')
        .doc(cleanUniId.isNotEmpty ? cleanUniId : 'support')
        .collection('messages')
        .orderBy('timestamp', descending: true)
        .limit(10)
        .snapshots();

    final stream = _combineStreams(userDocStream, latestMessageStream, cleanUniId, uid);
    _unreadStreams[cacheKey] = stream;
    return stream;
  }

  Stream<bool> _combineStreams(
    Stream<DocumentSnapshot<Map<String, dynamic>>> userStream,
    Stream<QuerySnapshot<Map<String, dynamic>>> messageStream,
    String universityId,
    String uid,
  ) {
    late StreamController<bool> controller;
    StreamSubscription? userSub;
    StreamSubscription? msgSub;

    Timestamp? lastSeenTimestamp;
    QueryDocumentSnapshot<Map<String, dynamic>>? latestMsgDoc;
    bool hasReceivedUser = false;
    bool hasReceivedMsg = false;

    void evaluate() {
      if (!hasReceivedUser || !hasReceivedMsg) return;

      if (latestMsgDoc == null) {
        controller.add(false);
        return;
      }

      final data = latestMsgDoc!.data();
      final senderId = data['senderId'] as String?;
      if (senderId == uid) {
        // User themselves sent the latest message, so it is already seen
        controller.add(false);
        return;
      }

      final msgTimestamp = data['timestamp'] as Timestamp?;
      if (msgTimestamp == null) {
        // Pending local message
        controller.add(false);
        return;
      }

      if (lastSeenTimestamp == null) {
        // User has no recorded seen timestamp in Firestore -> unread
        controller.add(true);
        return;
      }

      // Check if the latest message timestamp is strictly newer than lastSeen
      final isNewer = msgTimestamp.compareTo(lastSeenTimestamp!) > 0;
      controller.add(isNewer);
    }

    controller = StreamController<bool>.broadcast(
      onListen: () {
        userSub = userStream.listen(
          (userDoc) {
            hasReceivedUser = true;
            if (userDoc.exists) {
              final userData = userDoc.data();
              final map = userData?['lastSeenUniChat'] as Map<String, dynamic>?;
              final ts = map?[universityId];
              if (ts is Timestamp) {
                lastSeenTimestamp = ts;
              }
            }
            evaluate();
          },
          onError: (_) {
            hasReceivedUser = true;
            evaluate();
          },
        );

        msgSub = messageStream.listen(
          (querySnap) {
            hasReceivedMsg = true;
            QueryDocumentSnapshot<Map<String, dynamic>>? firstVisible;
            for (final doc in querySnap.docs) {
              if (!isMessageHidden(doc.data())) {
                firstVisible = doc;
                break;
              }
            }
            latestMsgDoc = firstVisible;
            evaluate();
          },
          onError: (_) {
            hasReceivedMsg = true;
            evaluate();
          },
        );
      },
      onCancel: () {
        userSub?.cancel();
        msgSub?.cancel();
      },
    );

    return controller.stream.distinct();
  }
}

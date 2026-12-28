import 'dart:async';
import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart';
import '../services/appearance_prefs.dart';
import '../services/chat_service.dart';
import '../services/follow_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/app_motion.dart';
import '../widgets/desktop_shell_scope.dart';
import '../widgets/do_you_know_box.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/superuser_badge.dart';
import '../widgets/utopia_snackbar.dart';
import 'chat_screen.dart';
import 'follow_requests_screen.dart';
import 'people_screen.dart';
import 'user_profile_screen.dart';

enum _FriendsFilter { all, unread, online }

class _CachedChatSummary {
  final String lastMessage;
  final int? lastMessageTimeMillis;
  final String lastMessageSenderId;
  final bool lastMessageRead;
  final int unreadCount;

  const _CachedChatSummary({
    required this.lastMessage,
    required this.lastMessageTimeMillis,
    required this.lastMessageSenderId,
    required this.lastMessageRead,
    required this.unreadCount,
  });

  Map<String, dynamic> toJson() => {
        'lastMessage': lastMessage,
        'lastMessageTimeMillis': lastMessageTimeMillis,
        'lastMessageSenderId': lastMessageSenderId,
        'lastMessageRead': lastMessageRead,
        'unreadCount': unreadCount,
      };

  factory _CachedChatSummary.fromJson(Map<String, dynamic> json) {
    return _CachedChatSummary(
      lastMessage: (json['lastMessage'] ?? '').toString(),
      lastMessageTimeMillis: (json['lastMessageTimeMillis'] as num?)?.toInt(),
      lastMessageSenderId: (json['lastMessageSenderId'] ?? '').toString(),
      lastMessageRead: json['lastMessageRead'] == true,
      unreadCount: (json['unreadCount'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Modern WhatsApp-inspired, Interceptor-styled Friends & Direct Chats screen.
class FriendsScreen extends StatefulWidget {
  const FriendsScreen({
    super.key,
    this.showBackButton = true,
    this.onBrowsePeople,
  });

  final bool showBackButton;
  final VoidCallback? onBrowsePeople;

  /// Sorts friend rows with the latest timed message first, followed by
  /// friends without chat timestamps sorted alphabetically by display name.
  static List<Map<String, dynamic>> sortFriendUsers(
    List<Map<String, dynamic>> users,
    int? Function(String uid) timeMillisForUid,
  ) {
    final sorted = List<Map<String, dynamic>>.from(users);
    sorted.sort((a, b) {
      final uidA = (a['uid'] ?? '').toString();
      final uidB = (b['uid'] ?? '').toString();
      final timeA = timeMillisForUid(uidA);
      final timeB = timeMillisForUid(uidB);

      if (timeA != null && timeB != null) {
        final cmp = timeB.compareTo(timeA);
        if (cmp != 0) return cmp;
      } else if (timeA != null) {
        return -1;
      } else if (timeB != null) {
        return 1;
      }

      final nameA = UtopiaApp.sanitizeDisplayName(
        (a['displayName'] ?? '').toString(),
      ).toLowerCase();
      final nameB = UtopiaApp.sanitizeDisplayName(
        (b['displayName'] ?? '').toString(),
      ).toLowerCase();
      final nameCmp = nameA.compareTo(nameB);
      if (nameCmp != 0) return nameCmp;
      return uidA.compareTo(uidB);
    });
    return sorted;
  }

  @override
  State<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends State<FriendsScreen> {
  final ChatService _chatService = ChatService();
  final FollowService _followService = FollowService();

  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  bool _isSearchFocused = false;
  _FriendsFilter _activeFilter = _FriendsFilter.all;
  Map<String, dynamic>? _selectedChatUser;

  // Live stream state
  StreamSubscription<User?>? _authSub;
  StreamSubscription<Map<String, Map<String, dynamic>>>? _recentChatsSub;
  StreamSubscription<List<String>>? _linkedUidsSub;
  StreamSubscription<int>? _pendingReqSub;
  final List<StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>
      _userBatchSubs = [];
  Timer? _streamsRetryTimer;
  String _activeStreamUid = '';

  bool _hasRecentChatsSnapshot = false;
  bool _hasLinkedSnapshot = false;
  bool _hasUsersSnapshot = false;
  bool _cacheLoaded = false;
  String? _loadError;

  Map<String, Map<String, dynamic>> _bestChatMetaByUid = {};
  Set<String> _linkedUids = {};
  int _pendingRequestsCount = 0;

  Set<String> _subscribedUserUids = {};
  final Map<int, List<Map<String, dynamic>>> _usersByBatch = {};
  final Map<String, Map<String, dynamic>> _liveUsersByUid = {};

  // Fallback previews for legacy chat docs missing lastMessage/lastMessageTime
  final Set<String> _backfilledChatIds = {};
  final Map<String, _CachedChatSummary> _fallbackSummaries = {};

  // Local SharedPreferences caches for instant cold paint
  Map<String, _CachedChatSummary> _chatSummaryCache = {};
  Map<String, Map<String, dynamic>> _userDataCache = {};
  Timer? _cachePersistTimer;

  static const String _summaryCacheKeyPrefix = 'friends_chat_summary_v2_';
  static const String _userCacheKeyPrefix = 'friends_user_data_v2_';

  String get _currentUid => FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void initState() {
    super.initState();
    _searchFocusNode.addListener(_onSearchFocusChange);
    _searchController.addListener(_onSearchTextChange);
    _loadLocalCache();
    _startStreams();
    try {
      _authSub = FirebaseAuth.instance.authStateChanges().listen((user) {
        final nextUid = user?.uid ?? '';
        if (nextUid != _activeStreamUid) {
          _loadLocalCache();
          _startStreams();
        }
      });
    } catch (_) {}
  }

  void _onSearchFocusChange() {
    if (mounted) {
      setState(() => _isSearchFocused = _searchFocusNode.hasFocus);
    }
  }

  void _onSearchTextChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _cachePersistTimer?.cancel();
    _streamsRetryTimer?.cancel();
    _authSub?.cancel();
    _recentChatsSub?.cancel();
    _linkedUidsSub?.cancel();
    _pendingReqSub?.cancel();
    for (final sub in _userBatchSubs) {
      sub.cancel();
    }
    _searchFocusNode.removeListener(_onSearchFocusChange);
    _searchController.removeListener(_onSearchTextChange);
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadLocalCache() async {
    final uid = _currentUid;
    if (uid.isEmpty) {
      if (mounted) setState(() => _cacheLoaded = true);
      return;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final summaryJson = prefs.getString('$_summaryCacheKeyPrefix$uid');
      if (summaryJson != null && !_hasRecentChatsSnapshot) {
        final decoded = json.decode(summaryJson) as Map<String, dynamic>;
        _chatSummaryCache = decoded.map(
          (k, v) => MapEntry(
            k,
            _CachedChatSummary.fromJson(Map<String, dynamic>.from(v as Map)),
          ),
        );
      }

      final userJson = prefs.getString('$_userCacheKeyPrefix$uid');
      if (userJson != null && !_hasUsersSnapshot) {
        final decoded = json.decode(userJson) as Map<String, dynamic>;
        _userDataCache = decoded.map(
          (k, v) => MapEntry(k, Map<String, dynamic>.from(v as Map)),
        );
      }
    } catch (_) {
      // Ignore corrupt cache and rebuild from Firestore
    }

    if (mounted) setState(() => _cacheLoaded = true);
  }

  void _scheduleCachePersist() {
    final uid = _currentUid;
    if (uid.isEmpty) return;

    _cachePersistTimer?.cancel();
    _cachePersistTimer = Timer(const Duration(milliseconds: 500), () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (_chatSummaryCache.isNotEmpty) {
          final encodedSummaries = _chatSummaryCache.map(
            (k, v) => MapEntry(k, v.toJson()),
          );
          await prefs.setString(
            '$_summaryCacheKeyPrefix$uid',
            json.encode(encodedSummaries),
          );
        } else {
          await prefs.remove('$_summaryCacheKeyPrefix$uid');
        }
        if (_userDataCache.isNotEmpty) {
          final safeUsers = _userDataCache.map(
            (k, v) => MapEntry(k, {
              'uid': v['uid'],
              'displayName': v['displayName'],
              'email': v['email'],
              'photoUrl': v['photoUrl'],
              'bio': v['bio'],
              'role': v['role'],
              'moderatorVerified': v['moderatorVerified'],
              'moderatorExpiresAt': v['moderatorExpiresAt'] is Timestamp
                  ? (v['moderatorExpiresAt'] as Timestamp)
                      .millisecondsSinceEpoch
                  : v['moderatorExpiresAt'],
              'branch': v['branch'],
            }),
          );
          await prefs.setString(
            '$_userCacheKeyPrefix$uid',
            json.encode(safeUsers),
          );
        }
      } catch (_) {}
    });
  }

  void _scheduleStreamsRetry() {
    if (!mounted) return;
    _streamsRetryTimer?.cancel();
    _streamsRetryTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        _startStreams();
      }
    });
  }

  void _startStreams() {
    final uid = _currentUid;
    _activeStreamUid = uid;
    _streamsRetryTimer?.cancel();

    if (uid.isEmpty) {
      _hasRecentChatsSnapshot = true;
      _hasLinkedSnapshot = true;
      _hasUsersSnapshot = true;
      return;
    }

    _recentChatsSub?.cancel();
    _linkedUidsSub?.cancel();
    _pendingReqSub?.cancel();

    _recentChatsSub = _chatService.recentChatsStream().listen(
      (recentChats) {
        final bestByUid = _computeBestChatMetaByUid(recentChats, uid);
        final updatedSummaries = <String, _CachedChatSummary>{};

        for (final entry in bestByUid.entries) {
          final otherUid = entry.key;
          final meta = entry.value;
          final msg = _extractMessagePreview(meta);
          final timeMillis = _extractChatTimeMillis(meta);
          final senderId = (meta['lastMessageSenderId'] ?? '').toString();
          final isRead = meta['lastMessageRead'] == true;
          final unread = (meta['unreadCount_$uid'] as num?)?.toInt() ?? 0;
          final chatId = (meta['_docId'] ?? '').toString();

          if (msg.isNotEmpty || timeMillis != null || unread > 0) {
            final fallback = _fallbackSummaries[otherUid];
            final prevCached = _chatSummaryCache[otherUid];
            final effectiveTime =
                timeMillis ??
                fallback?.lastMessageTimeMillis ??
                prevCached?.lastMessageTimeMillis;
            final effectiveMsg = msg.isNotEmpty
                ? msg
                : (fallback?.lastMessage ?? prevCached?.lastMessage ?? '');
            final effectiveSender = senderId.isNotEmpty
                ? senderId
                : (fallback?.lastMessageSenderId ??
                      prevCached?.lastMessageSenderId ??
                      '');

            updatedSummaries[otherUid] = _CachedChatSummary(
              lastMessage: effectiveMsg,
              lastMessageTimeMillis: effectiveTime,
              lastMessageSenderId: effectiveSender,
              lastMessageRead: isRead,
              unreadCount: unread,
            );

            if (timeMillis == null &&
                chatId.isNotEmpty &&
                !_backfilledChatIds.contains(chatId)) {
              _backfillChatPreviewIfNeeded(chatId, otherUid);
            }
          } else {
            _fallbackSummaries.remove(otherUid);
            if (chatId.isNotEmpty && !_backfilledChatIds.contains(chatId)) {
              _backfillChatPreviewIfNeeded(chatId, otherUid);
            }
          }
        }

        if (!mounted) return;
        setState(() {
          _hasRecentChatsSnapshot = true;
          _loadError = null;
          _bestChatMetaByUid = bestByUid;
          _chatSummaryCache = updatedSummaries;
        });
        _scheduleCachePersist();
        _syncUserSubscriptions();
      },
      onError: (e) {
        debugPrint('[FRIENDS] recentChatsStream error: $e');
        if (!mounted) return;
        setState(() {
          _hasRecentChatsSnapshot = true;
          _loadError = 'Could not sync recent chats.';
        });
        _scheduleStreamsRetry();
      },
    );

    _linkedUidsSub = _followService.linkedUidsStream(uid).listen(
      (uids) {
        if (!mounted) return;
        setState(() {
          _hasLinkedSnapshot = true;
          _loadError = null;
          _linkedUids = uids.where((id) => id.isNotEmpty && id != uid).toSet();
        });
        _syncUserSubscriptions();
      },
      onError: (e) {
        debugPrint('[FRIENDS] linkedUidsStream error: $e');
        if (!mounted) return;
        setState(() {
          _hasLinkedSnapshot = true;
          _loadError = 'Could not load friends.';
        });
        _scheduleStreamsRetry();
      },
    );

    _pendingReqSub = _followService.pendingRequestsCountStream(uid).listen(
      (reqCount) {
        if (!mounted) return;
        if (_pendingRequestsCount != reqCount) {
          setState(() => _pendingRequestsCount = reqCount);
        }
      },
      onError: (_) {},
    );
  }

  /// Picks the freshest chat document per peer UID so sorting and row previews
  /// always come from the exact same document.
  Map<String, Map<String, dynamic>> _computeBestChatMetaByUid(
    Map<String, Map<String, dynamic>> recentChats,
    String currentUid,
  ) {
    final result = <String, Map<String, dynamic>>{};

    for (final entry in recentChats.entries) {
      final chat = entry.value;
      final participants = (chat['participants'] as List<dynamic>? ?? const [])
          .map((p) => p.toString())
          .toList();

      var otherUid = participants.firstWhere(
        (p) => p != currentUid && p.isNotEmpty,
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

      if (otherUid.isEmpty || otherUid == currentUid) continue;

      final enriched = Map<String, dynamic>.from(chat)..['_docId'] = entry.key;
      final candidateMillis = _extractChatTimeMillis(enriched) ?? -1;
      final existing = result[otherUid];
      if (existing == null) {
        result[otherUid] = enriched;
      } else {
        final existingMillis = _extractChatTimeMillis(existing) ?? -1;
        final existingMsg = _extractMessagePreview(existing);
        final candidateMsg = _extractMessagePreview(enriched);
        if (candidateMillis > existingMillis ||
            (candidateMillis == existingMillis &&
                candidateMsg.isNotEmpty &&
                existingMsg.isEmpty)) {
          result[otherUid] = enriched;
        }
      }
    }

    return result;
  }

  Future<void> _backfillChatPreviewIfNeeded(
    String chatId,
    String otherUid,
  ) async {
    _backfilledChatIds.add(chatId);
    try {
      final snap = await FirebaseFirestore.instance
          .collection('chats')
          .doc(chatId)
          .collection('messages')
          .orderBy('timestamp', descending: true)
          .limit(5)
          .get();

      for (final doc in snap.docs) {
        final data = doc.data();
        if (data['deleted'] == true) continue;

        final mediaType = (data['mediaType'] ?? '').toString();
        final fileName = (data['fileName'] ?? '').toString();
        final rawText = (data['caption'] ?? data['text'] ?? '').toString().trim();
        final preview = switch (mediaType) {
          'gif' => '👾 GIF',
          'sticker' => '🎨 Sticker',
          'image' => rawText.isNotEmpty ? '📷 $rawText' : '📷 Photo',
          'file' => fileName.isNotEmpty ? '📎 $fileName' : '📎 File',
          _ => rawText,
        };
        final ts = _parseMillis(data['timestamp']);
        final senderId = (data['senderId'] ?? '').toString();
        final isRead = data['read'] == true;

        if (!mounted) return;
        final nextFallback = _CachedChatSummary(
          lastMessage: preview,
          lastMessageTimeMillis: ts,
          lastMessageSenderId: senderId,
          lastMessageRead: isRead,
          unreadCount:
              (_bestChatMetaByUid[otherUid]?['unreadCount_$_currentUid']
                      as num?)
                  ?.toInt() ??
              0,
        );
        setState(() {
          _fallbackSummaries[otherUid] = nextFallback;
          if (_extractChatTimeMillis(_bestChatMetaByUid[otherUid]) == null) {
            _chatSummaryCache[otherUid] = nextFallback;
          }
        });
        _scheduleCachePersist();
        break;
      }
    } catch (_) {}
  }

  void _syncUserSubscriptions() {
    final targetUids = <String>{
      ..._linkedUids,
      ..._bestChatMetaByUid.keys,
    }..remove(_currentUid)..remove('');

    // Avoid tearing down Firestore listeners if the UID set hasn't changed.
    if (targetUids.length == _subscribedUserUids.length &&
        targetUids.containsAll(_subscribedUserUids)) {
      if (targetUids.isEmpty && !_hasUsersSnapshot && mounted) {
        setState(() => _hasUsersSnapshot = true);
      }
      return;
    }

    _subscribedUserUids = targetUids;
    for (final sub in _userBatchSubs) {
      sub.cancel();
    }
    _userBatchSubs.clear();
    _usersByBatch.clear();

    if (targetUids.isEmpty) {
      if (mounted) {
        setState(() {
          _liveUsersByUid.clear();
          _hasUsersSnapshot = true;
        });
      }
      return;
    }

    final uidsList = targetUids.toList()..sort();
    final batches = <List<String>>[];
    for (var i = 0; i < uidsList.length; i += 30) {
      batches.add(
        uidsList.sublist(
          i,
          i + 30 > uidsList.length ? uidsList.length : i + 30,
        ),
      );
    }

    for (var batchIdx = 0; batchIdx < batches.length; batchIdx++) {
      final batch = batches[batchIdx];
      final sub = FirebaseFirestore.instance
          .collection('users')
          .where(FieldPath.documentId, whereIn: batch)
          .snapshots()
          .listen(
        (qs) {
          _usersByBatch[batchIdx] = qs.docs
              .map((doc) => {'uid': doc.id, ...doc.data()})
              .toList();

          final merged = <String, Map<String, dynamic>>{
            for (final entry in _liveUsersByUid.entries)
              if (_subscribedUserUids.contains(entry.key))
                entry.key: entry.value,
          };
          for (final list in _usersByBatch.values) {
            for (final user in list) {
              merged[user['uid'].toString()] = user;
            }
          }

          if (!mounted) return;
          setState(() {
            _liveUsersByUid
              ..clear()
              ..addAll(merged);
            _hasUsersSnapshot = true;
            _userDataCache = Map<String, Map<String, dynamic>>.from(merged);
          });
          _scheduleCachePersist();
        },
        onError: (_) {
          if (!mounted) return;
          setState(() => _hasUsersSnapshot = true);
        },
      );
      _userBatchSubs.add(sub);
    }
  }

  static int? _parseMillis(dynamic raw) {
    if (raw == null) return null;
    if (raw is Timestamp) return raw.toDate().millisecondsSinceEpoch;
    if (raw is DateTime) return raw.millisecondsSinceEpoch;
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return DateTime.tryParse(raw)?.millisecondsSinceEpoch;
    return null;
  }

  static int? _extractChatTimeMillis(Map<String, dynamic>? meta) {
    return ChatService.extractLastMessageTimeMillis(meta);
  }

  static String _extractMessagePreview(Map<String, dynamic>? meta) {
    if (meta == null) return '';
    final raw = (meta['lastMessageRaw'] ?? '').toString().trim();
    if (raw.isNotEmpty) return raw;
    final preview = (meta['lastMessage'] ?? '').toString().trim();
    if (preview.isNotEmpty) return preview;
    final alt = (meta['last_message'] ?? meta['message'] ?? meta['text'] ?? '')
        .toString()
        .trim();
    return alt;
  }

  static bool _isUserOnline(Map<String, dynamic> user) {
    final lastSeen = user['lastSeen'];
    return lastSeen is Timestamp &&
        DateTime.now().difference(lastSeen.toDate()) <=
            const Duration(minutes: 5);
  }

  static bool _isPeerTyping(Map<String, dynamic>? meta, String otherUid) {
    if (meta == null) return false;
    if (meta['typing_$otherUid'] != true) return false;
    final updatedAt = meta['typingUpdatedAt_$otherUid'];
    if (updatedAt is Timestamp) {
      return DateTime.now().difference(updatedAt.toDate()).inSeconds <= 15;
    }
    return true;
  }

  _CachedChatSummary _effectiveSummaryFor(String uid) {
    final liveMeta = _bestChatMetaByUid[uid];
    final fallback = _fallbackSummaries[uid];
    final cached = _chatSummaryCache[uid];

    if (liveMeta != null) {
      final liveMsg = _extractMessagePreview(liveMeta);
      final liveTime = _extractChatTimeMillis(liveMeta);
      final liveSender = (liveMeta['lastMessageSenderId'] ?? '').toString();
      final liveRead = liveMeta['lastMessageRead'] == true;
      final liveUnread =
          (liveMeta['unreadCount_$_currentUid'] as num?)?.toInt() ?? 0;

      if (liveMsg.isNotEmpty || liveTime != null) {
        return _CachedChatSummary(
          lastMessage: liveMsg.isNotEmpty
              ? liveMsg
              : (fallback?.lastMessage ?? cached?.lastMessage ?? ''),
          lastMessageTimeMillis:
              liveTime ??
              fallback?.lastMessageTimeMillis ??
              cached?.lastMessageTimeMillis,
          lastMessageSenderId: liveSender.isNotEmpty
              ? liveSender
              : (fallback?.lastMessageSenderId ??
                    cached?.lastMessageSenderId ??
                    ''),
          lastMessageRead: liveRead,
          unreadCount: liveUnread,
        );
      }

      if (fallback != null) {
        return _CachedChatSummary(
          lastMessage: fallback.lastMessage,
          lastMessageTimeMillis: fallback.lastMessageTimeMillis,
          lastMessageSenderId: fallback.lastMessageSenderId,
          lastMessageRead: fallback.lastMessageRead,
          unreadCount: liveUnread,
        );
      }

      if (liveUnread > 0 && cached != null) {
        return _CachedChatSummary(
          lastMessage: cached.lastMessage,
          lastMessageTimeMillis: cached.lastMessageTimeMillis,
          lastMessageSenderId: cached.lastMessageSenderId,
          lastMessageRead: cached.lastMessageRead,
          unreadCount: liveUnread,
        );
      }
    }

    if (fallback != null) return fallback;
    if (cached != null) return cached;

    return const _CachedChatSummary(
      lastMessage: '',
      lastMessageTimeMillis: null,
      lastMessageSenderId: '',
      lastMessageRead: false,
      unreadCount: 0,
    );
  }

  List<Map<String, dynamic>> _resolvedUsers() {
    if (_liveUsersByUid.isNotEmpty) {
      return _liveUsersByUid.values.toList();
    }
    if (_hasUsersSnapshot && _subscribedUserUids.isEmpty) {
      return const [];
    }
    if (_userDataCache.isNotEmpty) {
      if (_subscribedUserUids.isEmpty) {
        return _userDataCache.values.toList();
      }
      return _userDataCache.values
          .where((u) => _subscribedUserUids.contains(u['uid'].toString()))
          .toList();
    }
    return const [];
  }

  Future<void> _openChat(Map<String, dynamic> user) async {
    _searchFocusNode.unfocus();
    if (MediaQuery.sizeOf(context).width >= 960) {
      HapticFeedback.selectionClick();
      setState(() => _selectedChatUser = user);
      return;
    }
    final uid = user['uid'].toString();
    final displayName = UtopiaApp.sanitizeDisplayName(
      (user['displayName'] ?? 'Friend').toString(),
    );
    await Navigator.of(context).push(
      buildForwardRoute(
        ChatScreen(
          otherUserId: uid,
          displayName: displayName,
          email: (user['email'] ?? '').toString(),
          photoUrl: user['photoUrl']?.toString(),
        ),
      ),
    );
    if (!mounted) return;
    if (_loadError != null) {
      _startStreams();
    } else {
      setState(() {});
    }
  }

  void _openProfile(Map<String, dynamic> user) {
    _searchFocusNode.unfocus();
    final uid = user['uid'].toString();
    final displayName = UtopiaApp.sanitizeDisplayName(
      (user['displayName'] ?? 'Friend').toString(),
    );
    Navigator.of(context).push(
      buildForwardRoute(
        UserProfileScreen(
          uid: uid,
          displayName: displayName,
          email: (user['email'] ?? '').toString(),
          photoUrl: user['photoUrl']?.toString(),
        ),
      ),
    );
  }

  void _showRowActions(
    Map<String, dynamic> user,
    _CachedChatSummary summary,
  ) {
    HapticFeedback.mediumImpact();
    final cs = Theme.of(context).colorScheme;
    final uid = user['uid'].toString();
    final name = UtopiaApp.sanitizeDisplayName(
      (user['displayName'] ?? 'Friend').toString(),
    );
    final isLinked = _linkedUids.contains(uid);

    showModalBottomSheet(
      context: context,
      backgroundColor: cs.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  name,
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                if (summary.unreadCount > 0)
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    leading: Icon(
                      Icons.mark_chat_read_outlined,
                      color: cs.primary,
                    ),
                    title: Text(
                      'Mark as read',
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onTap: () async {
                      Navigator.pop(sheetCtx);
                      await _chatService.markChatRead(uid);
                    },
                  ),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  leading: Icon(
                    Icons.person_outline_rounded,
                    color: cs.onSurfaceVariant,
                  ),
                  title: Text(
                    'View profile',
                    style: GoogleFonts.inter(
                      color: cs.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _openProfile(user);
                  },
                ),
                if (summary.lastMessageTimeMillis != null ||
                    summary.lastMessage.isNotEmpty)
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    leading: Icon(
                      Icons.cleaning_services_outlined,
                      color: cs.onSurfaceVariant,
                    ),
                    title: Text(
                      'Clear chat',
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      _confirmClearChat(uid, name);
                    },
                  ),
                if (isLinked)
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    leading: Icon(Icons.person_remove_outlined, color: cs.error),
                    title: Text(
                      'Unfriend',
                      style: GoogleFonts.inter(
                        color: cs.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      _confirmUnlink(uid, name);
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _confirmClearChat(String otherUid, String name) async {
    final cs = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cs.surfaceContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(
          'Clear chat with $name?',
          style: GoogleFonts.inter(
            color: cs.onSurface,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          'This removes all messages in this conversation for both sides.',
          style: GoogleFonts.inter(color: cs.onSurfaceVariant, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: cs.error,
              foregroundColor: cs.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await _chatService.clearChatHistory(otherUid);
      setState(() {
        _chatSummaryCache.remove(otherUid);
        _fallbackSummaries.remove(otherUid);
      });
      _scheduleCachePersist();
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Chat cleared',
          tone: UtopiaSnackBarTone.info,
        );
      }
    } catch (e) {
      debugPrint('[FRIENDS] Could not clear chat: $e');
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Could not clear chat',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  Future<void> _confirmUnlink(String otherUid, String name) async {
    final cs = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cs.surfaceContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(
          'Unfriend $name?',
          style: GoogleFonts.inter(
            color: cs.onSurface,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          'You will no longer be friends with $name.',
          style: GoogleFonts.inter(color: cs.onSurfaceVariant, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: cs.error,
              foregroundColor: cs.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Unfriend'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await _followService.unlink(otherUid);
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Removed $name from friends',
          tone: UtopiaSnackBarTone.info,
        );
      }
    } catch (e) {
      debugPrint('[FRIENDS] Could not unlink friend: $e');
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Could not unfriend',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final allUsers = _resolvedUsers();

    // Determine whether we are still waiting on initial data without any cache
    final waitingForInitialData =
        !_cacheLoaded ||
        ((!_hasRecentChatsSnapshot || !_hasLinkedSnapshot) &&
            allUsers.isEmpty) ||
        (_subscribedUserUids.isNotEmpty &&
            !_hasUsersSnapshot &&
            allUsers.isEmpty);

    // Compute counts across all users
    var unreadChatCount = 0;
    var onlineCount = 0;
    for (final u in allUsers) {
      final uid = u['uid'].toString();
      if (_effectiveSummaryFor(uid).unreadCount > 0) unreadChatCount++;
      if (_isUserOnline(u)) onlineCount++;
    }

    final query = _searchController.text.trim().toLowerCase();

    // Filter by active chip + search query
    final filtered = FriendsScreen.sortFriendUsers(
      allUsers.where((u) {
        final uid = u['uid'].toString();
        final summary = _effectiveSummaryFor(uid);

        if (_activeFilter == _FriendsFilter.unread && summary.unreadCount <= 0) {
          return false;
        }
        if (_activeFilter == _FriendsFilter.online && !_isUserOnline(u)) {
          return false;
        }

        if (query.isEmpty) return true;
        final name = (u['displayName'] ?? '').toString().toLowerCase();
        final email = (u['email'] ?? '').toString().toLowerCase();
        final branch = (u['branch'] ?? '').toString().toLowerCase();
        final lastMsg = summary.lastMessage.toLowerCase();
        return name.contains(query) ||
            email.contains(query) ||
            branch.contains(query) ||
            lastMsg.contains(query);
      }).toList(),
      (uid) => _effectiveSummaryFor(uid).lastMessageTimeMillis,
    );

    final subtitleText = unreadChatCount > 0
        ? '$unreadChatCount unread • ${allUsers.length} chats'
        : (allUsers.isNotEmpty
            ? '${allUsers.length} ${allUsers.length == 1 ? 'friend' : 'friends'}'
            : 'Direct messages');

    final desktopScope = DesktopShellScope.maybeOf(context);
    final isSplitPane = MediaQuery.sizeOf(context).width >= 960;

    final listPane = SafeArea(
      bottom: false,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => _searchFocusNode.unfocus(),
        child: CustomScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              // ── 1. Interceptor Header ─────────────────────────────────────
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 12, 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (widget.showBackButton && Navigator.canPop(context)) ...[
                        IconButton(
                          icon: const Icon(Icons.arrow_back_rounded),
                          color: cs.onSurface,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          onPressed: () => Navigator.pop(context),
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text.rich(
                              TextSpan(
                                text: 'friends',
                                style: AppearancePrefs.displayStyle(
                                  color: cs.onSurface,
                                  fontSize: 32,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -1.2,
                                ),
                                children: [
                                  TextSpan(
                                    text: '.',
                                    style: TextStyle(color: cs.primary),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subtitleText,
                              style: GoogleFonts.inter(
                                color: cs.onSurfaceVariant,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Link Requests Icon Button
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          IconButton(
                            onPressed: () {
                              _searchFocusNode.unfocus();
                              Navigator.of(context).push(
                                buildForwardRoute(
                                  FollowRequestsScreen(
                                    currentUid: _currentUid,
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.person_add_outlined),
                            color: _pendingRequestsCount > 0
                                ? cs.primary
                                : cs.onSurfaceVariant,
                            iconSize: 22,
                            tooltip: 'Friend Requests',
                          ),
                          if (_pendingRequestsCount > 0)
                            Positioned(
                              right: 7,
                              top: 7,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4.5,
                                  vertical: 1,
                                ),
                                constraints: const BoxConstraints(
                                  minWidth: 16,
                                  minHeight: 16,
                                ),
                                decoration: BoxDecoration(
                                  color: cs.primary,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Center(
                                  child: Text(
                                    _pendingRequestsCount > 9
                                        ? '9+'
                                        : '$_pendingRequestsCount',
                                    style: GoogleFonts.inter(
                                      color: cs.onPrimary,
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              // ── 2. Interceptor Pill Search Bar ────────────────────────────
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          height: 48,
                          decoration: BoxDecoration(
                            color: _isSearchFocused
                                ? cs.surfaceContainerHighest
                                : cs.surfaceContainerHigh,
                            borderRadius: M3Shapes.fullRadius,
                            border: Border.all(
                              color: _isSearchFocused
                                  ? cs.primary
                                  : Colors.transparent,
                              width: 1.4,
                            ),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(
                            children: [
                              Icon(
                                Icons.search_rounded,
                                color: _isSearchFocused
                                    ? cs.primary
                                    : cs.onSurfaceVariant,
                                size: 20,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextField(
                                  controller: _searchController,
                                  focusNode: _searchFocusNode,
                                  textInputAction: TextInputAction.search,
                                  onSubmitted: (_) =>
                                      _searchFocusNode.unfocus(),
                                  cursorColor: cs.primary,
                                  style: GoogleFonts.inter(
                                    color: cs.onSurface,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                  decoration: InputDecoration(
                                    hintText: 'Search friends or messages...',
                                    hintStyle: GoogleFonts.inter(
                                      color: cs.onSurfaceVariant
                                          .withValues(alpha: 0.7),
                                      fontSize: 14,
                                      fontWeight: FontWeight.w400,
                                    ),
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    isDense: true,
                                    filled: false,
                                    contentPadding: EdgeInsets.zero,
                                  ),
                                ),
                              ),
                              if (_searchController.text.isNotEmpty)
                                GestureDetector(
                                  onTap: () {
                                    HapticFeedback.lightImpact();
                                    _searchController.clear();
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.all(4),
                                    decoration: BoxDecoration(
                                      color: cs.surfaceContainerLowest,
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      Icons.close_rounded,
                                      color: cs.onSurfaceVariant,
                                      size: 15,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (_isSearchFocused ||
                          _searchController.text.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: () {
                            HapticFeedback.lightImpact();
                            _searchFocusNode.unfocus();
                            _searchController.clear();
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: cs.primary,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 10,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            'Cancel',
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // ── 3. Filter Pills (All / Unread / Online) ───────────────────
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 2, 0, 10),
                  child: SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      children: [
                        _FilterChipPill(
                          label: 'All',
                          count: allUsers.length,
                          selected: _activeFilter == _FriendsFilter.all,
                          onTap: () =>
                              setState(() => _activeFilter = _FriendsFilter.all),
                        ),
                        const SizedBox(width: 8),
                        _FilterChipPill(
                          label: 'Unread',
                          count: unreadChatCount,
                          selected: _activeFilter == _FriendsFilter.unread,
                          onTap: () => setState(
                            () => _activeFilter = _FriendsFilter.unread,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _FilterChipPill(
                          label: 'Online',
                          count: onlineCount,
                          selected: _activeFilter == _FriendsFilter.online,
                          onTap: () => setState(
                            () => _activeFilter = _FriendsFilter.online,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // ── 3b. Discovery Tip Box ─────────────────────────────────────
              SliverToBoxAdapter(
                child: DoYouKnowBox(
                  sectionId: 'friends',
                  margin: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  tips: [
                    DoYouKnowTip(
                      title: 'Filter unread or online',
                      description:
                          'Jump straight to unread chats or online friends.',
                      actionLabel: _activeFilter == _FriendsFilter.unread
                          ? 'All'
                          : 'Unread',
                      onAction: () => setState(() {
                        _activeFilter = _activeFilter == _FriendsFilter.unread
                            ? _FriendsFilter.all
                            : _FriendsFilter.unread;
                      }),
                    ),
                    DoYouKnowTip(
                      title: 'Check pending friend requests',
                      description:
                          'Tap the top-right icon to accept incoming requests.',
                      actionLabel: 'Requests',
                      onAction: () {
                        _searchFocusNode.unfocus();
                        Navigator.of(context).push(
                          buildForwardRoute(
                            FollowRequestsScreen(currentUid: _currentUid),
                          ),
                        );
                      },
                    ),
                    const DoYouKnowTip(
                      title: 'Howdy from People',
                      description:
                          'Long-press anyone in People to quick-peek and send a howdy.',
                    ),
                  ],
                ),
              ),

              // ── 4. Pending Link Requests Inline Banner ────────────────────
              if (_pendingRequestsCount > 0)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                    child: Material(
                      color: cs.surfaceContainer,
                      borderRadius: BorderRadius.circular(18),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () {
                          _searchFocusNode.unfocus();
                          Navigator.of(context).push(
                            buildForwardRoute(
                              FollowRequestsScreen(currentUid: _currentUid),
                            ),
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: cs.primaryContainer,
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.person_add_alt_1_rounded,
                                  color: cs.onPrimaryContainer,
                                  size: 19,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _pendingRequestsCount == 1
                                          ? '1 new friend request'
                                          : '$_pendingRequestsCount new friend requests',
                                      style: GoogleFonts.inter(
                                        color: cs.onSurface,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      'Tap to accept or decline',
                                      style: GoogleFonts.inter(
                                        color: cs.onSurfaceVariant,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: cs.onSurfaceVariant,
                                size: 20,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

              // ── 5. Main Content States ────────────────────────────────────
              if (waitingForInitialData)
                const SliverToBoxAdapter(child: _FriendsSkeleton())
              else if (_loadError != null && allUsers.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _FriendsEmptyState(
                    icon: Icons.wifi_off_rounded,
                    title: 'Couldn\'t load chats',
                    subtitle: _loadError!,
                    actionLabel: 'Retry',
                    onAction: () {
                      setState(() {
                        _loadError = null;
                        _hasRecentChatsSnapshot = false;
                        _hasLinkedSnapshot = false;
                      });
                      _startStreams();
                    },
                  ),
                )
              else if (allUsers.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _FriendsEmptyState(
                    icon: Icons.forum_outlined,
                    title: 'No friends or chats yet',
                    subtitle:
                        'Add friends in People to start messaging.',
                    actionLabel: 'Browse People',
                    onAction: () {
                      if (widget.onBrowsePeople != null) {
                        widget.onBrowsePeople!();
                      } else if (desktopScope != null) {
                        desktopScope.onSelectTab(DesktopTab.people);
                      } else {
                        Navigator.of(context).push(
                          buildForwardRoute(const PeopleScreen()),
                        );
                      }
                    },
                  ),
                )
              else if (filtered.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _FriendsEmptyState(
                    icon: _activeFilter == _FriendsFilter.unread
                        ? Icons.mark_chat_read_outlined
                        : Icons.search_off_rounded,
                    title: _activeFilter == _FriendsFilter.unread &&
                            query.isEmpty
                        ? 'All caught up'
                        : (_activeFilter == _FriendsFilter.online &&
                                query.isEmpty
                            ? 'No friends online right now'
                            : 'No matching chats'),
                    subtitle: query.isNotEmpty
                        ? 'Try a different name, branch, or message.'
                        : 'Switch back to All to see all friends.',
                    actionLabel: 'Show all',
                    onAction: () {
                      _searchController.clear();
                      setState(() => _activeFilter = _FriendsFilter.all);
                    },
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.only(
                    top: 2,
                    bottom: MediaQuery.paddingOf(context).bottom + 24,
                  ),
                  sliver: SliverList.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => Divider(
                      color: cs.outlineVariant.withValues(alpha: 0.2),
                      height: 1,
                      thickness: 0.5,
                      indent: 84,
                      endIndent: 20,
                    ),
                    itemBuilder: (context, index) {
                      final user = filtered[index];
                      final uid = user['uid'].toString();
                      final summary = _effectiveSummaryFor(uid);
                      final isTyping =
                          _isPeerTyping(_bestChatMetaByUid[uid], uid);

                      return _FriendRow(
                        key: ValueKey('friend-$uid'),
                        user: user,
                        summary: summary,
                        currentUid: _currentUid,
                        isTyping: isTyping,
                        selected: isSplitPane &&
                            _selectedChatUser?['uid']?.toString() == uid,
                        onTap: () => _openChat(user),
                        onAvatarTap: () => _openProfile(user),
                        onLongPress: () => _showRowActions(user, summary),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
    );

    if (!isSplitPane) {
      return Scaffold(
        backgroundColor: cs.surfaceContainerLowest,
        body: listPane,
      );
    }

    final selected = _selectedChatUser;
    final selectedUid = selected?['uid']?.toString() ?? '';
    final selectedName = selected != null
        ? UtopiaApp.sanitizeDisplayName(
            (selected['displayName'] ?? 'Friend').toString(),
          )
        : '';

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      body: Row(
        children: [
          SizedBox(
            width: (MediaQuery.sizeOf(context).width * 0.30).clamp(320.0, 400.0),
            child: listPane,
          ),
          VerticalDivider(
            width: 1,
            thickness: 1,
            color: cs.outlineVariant.withValues(alpha: 0.22),
          ),
          Expanded(
            child: selected != null && selectedUid.isNotEmpty
                ? ChatScreen(
                    key: ValueKey('split-chat-$selectedUid'),
                    otherUserId: selectedUid,
                    displayName: selectedName,
                    email: (selected['email'] ?? '').toString(),
                    photoUrl: selected['photoUrl']?.toString(),
                    embedded: true,
                  )
                : Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 60,
                            height: 60,
                            decoration: BoxDecoration(
                              color: cs.surfaceContainer,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.chat_bubble_outline_rounded,
                              size: 26,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Select a conversation',
                            style: GoogleFonts.inter(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.2,
                              color: cs.onSurface,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Choose a friend on the left to start chatting',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

// ─── Filter Pill ──────────────────────────────────────────────────────────────

class _FilterChipPill extends StatelessWidget {
  const _FilterChipPill({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        borderRadius: M3Shapes.fullRadius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: selected ? cs.primaryContainer : cs.surfaceContainer,
            borderRadius: M3Shapes.fullRadius,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: GoogleFonts.inter(
                  color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: GoogleFonts.inter(
                    color: selected
                        ? cs.onPrimaryContainer.withValues(alpha: 0.78)
                        : cs.onSurfaceVariant.withValues(alpha: 0.65),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Friend Row (WhatsApp + Interceptor Minimal) ──────────────────────────────

class _FriendRow extends StatelessWidget {
  const _FriendRow({
    super.key,
    required this.user,
    required this.summary,
    required this.currentUid,
    required this.isTyping,
    this.selected = false,
    required this.onTap,
    required this.onAvatarTap,
    required this.onLongPress,
  });

  final Map<String, dynamic> user;
  final _CachedChatSummary summary;
  final String currentUid;
  final bool isTyping;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onAvatarTap;
  final VoidCallback onLongPress;

  String _formatChatTime(int? millis) {
    if (millis == null) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(millis);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(dt.year, dt.month, dt.day);
    final dayDiff = today.difference(target).inDays;

    if (dayDiff == 0) {
      final hour = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
      final period = dt.hour >= 12 ? 'PM' : 'AM';
      final minute = dt.minute.toString().padLeft(2, '0');
      return '$hour:$minute $period';
    }
    if (dayDiff == 1) {
      return 'Yesterday';
    }
    if (dayDiff > 1 && dayDiff < 7) {
      const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return days[dt.weekday - 1];
    }
    return '${dt.day}/${dt.month}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final displayName = UtopiaApp.sanitizeDisplayName(
      (user['displayName'] ?? 'Friend').toString(),
    );
    final photoUrl = user['photoUrl']?.toString();
    final branch = (user['branch'] ?? '').toString().trim();
    final isOnline = _FriendsScreenState._isUserOnline(user);
    final unreadCount = summary.unreadCount;
    final hasUnread = unreadCount > 0;
    final hasMessage = summary.lastMessage.isNotEmpty;
    final sentByMe =
        summary.lastMessageSenderId.isNotEmpty &&
        summary.lastMessageSenderId == currentUid;
    final timeLabel = _formatChatTime(summary.lastMessageTimeMillis);
    final roleBadge = RoleBadge.fromUserData(user, size: 14);

    return Material(
      color: selected ? cs.surfaceContainerHigh : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        splashColor: cs.primary.withValues(alpha: 0.06),
        highlightColor: cs.primary.withValues(alpha: 0.03),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
        child: Row(
          children: [
            // Avatar (tap for profile)
            GestureDetector(
              onTap: onAvatarTap,
              behavior: HitTestBehavior.opaque,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: cs.primaryContainer,
                    backgroundImage: photoUrl != null && photoUrl.isNotEmpty
                        ? CachedNetworkImageProvider(photoUrl)
                        : null,
                    child: photoUrl == null || photoUrl.isEmpty
                        ? Text(
                            displayName.isEmpty
                                ? 'U'
                                : displayName[0].toUpperCase(),
                            style: GoogleFonts.inter(
                              color: cs.onPrimaryContainer,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          )
                        : null,
                  ),
                  if (isOnline)
                    Positioned(
                      right: -1,
                      bottom: -1,
                      child: Container(
                        width: 13.5,
                        height: 13.5,
                        decoration: BoxDecoration(
                          color: const Color(0xFF22C55E),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: cs.surfaceContainerLowest,
                            width: 2.4,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 14),

            // Name, preview, time & unread badge
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Top row: Name + Badge | Time
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  color: cs.onSurface,
                                  fontSize: 15.5,
                                  fontWeight: hasUnread
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  letterSpacing: -0.2,
                                ),
                              ),
                            ),
                            if (roleBadge is! SizedBox) ...[
                              const SizedBox(width: 5),
                              roleBadge,
                            ],
                          ],
                        ),
                      ),
                      if (timeLabel.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text(
                          timeLabel,
                          style: GoogleFonts.inter(
                            color: hasUnread
                                ? cs.primary
                                : cs.onSurfaceVariant.withValues(alpha: 0.75),
                            fontSize: 11.5,
                            fontWeight: hasUnread
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ] else if (isOnline) ...[
                        const SizedBox(width: 8),
                        Text(
                          'Online',
                          style: GoogleFonts.inter(
                            color: const Color(0xFF22C55E),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3.5),

                  // Bottom row: Typing / Message preview | Unread pill
                  Row(
                    children: [
                      if (isTyping)
                        Expanded(
                          child: Text(
                            'typing...',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              color: cs.primary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        )
                      else ...[
                        if (hasMessage && sentByMe) ...[
                          Icon(
                            summary.lastMessageRead
                                ? Icons.done_all_rounded
                                : Icons.done_rounded,
                            size: 15,
                            color: summary.lastMessageRead
                                ? cs.primary
                                : cs.onSurfaceVariant.withValues(alpha: 0.65),
                          ),
                          const SizedBox(width: 4),
                        ],
                        Expanded(
                          child: Text(
                            hasMessage
                                ? summary.lastMessage
                                : (branch.isNotEmpty
                                    ? branch
                                    : 'Tap to start chatting'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              color: hasUnread
                                  ? cs.onSurface
                                  : cs.onSurfaceVariant.withValues(
                                      alpha: hasMessage ? 0.85 : 0.6,
                                    ),
                              fontSize: 13,
                              fontWeight: hasUnread
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                      ],
                      if (hasUnread) ...[
                        const SizedBox(width: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          constraints: const BoxConstraints(
                            minWidth: 21,
                            minHeight: 21,
                          ),
                          decoration: BoxDecoration(
                            color: cs.primary,
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Center(
                            child: Text(
                              unreadCount > 99 ? '99+' : '$unreadCount',
                              style: GoogleFonts.inter(
                                color: cs.onPrimary,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

// ─── Skeleton / Empty ─────────────────────────────────────────────────────────

class _FriendsSkeleton extends StatelessWidget {
  const _FriendsSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 80),
      child: Center(
        child: M3ExpressiveShapeLoader(size: 64),
      ),
    );
  }
}

class _FriendsEmptyState extends StatelessWidget {
  const _FriendsEmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 28, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: GoogleFonts.inter(
                color: cs.onSurface,
                fontSize: 16.5,
                fontWeight: FontWeight.w600,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              style: GoogleFonts.inter(
                color: cs.onSurfaceVariant,
                fontSize: 13,
                height: 1.4,
              ),
              textAlign: TextAlign.center,
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 18),
              FilledButton.tonal(
                onPressed: onAction,
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: M3Shapes.fullRadius,
                  ),
                ),
                child: Text(
                  actionLabel!,
                  style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

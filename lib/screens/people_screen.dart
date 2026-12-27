import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart';
import '../services/appearance_prefs.dart';
import '../services/chat_service.dart';
import '../services/follow_service.dart';
import '../services/people_interaction_service.dart';
import '../services/role_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/app_motion.dart';
import '../widgets/desktop_shell_scope.dart';
import '../widgets/do_you_know_box.dart';
import '../widgets/instagram_badge.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/report_user_sheet.dart';
import '../widgets/superuser_badge.dart';
import '../widgets/utopia_snackbar.dart';
import '../widgets/utopia_wave_button.dart';
import '../widgets/wave_count_badge.dart';
import 'chat_screen.dart';
import 'follow_requests_screen.dart';
import 'user_profile_screen.dart';

const List<String> kBTechBranches = [
  'Agri Engg',
  'CSE (AI & ML)',
  'CSE (AI & ML - Microsoft)',
  'CSE (AI & ML - Google)',
  'Civil Engg',
  'CSE',
  'CSE (Data Science)',
  'CSE (Data Science - Google)',
  'CSE (Google Cloud)',
  'CSE (SAP)',
  'EEE',
  'ECE',
  'Mechanical Engg',
  'Mining Engg',
  'Petroleum Tech',
];

enum _PeopleMode { all, friends, explore }

enum _FriendsSubFilter { all, unread, online }

class _FriendChatSummary {
  final String lastMessage;
  final int? lastMessageTimeMillis;
  final String lastMessageSenderId;
  final bool lastMessageRead;
  final int unreadCount;

  const _FriendChatSummary({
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

  factory _FriendChatSummary.fromJson(Map<String, dynamic> json) {
    return _FriendChatSummary(
      lastMessage: (json['lastMessage'] ?? '').toString(),
      lastMessageTimeMillis: (json['lastMessageTimeMillis'] as num?)?.toInt(),
      lastMessageSenderId: (json['lastMessageSenderId'] ?? '').toString(),
      lastMessageRead: json['lastMessageRead'] == true,
      unreadCount: (json['unreadCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class PeopleScreen extends StatefulWidget {
  const PeopleScreen({super.key});

  @override
  State<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<PeopleScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final PeopleInteractionService _interactionService =
      PeopleInteractionService();
  final FollowService _followService = FollowService();
  final ChatService _chatService = ChatService();

  _PeopleMode _activeMode = _PeopleMode.all;
  _FriendsSubFilter _friendsSubFilter = _FriendsSubFilter.all;
  String _selectedFilter = 'All'; // 'All', 'Verified', 'My Branch', or Branch
  String _selectedBranch = 'All';

  bool get _isSpecificBranchSelected =>
      _selectedFilter != 'All' &&
      _selectedFilter != 'Verified' &&
      _selectedFilter != 'My Branch';
  bool _hasAutoPromptedBranch = false;
  bool _isSearchFocused = false;
  bool _showScrollToTop = false;

  // Wide desktop split-pane selection when in Friends mode
  Map<String, dynamic>? _selectedChatUser;

  // Streams
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _usersStream;
  StreamSubscription<Map<String, Map<String, dynamic>>>? _recentChatsSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _outgoingFollowsSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _incomingFollowsSub;

  // Link state indexed by peer UID (zero per-card Firestore listeners)
  Map<String, String> _outgoingStatusByUid = {};
  Map<String, String> _incomingStatusByUid = {};
  List<String> _incomingRequestUids = [];

  // Chat state & local cache
  Map<String, Map<String, dynamic>> _bestChatMetaByUid = {};
  final Set<String> _backfilledChatIds = {};
  final Map<String, _FriendChatSummary> _fallbackSummaries = {};
  Map<String, _FriendChatSummary> _chatSummaryCache = {};
  Map<String, Map<String, dynamic>> _userDataCache = {};
  Timer? _cachePersistTimer;

  // Per-card inline loading tracking
  final Set<String> _loadingFollowUids = {};

  static const String _summaryCacheKeyPrefix = 'friends_chat_summary_v2_';
  static const String _userCacheKeyPrefix = 'friends_user_data_v2_';

  String get _currentUid => FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void initState() {
    super.initState();
    _usersStream = FirebaseFirestore.instance
        .collection('users')
        .orderBy('displayName')
        .snapshots();

    _loadLocalCache();
    _startSocialStreams();

    _scrollController.addListener(() {
      final shouldShow =
          _scrollController.hasClients && _scrollController.offset > 350;
      if (shouldShow != _showScrollToTop && mounted) {
        setState(() => _showScrollToTop = shouldShow);
      }
    });

    _searchFocusNode.addListener(() {
      if (mounted) {
        setState(() => _isSearchFocused = _searchFocusNode.hasFocus);
      }
    });

    _searchController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _cachePersistTimer?.cancel();
    _recentChatsSub?.cancel();
    _outgoingFollowsSub?.cancel();
    _incomingFollowsSub?.cancel();
    _scrollController.dispose();
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  // ── Cache & Streams ──────────────────────────────────────────────────────

  Future<void> _loadLocalCache() async {
    final uid = _currentUid;
    if (uid.isEmpty) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      final summaryJson = prefs.getString('$_summaryCacheKeyPrefix$uid');
      if (summaryJson != null) {
        final decoded = json.decode(summaryJson) as Map<String, dynamic>;
        _chatSummaryCache = decoded.map(
          (k, v) => MapEntry(
            k,
            _FriendChatSummary.fromJson(Map<String, dynamic>.from(v as Map)),
          ),
        );
      }
      final userJson = prefs.getString('$_userCacheKeyPrefix$uid');
      if (userJson != null) {
        final decoded = json.decode(userJson) as Map<String, dynamic>;
        _userDataCache = decoded.map(
          (k, v) => MapEntry(k, Map<String, dynamic>.from(v as Map)),
        );
      }
      if (mounted) setState(() {});
    } catch (_) {}
  }

  void _scheduleCachePersist() {
    final uid = _currentUid;
    if (uid.isEmpty) return;

    _cachePersistTimer?.cancel();
    _cachePersistTimer = Timer(const Duration(milliseconds: 500), () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (_chatSummaryCache.isNotEmpty) {
          final encoded = _chatSummaryCache.map(
            (k, v) => MapEntry(k, v.toJson()),
          );
          await prefs.setString(
            '$_summaryCacheKeyPrefix$uid',
            json.encode(encoded),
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

  void _startSocialStreams() {
    final uid = _currentUid;
    if (uid.isEmpty) return;

    _recentChatsSub?.cancel();
    _outgoingFollowsSub?.cancel();
    _incomingFollowsSub?.cancel();

    _recentChatsSub = _chatService.recentChatsStream().listen(
      (recentChats) {
        final bestByUid = _computeBestChatMetaByUid(recentChats, uid);
        final updatedSummaries = Map<String, _FriendChatSummary>.from(
          _chatSummaryCache,
        );

        for (final entry in bestByUid.entries) {
          final otherUid = entry.key;
          final meta = entry.value;
          final msg = _extractMessagePreview(meta);
          final timeMillis = _extractChatTimeMillis(meta);
          final senderId = (meta['lastMessageSenderId'] ?? '').toString();
          final isRead = meta['lastMessageRead'] == true;
          final unread = (meta['unreadCount_$uid'] as num?)?.toInt() ?? 0;

          if (msg.isNotEmpty || timeMillis != null || unread > 0) {
            updatedSummaries[otherUid] = _FriendChatSummary(
              lastMessage: msg,
              lastMessageTimeMillis: timeMillis,
              lastMessageSenderId: senderId,
              lastMessageRead: isRead,
              unreadCount: unread,
            );
          } else {
            updatedSummaries.remove(otherUid);
            _fallbackSummaries.remove(otherUid);
            final chatId = (meta['_docId'] ?? '').toString();
            if (chatId.isNotEmpty && !_backfilledChatIds.contains(chatId)) {
              _backfillChatPreviewIfNeeded(chatId, otherUid);
            }
          }
        }

        if (!mounted) return;
        setState(() {
          _bestChatMetaByUid = bestByUid;
          _chatSummaryCache = updatedSummaries;
        });
        _scheduleCachePersist();
      },
      onError: (_) {},
    );

    _outgoingFollowsSub = FirebaseFirestore.instance
        .collection('follows')
        .where('followerId', isEqualTo: uid)
        .snapshots()
        .listen(
      (snap) {
        final next = <String, String>{};
        for (final doc in snap.docs) {
          final data = doc.data();
          final targetId = (data['followingId'] ?? '').toString();
          final status = (data['status'] ?? '').toString();
          if (targetId.isEmpty || targetId == uid) continue;
          if (status == 'accepted' || next[targetId] != 'accepted') {
            next[targetId] = status;
          }
        }
        if (mounted) setState(() => _outgoingStatusByUid = next);
      },
      onError: (_) {},
    );

    _incomingFollowsSub = FirebaseFirestore.instance
        .collection('follows')
        .where('followingId', isEqualTo: uid)
        .snapshots()
        .listen(
      (snap) {
        final next = <String, String>{};
        final pending = <String>[];
        for (final doc in snap.docs) {
          final data = doc.data();
          final followerId = (data['followerId'] ?? '').toString();
          final status = (data['status'] ?? '').toString();
          if (followerId.isEmpty || followerId == uid) continue;
          if (status == 'accepted' || next[followerId] != 'accepted') {
            next[followerId] = status;
          }
          if (status == 'pending' && !pending.contains(followerId)) {
            pending.add(followerId);
          }
        }
        if (mounted) {
          setState(() {
            _incomingStatusByUid = next;
            _incomingRequestUids = pending;
          });
        }
      },
      onError: (_) {},
    );
  }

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
        final rawText =
            (data['caption'] ?? data['text'] ?? '').toString().trim();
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
        setState(() {
          _fallbackSummaries[otherUid] = _FriendChatSummary(
            lastMessage: preview,
            lastMessageTimeMillis: ts,
            lastMessageSenderId: senderId,
            lastMessageRead: isRead,
            unreadCount: 0,
          );
        });
        break;
      }
    } catch (_) {}
  }

  // ── Pure Helpers ──────────────────────────────────────────────────────────

  LinkStatus _linkStatusFor(String targetUid) {
    if (targetUid.isEmpty || targetUid == _currentUid) {
      return LinkStatus.notLinked;
    }
    if (_outgoingStatusByUid[targetUid] == 'accepted' ||
        _incomingStatusByUid[targetUid] == 'accepted') {
      return LinkStatus.linked;
    }
    if (_outgoingStatusByUid[targetUid] == 'pending') {
      return LinkStatus.requested;
    }
    if (_incomingStatusByUid[targetUid] == 'pending') {
      return LinkStatus.hasIncomingRequest;
    }
    return LinkStatus.notLinked;
  }

  Set<String> get _linkedUids {
    final ids = <String>{};
    _outgoingStatusByUid.forEach((uid, status) {
      if (status == 'accepted') ids.add(uid);
    });
    _incomingStatusByUid.forEach((uid, status) {
      if (status == 'accepted') ids.add(uid);
    });
    ids.remove(_currentUid);
    return ids;
  }

  static int? _parseMillis(dynamic raw) {
    if (raw == null) return null;
    if (raw is Timestamp) return raw.toDate().millisecondsSinceEpoch;
    if (raw is DateTime) return raw.millisecondsSinceEpoch;
    if (raw is int) return raw;
    if (raw is String) return DateTime.tryParse(raw)?.millisecondsSinceEpoch;
    return null;
  }

  static int? _extractChatTimeMillis(Map<String, dynamic>? meta) {
    if (meta == null) return null;
    return _parseMillis(
      meta['lastMessageTime'] ?? meta['timestamp'] ?? meta['updatedAt'],
    );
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

  _FriendChatSummary _effectiveSummaryFor(String uid) {
    final liveMeta = _bestChatMetaByUid[uid];
    if (liveMeta != null) {
      final liveMsg = _extractMessagePreview(liveMeta);
      final liveTime = _extractChatTimeMillis(liveMeta);
      final liveSender = (liveMeta['lastMessageSenderId'] ?? '').toString();
      final liveRead = liveMeta['lastMessageRead'] == true;
      final liveUnread =
          (liveMeta['unreadCount_$_currentUid'] as num?)?.toInt() ?? 0;

      if (liveMsg.isNotEmpty || liveTime != null) {
        return _FriendChatSummary(
          lastMessage: liveMsg,
          lastMessageTimeMillis: liveTime,
          lastMessageSenderId: liveSender,
          lastMessageRead: liveRead,
          unreadCount: liveUnread,
        );
      }

      final fallback = _fallbackSummaries[uid];
      if (fallback != null) {
        return _FriendChatSummary(
          lastMessage: fallback.lastMessage,
          lastMessageTimeMillis: fallback.lastMessageTimeMillis,
          lastMessageSenderId: fallback.lastMessageSenderId,
          lastMessageRead: fallback.lastMessageRead,
          unreadCount: liveUnread,
        );
      }
    }

    final fallback = _fallbackSummaries[uid];
    if (fallback != null) return fallback;

    final cached = _chatSummaryCache[uid];
    if (cached != null) return cached;

    return const _FriendChatSummary(
      lastMessage: '',
      lastMessageTimeMillis: null,
      lastMessageSenderId: '',
      lastMessageRead: false,
      unreadCount: 0,
    );
  }

  // ── Navigation & Actions ──────────────────────────────────────────────────

  void _scrollToTop() {
    HapticFeedback.lightImpact();
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _openProfile(Map<String, dynamic> user) {
    _searchFocusNode.unfocus();
    final uid = user['uid'].toString();
    final cleanName = UtopiaApp.sanitizeDisplayName(
      (user['displayName'] ?? 'Student').toString(),
    );
    Navigator.of(context).push(
      buildForwardRoute(
        UserProfileScreen(
          uid: uid,
          displayName: cleanName,
          email: (user['email'] ?? '').toString(),
          photoUrl: user['photoUrl']?.toString(),
        ),
      ),
    );
  }

  void _openChat(Map<String, dynamic> user, {bool allowSplitPane = false}) {
    _searchFocusNode.unfocus();
    HapticFeedback.selectionClick();
    if (allowSplitPane && MediaQuery.sizeOf(context).width >= 960) {
      setState(() => _selectedChatUser = user);
      return;
    }
    final uid = user['uid'].toString();
    final displayName = UtopiaApp.sanitizeDisplayName(
      (user['displayName'] ?? 'Friend').toString(),
    );
    Navigator.of(context).push(
      buildForwardRoute(
        ChatScreen(
          otherUserId: uid,
          displayName: displayName,
          email: (user['email'] ?? '').toString(),
          photoUrl: user['photoUrl']?.toString(),
        ),
      ),
    );
  }

  void _openFollowRequests() {
    _searchFocusNode.unfocus();
    Navigator.of(context).push(
      buildForwardRoute(FollowRequestsScreen(currentUid: _currentUid)),
    );
  }

  Future<void> _handleFollowAction(
    Map<String, dynamic> user,
    LinkStatus status,
  ) async {
    final targetUid = user['uid'].toString();
    if (targetUid.isEmpty || _loadingFollowUids.contains(targetUid)) return;
    final name = UtopiaApp.sanitizeDisplayName(
      (user['displayName'] ?? 'Student').toString(),
    );

    if (status == LinkStatus.linked) {
      final confirm = await _showUnlinkSheet(name);
      if (confirm != true) return;
    }

    setState(() => _loadingFollowUids.add(targetUid));
    try {
      if (status == LinkStatus.linked) {
        await _followService.unlink(targetUid);
      } else if (status == LinkStatus.requested) {
        await _followService.cancelRequest(targetUid);
      } else if (status == LinkStatus.hasIncomingRequest) {
        await _followService.acceptIncomingFrom(targetUid);
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Linked up with $name! 🔗',
            tone: UtopiaSnackBarTone.success,
          );
        }
      } else {
        await _followService.sendLinkRequest(targetUid);
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Link request sent to $name',
            tone: UtopiaSnackBarTone.info,
          );
        }
      }
    } finally {
      if (mounted) {
        setState(() => _loadingFollowUids.remove(targetUid));
      }
    }
  }

  Future<bool?> _showUnlinkSheet(String name) {
    final cs = Theme.of(context).colorScheme;
    return showModalBottomSheet<bool>(
      context: context,
      backgroundColor: cs.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 22),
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
              const SizedBox(height: 18),
              Text(
                'Unlink with $name?',
                style: GoogleFonts.inter(
                  color: cs.onSurface,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Both of you will be unlinked and won\'t be able to direct message each other until linked again.',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  color: cs.onSurfaceVariant,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: cs.onSurface,
                        side: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.6),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: M3Shapes.fullRadius,
                        ),
                      ),
                      onPressed: () => Navigator.pop(ctx, false),
                      child: Text(
                        'Cancel',
                        style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: cs.error,
                        foregroundColor: cs.onError,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: M3Shapes.fullRadius,
                        ),
                      ),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(
                        'Unlink',
                        style: GoogleFonts.inter(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showFriendActions(
    Map<String, dynamic> user,
    _FriendChatSummary summary,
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
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  leading: Icon(
                    Icons.flash_on_rounded,
                    color: cs.onSurfaceVariant,
                  ),
                  title: Text(
                    'Quick peek & wave',
                    style: GoogleFonts.inter(
                      color: cs.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _openQuickPeekSheet(user);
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
                    leading: Icon(Icons.link_off_rounded, color: cs.error),
                    title: Text(
                      'Unlink friend',
                      style: GoogleFonts.inter(
                        color: cs.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onTap: () async {
                      Navigator.pop(sheetCtx);
                      final confirm = await _showUnlinkSheet(name);
                      if (confirm == true) {
                        await _followService.unlink(uid);
                        if (mounted) {
                          showUtopiaSnackBar(
                            context,
                            message: 'Unlinked $name',
                            tone: UtopiaSnackBarTone.info,
                          );
                        }
                      }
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
    } catch (_) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Could not clear chat',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  void _openSetMyBranchModal([Map<String, int> branchCounts = const {}]) {
    _searchFocusNode.unfocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _SetUserBranchSheet(
        currentUid: _currentUid,
        branchCounts: branchCounts,
        onBranchSaved: (branch) {
          if (mounted) {
            setState(() {
              _selectedBranch = branch;
              _selectedFilter = 'My Branch';
            });
            showUtopiaSnackBar(
              context,
              message: 'Branch set to $branch',
              tone: UtopiaSnackBarTone.success,
            );
          }
        },
      ),
    );
  }

  void _openQuickPeekSheet(Map<String, dynamic> user) {
    _searchFocusNode.unfocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _QuickPeekProfileSheet(
        user: user,
        currentUid: _currentUid,
        interactionService: _interactionService,
        followService: _followService,
      ),
    );
  }

  void _openBranchPickerModal(Map<String, int> branchCounts, int totalCount) {
    _searchFocusNode.unfocus();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _BranchPickerSheet(
        selectedBranch: _selectedBranch,
        branchCounts: branchCounts,
        totalCount: totalCount,
        onSelectBranch: (branch) {
          setState(() {
            _selectedBranch = branch;
            _selectedFilter = branch;
          });
        },
      ),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isDesktop = screenWidth >= kDesktopBreakpoint;
    final isSplitFriendsPane =
        _activeMode == _PeopleMode.friends && screenWidth >= 960;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      body: SafeArea(
        bottom: false,
        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _usersStream,
          builder: (context, userSnap) {
            final rawDocs = userSnap.data?.docs ?? [];
            final totalCount = rawDocs.length;
            final query = _searchController.text.trim().toLowerCase();

            final allUsers =
                rawDocs.map((d) => {...d.data(), 'uid': d.id}).toList();
            final usersByUid = <String, Map<String, dynamic>>{
              for (final u in allUsers) u['uid'].toString(): u,
            };

            // Keep local user cache warm for instant cold paint
            if (usersByUid.isNotEmpty) {
              for (final uid in {..._linkedUids, ..._bestChatMetaByUid.keys}) {
                final u = usersByUid[uid];
                if (u != null) _userDataCache[uid] = u;
              }
            }

            final currentUserDoc = usersByUid[_currentUid] ?? const {};
            final myBranch =
                (currentUserDoc['branch'] ?? '').toString().trim();
            final hasSelectedBranch = myBranch.isNotEmpty;

            final branchCounts = <String, int>{};
            int verifiedCount = 0;
            for (final u in allUsers) {
              if (RoleService.parseRoleFromUserData(u) != AppUserRole.user) {
                verifiedCount++;
              }
              final b = (u['branch'] ?? '').toString().trim();
              if (b.isNotEmpty) {
                branchCounts[b] = (branchCounts[b] ?? 0) + 1;
              }
            }

            if (!hasSelectedBranch &&
                !_hasAutoPromptedBranch &&
                _currentUid.isNotEmpty &&
                rawDocs.isNotEmpty) {
              _hasAutoPromptedBranch = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _openSetMyBranchModal();
              });
            }

            // Build Friends list (linked friends + active DM peers)
            final friendUidSet = <String>{
              ..._linkedUids,
              ..._bestChatMetaByUid.keys,
            }..remove(_currentUid);

            final allFriends = <Map<String, dynamic>>[];
            for (final fUid in friendUidSet) {
              final resolved = usersByUid[fUid] ?? _userDataCache[fUid];
              if (resolved != null) {
                allFriends.add(resolved);
              }
            }

            var unreadChatCount = 0;
            var onlineFriendCount = 0;
            for (final f in allFriends) {
              final uid = f['uid'].toString();
              if (_effectiveSummaryFor(uid).unreadCount > 0) unreadChatCount++;
              if (_isUserOnline(f)) onlineFriendCount++;
            }

            final filteredFriends = allFriends.where((u) {
              final uid = u['uid'].toString();
              final summary = _effectiveSummaryFor(uid);

              if (_activeMode == _PeopleMode.friends) {
                if (_friendsSubFilter == _FriendsSubFilter.unread &&
                    summary.unreadCount <= 0) {
                  return false;
                }
                if (_friendsSubFilter == _FriendsSubFilter.online &&
                    !_isUserOnline(u)) {
                  return false;
                }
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
            }).toList()
              ..sort((a, b) {
                final uidA = a['uid'].toString();
                final uidB = b['uid'].toString();
                final sumA = _effectiveSummaryFor(uidA);
                final sumB = _effectiveSummaryFor(uidB);

                // Unread first when in All overview deck
                if (_activeMode == _PeopleMode.all) {
                  final unreadCmp =
                      (sumB.unreadCount > 0 ? 1 : 0) -
                      (sumA.unreadCount > 0 ? 1 : 0);
                  if (unreadCmp != 0) return unreadCmp;
                }

                final timeA = sumA.lastMessageTimeMillis;
                final timeB = sumB.lastMessageTimeMillis;
                if (timeA != null && timeB != null) {
                  final cmp = timeB.compareTo(timeA);
                  if (cmp != 0) return cmp;
                }
                if (timeA != null) return -1;
                if (timeB != null) return 1;

                final onlineCmp =
                    (_isUserOnline(b) ? 1 : 0) - (_isUserOnline(a) ? 1 : 0);
                if (onlineCmp != 0) return onlineCmp;

                final nameA = (a['displayName'] ?? '').toString().toLowerCase();
                final nameB = (b['displayName'] ?? '').toString().toLowerCase();
                return nameA.compareTo(nameB);
              });

            // Filter Explore campus directory
            final filteredExplore = allUsers.where((u) {
              final branch = (u['branch'] ?? '').toString().trim();
              final bio = (u['bio'] ?? '').toString().toLowerCase();

              if (_selectedFilter == 'Verified') {
                if (RoleService.parseRoleFromUserData(u) == AppUserRole.user) {
                  return false;
                }
              } else if (_selectedFilter == 'My Branch') {
                if (myBranch.isEmpty ||
                    branch.toLowerCase() != myBranch.toLowerCase()) {
                  return false;
                }
              } else if (_selectedFilter != 'All') {
                if (branch != _selectedFilter) return false;
              }

              if (query.isEmpty) return true;
              final name = (u['displayName'] ?? '').toString().toLowerCase();
              final email = (u['email'] ?? '').toString().toLowerCase();
              final b = branch.toLowerCase();
              final insta = (u['instagramId'] ?? '').toString().toLowerCase();
              final gh = (u['githubId'] ?? u['githubUsername'] ?? '')
                  .toString()
                  .toLowerCase();
              final dc = (u['discordId'] ?? u['discordUsername'] ?? '')
                  .toString()
                  .toLowerCase();
              final lb = (u['letterboxdId'] ?? u['letterboxdUsername'] ?? '')
                  .toString()
                  .toLowerCase();
              final web = (u['website'] ?? u['websiteUrl'] ?? '')
                  .toString()
                  .toLowerCase();

              return name.contains(query) ||
                  email.contains(query) ||
                  b.contains(query) ||
                  insta.contains(query) ||
                  gh.contains(query) ||
                  dc.contains(query) ||
                  lb.contains(query) ||
                  web.contains(query) ||
                  bio.contains(query);
            }).toList()
              ..sort((a, b) {
                if (_selectedFilter == 'Verified') {
                  final levelA = RoleService.roleLevel(
                    RoleService.parseRoleFromUserData(a),
                  );
                  final levelB = RoleService.roleLevel(
                    RoleService.parseRoleFromUserData(b),
                  );
                  final levelCmp = levelA.compareTo(levelB);
                  if (levelCmp != 0) return levelCmp;
                }
                final nameA = (a['displayName'] ?? '').toString().toLowerCase();
                final nameB = (b['displayName'] ?? '').toString().toLowerCase();
                return nameA.compareTo(nameB);
              });

            final pendingCount = _incomingRequestUids.length;
            final requesterUsers = _incomingRequestUids
                .map((uid) => usersByUid[uid])
                .whereType<Map<String, dynamic>>()
                .toList();

            final subtitleText = unreadChatCount > 0
                ? '$unreadChatCount unread · ${allFriends.length} friends · $totalCount on campus'
                : (allFriends.isNotEmpty
                    ? '${allFriends.length} ${allFriends.length == 1 ? 'friend' : 'friends'} · $totalCount on campus'
                    : (totalCount > 0
                        ? '$totalCount members'
                        : 'Campus directory'));

            Widget desktopWrap(Widget sliver) {
              if (!isDesktop || isSplitFriendsPane) return sliver;
              return SliverLayoutBuilder(
                builder: (context, constraints) {
                  final side = math.max(
                    28.0,
                    (constraints.crossAxisExtent - 1160.0) / 2.0,
                  );
                  return SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: side),
                    sliver: sliver,
                  );
                },
              );
            }

            final scrollContent = GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => _searchFocusNode.unfocus(),
              child: CustomScrollView(
                controller: _scrollController,
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  // ── 1. Interceptor Header ──────────────────────────────────
                  desktopWrap(
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          (isDesktop && !isSplitFriendsPane) ? 0 : 22,
                          22,
                          (isDesktop && !isSplitFriendsPane) ? 0 : 16,
                          10,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text.rich(
                                    TextSpan(
                                      text: 'people',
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
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.inter(
                                      color: cs.onSurfaceVariant,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            // Link Requests Button / Pill
                            Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: _openFollowRequests,
                                borderRadius: M3Shapes.fullRadius,
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  padding: EdgeInsets.symmetric(
                                    horizontal: pendingCount > 0 ? 12 : 10,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: pendingCount > 0
                                        ? cs.primaryContainer
                                        : cs.surfaceContainer,
                                    borderRadius: M3Shapes.fullRadius,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        pendingCount > 0
                                            ? Icons.person_add_alt_1_rounded
                                            : Icons.person_add_outlined,
                                        size: 19,
                                        color: pendingCount > 0
                                            ? cs.onPrimaryContainer
                                            : cs.onSurfaceVariant,
                                      ),
                                      if (pendingCount > 0) ...[
                                        const SizedBox(width: 6),
                                        Text(
                                          '$pendingCount',
                                          style: GoogleFonts.inter(
                                            color: cs.onPrimaryContainer,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // ── 2. Unified Pill Search Bar ─────────────────────────────
                  desktopWrap(
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          (isDesktop && !isSplitFriendsPane) ? 0 : 20,
                          4,
                          (isDesktop && !isSplitFriendsPane) ? 0 : 20,
                          10,
                        ),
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
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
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
                                          hintText: switch (_activeMode) {
                                            _PeopleMode.all =>
                                              'Search friends, chats, people...',
                                            _PeopleMode.friends =>
                                              'Search friends or messages...',
                                            _PeopleMode.explore =>
                                              'Search people, branch, bio...',
                                          },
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
                                  if (_searchController.text.isNotEmpty) {
                                    _searchController.clear();
                                  }
                                },
                                style: TextButton.styleFrom(
                                  foregroundColor: cs.primary,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 10,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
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
                  ),

                  // ── 3. Segmented Mode Bar (All · Friends · Explore) ─────────
                  desktopWrap(
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          (isDesktop && !isSplitFriendsPane) ? 0 : 20,
                          0,
                          (isDesktop && !isSplitFriendsPane) ? 0 : 20,
                          12,
                        ),
                        child: _ModeSegmentedBar(
                          activeMode: _activeMode,
                          unreadCount: unreadChatCount,
                          onSelectMode: (mode) {
                            HapticFeedback.selectionClick();
                            _searchFocusNode.unfocus();
                            setState(() => _activeMode = mode);
                          },
                        ),
                      ),
                    ),
                  ),

                  // ── 4. Pending Link Requests Card (All & Friends modes) ────
                  if (_activeMode != _PeopleMode.explore &&
                      pendingCount > 0 &&
                      query.isEmpty)
                    desktopWrap(
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            (isDesktop && !isSplitFriendsPane) ? 0 : 20,
                            0,
                            (isDesktop && !isSplitFriendsPane) ? 0 : 20,
                            14,
                          ),
                          child: _RequestsBannerCard(
                            pendingCount: pendingCount,
                            requesters: requesterUsers,
                            onTap: _openFollowRequests,
                            onQuickAccept: requesterUsers.length == 1
                                ? () => _handleFollowAction(
                                      requesterUsers.first,
                                      LinkStatus.hasIncomingRequest,
                                    )
                                : null,
                          ),
                        ),
                      ),
                    ),

                  // ── 5. Mode-specific Content ───────────────────────────────
                  if (_activeMode == _PeopleMode.friends) ...[
                    // Friends Sub-Filters (All / Unread / Online)
                    desktopWrap(
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: SizedBox(
                            height: 36,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              physics: const BouncingScrollPhysics(),
                              padding: EdgeInsets.symmetric(
                                horizontal: (isDesktop && !isSplitFriendsPane)
                                    ? 0
                                    : 20,
                              ),
                              children: [
                                _FilterChipPill(
                                  label: 'All',
                                  count: allFriends.length,
                                  selected: _friendsSubFilter ==
                                      _FriendsSubFilter.all,
                                  onTap: () => setState(
                                    () => _friendsSubFilter =
                                        _FriendsSubFilter.all,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _FilterChipPill(
                                  label: 'Unread',
                                  count: unreadChatCount,
                                  selected: _friendsSubFilter ==
                                      _FriendsSubFilter.unread,
                                  onTap: () => setState(
                                    () => _friendsSubFilter =
                                        _FriendsSubFilter.unread,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _FilterChipPill(
                                  label: 'Online',
                                  count: onlineFriendCount,
                                  selected: _friendsSubFilter ==
                                      _FriendsSubFilter.online,
                                  onTap: () => setState(
                                    () => _friendsSubFilter =
                                        _FriendsSubFilter.online,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                    if (userSnap.connectionState == ConnectionState.waiting &&
                        allFriends.isEmpty)
                      desktopWrap(
                        const SliverToBoxAdapter(child: _PeopleSkeleton()),
                      )
                    else if (allFriends.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _EmptyState(
                          icon: Icons.forum_outlined,
                          title: 'No friends or chats yet',
                          subtitle:
                              'Explore campus cards and link up with classmates to start chatting.',
                          actionLabel: 'Explore People',
                          onAction: () =>
                              setState(() => _activeMode = _PeopleMode.explore),
                        ),
                      )
                    else if (filteredFriends.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _EmptyState(
                          icon: _friendsSubFilter == _FriendsSubFilter.unread
                              ? Icons.mark_chat_read_outlined
                              : Icons.search_off_rounded,
                          title: _friendsSubFilter ==
                                      _FriendsSubFilter.unread &&
                                  query.isEmpty
                              ? 'All caught up'
                              : (_friendsSubFilter ==
                                          _FriendsSubFilter.online &&
                                      query.isEmpty
                                  ? 'No friends online right now'
                                  : 'No matching friends'),
                          subtitle: query.isNotEmpty
                              ? 'Try a different name, branch, or message.'
                              : 'Switch back to All to see all friends.',
                          actionLabel: 'Show all friends',
                          onAction: () {
                            _searchController.clear();
                            setState(
                              () => _friendsSubFilter = _FriendsSubFilter.all,
                            );
                          },
                        ),
                      )
                    else
                      desktopWrap(
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            (isDesktop && !isSplitFriendsPane) ? 0 : 20,
                            2,
                            (isDesktop && !isSplitFriendsPane) ? 0 : 20,
                            MediaQuery.paddingOf(context).bottom + 28,
                          ),
                          sliver: SliverList.separated(
                            itemCount: filteredFriends.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final friend = filteredFriends[index];
                              final uid = friend['uid'].toString();
                              final summary = _effectiveSummaryFor(uid);
                              final isTyping =
                                  _isPeerTyping(_bestChatMetaByUid[uid], uid);

                              return _FriendVerticalCard(
                                key: ValueKey('friend-card-$uid'),
                                user: friend,
                                summary: summary,
                                currentUid: _currentUid,
                                isTyping: isTyping,
                                isOnline: _isUserOnline(friend),
                                selected: isSplitFriendsPane &&
                                    _selectedChatUser?['uid']?.toString() ==
                                        uid,
                                onTap: () => _openChat(
                                  friend,
                                  allowSplitPane: isSplitFriendsPane,
                                ),
                                onAvatarTap: () => _openProfile(friend),
                                onLongPress: () =>
                                    _showFriendActions(friend, summary),
                              );
                            },
                          ),
                        ),
                      ),
                  ] else ...[
                    // ── ALL MODE: Your Friends Card Deck ─────────────────────
                    if (_activeMode == _PeopleMode.all &&
                        (query.isEmpty || filteredFriends.isNotEmpty)) ...[
                      desktopWrap(
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              isDesktop ? 0 : 20,
                              2,
                              isDesktop ? 0 : 12,
                              10,
                            ),
                            child: Row(
                              children: [
                                Text(
                                  'Your Friends',
                                  style: AppearancePrefs.displayStyle(
                                    color: cs.onSurface,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.35,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (allFriends.isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: unreadChatCount > 0
                                          ? cs.primaryContainer
                                          : cs.surfaceContainerHigh,
                                      borderRadius: M3Shapes.fullRadius,
                                    ),
                                    child: Text(
                                      unreadChatCount > 0
                                          ? '$unreadChatCount unread'
                                          : '${filteredFriends.length}',
                                      style: GoogleFonts.inter(
                                        color: unreadChatCount > 0
                                            ? cs.onPrimaryContainer
                                            : cs.onSurfaceVariant,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                const Spacer(),
                                if (allFriends.isNotEmpty)
                                  TextButton(
                                    onPressed: () {
                                      HapticFeedback.selectionClick();
                                      setState(
                                        () => _activeMode = _PeopleMode.friends,
                                      );
                                    },
                                    style: TextButton.styleFrom(
                                      foregroundColor: cs.primary,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      minimumSize: Size.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          'See all',
                                          style: GoogleFonts.inter(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(width: 2),
                                        const Icon(
                                          Icons.chevron_right_rounded,
                                          size: 16,
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (filteredFriends.isNotEmpty)
                        desktopWrap(
                          SliverToBoxAdapter(
                            child: SizedBox(
                              height: 158,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                physics: const BouncingScrollPhysics(),
                                padding: EdgeInsets.symmetric(
                                  horizontal: isDesktop ? 0 : 20,
                                ),
                                itemCount: filteredFriends.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(width: 12),
                                itemBuilder: (context, index) {
                                  final friend = filteredFriends[index];
                                  final uid = friend['uid'].toString();
                                  final summary = _effectiveSummaryFor(uid);
                                  final isTyping = _isPeerTyping(
                                    _bestChatMetaByUid[uid],
                                    uid,
                                  );

                                  return _FriendDeckCard(
                                    key: ValueKey('deck-friend-$uid'),
                                    user: friend,
                                    summary: summary,
                                    currentUid: _currentUid,
                                    isTyping: isTyping,
                                    isOnline: _isUserOnline(friend),
                                    width: isDesktop ? 276 : 246,
                                    onTap: () => _openChat(friend),
                                    onAvatarTap: () => _openProfile(friend),
                                    onLongPress: () =>
                                        _showFriendActions(friend, summary),
                                  );
                                },
                              ),
                            ),
                          ),
                        )
                      else if (query.isEmpty)
                        desktopWrap(
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: isDesktop ? 0 : 20,
                              ),
                              child: _FriendsStarterCard(
                                onExploreTap: () => setState(
                                  () => _activeMode = _PeopleMode.explore,
                                ),
                              ),
                            ),
                          ),
                        ),
                      const SliverToBoxAdapter(child: SizedBox(height: 22)),
                    ],

                    // ── EXPLORE SECTION HEADER (All Mode) ───────────────────
                    if (_activeMode == _PeopleMode.all)
                      desktopWrap(
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              isDesktop ? 0 : 20,
                              0,
                              isDesktop ? 0 : 20,
                              10,
                            ),
                            child: Row(
                              children: [
                                Text(
                                  'Explore Campus',
                                  style: AppearancePrefs.displayStyle(
                                    color: cs.onSurface,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.35,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (filteredExplore.isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: cs.surfaceContainerHigh,
                                      borderRadius: M3Shapes.fullRadius,
                                    ),
                                    child: Text(
                                      '${filteredExplore.length}',
                                      style: GoogleFonts.inter(
                                        color: cs.onSurfaceVariant,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),

                    // ── Explore Filter Chips ────────────────────────────────
                    desktopWrap(
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(0, 0, 0, 12),
                          child: SizedBox(
                            height: 36,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              physics: const BouncingScrollPhysics(),
                              padding: EdgeInsets.symmetric(
                                horizontal: isDesktop ? 0 : 20,
                              ),
                              children: [
                                _buildExploreFilterPill(
                                  id: 'All',
                                  label: 'All',
                                  count: totalCount,
                                ),
                                const SizedBox(width: 8),
                                if (hasSelectedBranch) ...[
                                  _buildExploreFilterPill(
                                    id: 'My Branch',
                                    label: myBranch,
                                    icon: Icons.school_rounded,
                                    count: branchCounts[myBranch],
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    onTap: () => _openBranchPickerModal(
                                      branchCounts,
                                      totalCount,
                                    ),
                                    borderRadius: M3Shapes.fullRadius,
                                    child: AnimatedContainer(
                                      duration:
                                          const Duration(milliseconds: 180),
                                      curve: Curves.easeOutCubic,
                                      alignment: Alignment.center,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                      ),
                                      decoration: BoxDecoration(
                                        color: _isSpecificBranchSelected
                                            ? cs.primaryContainer
                                            : cs.surfaceContainer,
                                        borderRadius: M3Shapes.fullRadius,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.tune_rounded,
                                            size: 14,
                                            color: _isSpecificBranchSelected
                                                ? cs.onPrimaryContainer
                                                : cs.onSurfaceVariant,
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            !_isSpecificBranchSelected ||
                                                    _selectedBranch == 'All'
                                                ? 'Branches'
                                                : _selectedBranch,
                                            style: GoogleFonts.inter(
                                              color: _isSpecificBranchSelected
                                                  ? cs.onPrimaryContainer
                                                  : cs.onSurfaceVariant,
                                              fontSize: 12.5,
                                              fontWeight:
                                                  _isSpecificBranchSelected
                                                      ? FontWeight.w600
                                                      : FontWeight.w500,
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          Icon(
                                            Icons.keyboard_arrow_down_rounded,
                                            size: 16,
                                            color: _isSpecificBranchSelected
                                                ? cs.onPrimaryContainer
                                                : cs.onSurfaceVariant,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _buildExploreFilterPill(
                                  id: 'Verified',
                                  label: 'Verified',
                                  icon: Icons.verified_rounded,
                                  count: verifiedCount,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                    // ── Discovery Tips ──────────────────────────────────────
                    desktopWrap(
                      SliverToBoxAdapter(
                        child: DoYouKnowBox(
                          sectionId: 'people',
                          margin: EdgeInsets.fromLTRB(
                            isDesktop ? 0 : 20,
                            0,
                            isDesktop ? 0 : 20,
                            12,
                          ),
                          tips: [
                            const DoYouKnowTip(
                              title: 'Tap a friend card to chat',
                              description:
                                  'Your linked friends sit right at the top for 1-tap messaging.',
                            ),
                            const DoYouKnowTip(
                              title: 'Long-press to Quick Peek',
                              description:
                                  'Hold any card to view socials, bio, and send a wave.',
                            ),
                            DoYouKnowTip(
                              title: 'Filter by your branch',
                              description:
                                  'Find classmates from your department in one tap.',
                              actionLabel: 'Branches',
                              onAction: () => _openBranchPickerModal(
                                branchCounts,
                                totalCount,
                              ),
                            ),
                            DoYouKnowTip(
                              title: 'Focus on unread chats',
                              description:
                                  'Switch to Friends to filter unread and online chats.',
                              actionLabel: 'Friends',
                              onAction: () => setState(
                                () => _activeMode = _PeopleMode.friends,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    // ── Explore Cards Grid ──────────────────────────────────
                    if (userSnap.connectionState == ConnectionState.waiting &&
                        allUsers.isEmpty)
                      desktopWrap(
                        const SliverToBoxAdapter(child: _PeopleSkeleton()),
                      )
                    else if (userSnap.hasError)
                      const SliverFillRemaining(
                        hasScrollBody: false,
                        child: _EmptyState(
                          icon: Icons.error_outline_rounded,
                          title: 'Could not load directory',
                          subtitle:
                              'Please check your connection and try again.',
                        ),
                      )
                    else if (filteredExplore.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _EmptyState(
                          icon: Icons.person_search_rounded,
                          title: 'No members found',
                          subtitle: query.isNotEmpty
                              ? 'Try searching with another name, branch, or skill.'
                              : (_selectedFilter == 'Verified'
                                  ? 'No verified members found.'
                                  : 'Try changing your branch filter.'),
                        )
                            .animate()
                            .fadeIn(duration: 250.ms)
                            .scaleXY(
                              begin: 0.94,
                              end: 1.0,
                              curve: Curves.easeOutBack,
                            ),
                      )
                    else
                      desktopWrap(
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            isDesktop ? 0 : 20,
                            2,
                            isDesktop ? 0 : 20,
                            MediaQuery.paddingOf(context).bottom + 32,
                          ),
                          sliver: SliverLayoutBuilder(
                            builder: (context, constraints) {
                              final availWidth = constraints.crossAxisExtent;
                              final crossAxisCount = availWidth >= 1100
                                  ? 4
                                  : (availWidth >= 720 ? 3 : 2);
                              final textScale = MediaQuery.textScalerOf(
                                context,
                              ).scale(1.0).clamp(1.0, 1.35);

                              return SliverGrid(
                                key: ValueKey(
                                  'explore-grid-$_selectedFilter-${query.isNotEmpty}-$crossAxisCount',
                                ),
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: crossAxisCount,
                                  crossAxisSpacing: 12,
                                  mainAxisSpacing: 12,
                                  mainAxisExtent: 204 * textScale,
                                ),
                                delegate: SliverChildBuilderDelegate(
                                  (context, index) {
                                    final user = filteredExplore[index];
                                    final uid = user['uid'].toString();
                                    final status = _linkStatusFor(uid);
                                    final isLinked =
                                        status == LinkStatus.linked;

                                    return _ExplorePersonCard(
                                      key: ValueKey('explore-card-$uid'),
                                      user: user,
                                      currentUid: _currentUid,
                                      linkStatus: status,
                                      isOnline: _isUserOnline(user),
                                      actionLoading:
                                          _loadingFollowUids.contains(uid),
                                      onTap: () => _openProfile(user),
                                      onLongPress: () =>
                                          _openQuickPeekSheet(user),
                                      onPrimaryAction: isLinked
                                          ? () => _openChat(user)
                                          : () => _handleFollowAction(
                                                user,
                                                status,
                                              ),
                                    );
                                  },
                                  childCount: filteredExplore.length,
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            );

            if (!isSplitFriendsPane) {
              return scrollContent;
            }

            final selected = _selectedChatUser;
            final selectedUid = selected?['uid']?.toString() ?? '';
            final selectedName = selected != null
                ? UtopiaApp.sanitizeDisplayName(
                    (selected['displayName'] ?? 'Friend').toString(),
                  )
                : '';

            return Row(
              children: [
                SizedBox(
                  width: (screenWidth * 0.30).clamp(320.0, 400.0),
                  child: scrollContent,
                ),
                VerticalDivider(
                  width: 1,
                  thickness: 1,
                  color: cs.outlineVariant.withValues(alpha: 0.22),
                ),
                Expanded(
                  child: selected != null && selectedUid.isNotEmpty
                      ? ChatScreen(
                          key: ValueKey('people-split-chat-$selectedUid'),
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
                                  'Select a friend to chat',
                                  style: GoogleFonts.inter(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -0.2,
                                    color: cs.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Choose any friend card on the left to open messages',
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
            );
          },
        ),
      ),
      floatingActionButton: AnimatedSlide(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        offset: _showScrollToTop ? Offset.zero : const Offset(0, 1.5),
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          opacity: _showScrollToTop ? 1.0 : 0.0,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _showScrollToTop ? _scrollToTop : null,
                customBorder: const CircleBorder(),
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: Icon(
                      Icons.arrow_upward_rounded,
                      color: cs.onPrimaryContainer,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
    );
  }

  Widget _buildExploreFilterPill({
    required String id,
    required String label,
    int? count,
    IconData? icon,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isSelected = _selectedFilter == id;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          _searchFocusNode.unfocus();
          setState(() {
            _selectedFilter = id;
            if (id == 'All' || id == 'Verified') _selectedBranch = 'All';
          });
        },
        borderRadius: M3Shapes.fullRadius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: isSelected ? cs.primaryContainer : cs.surfaceContainer,
            borderRadius: M3Shapes.fullRadius,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (icon != null && !isSelected) ...[
                Icon(icon, size: 14, color: cs.onSurfaceVariant),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: GoogleFonts.inter(
                  color: isSelected
                      ? cs.onPrimaryContainer
                      : cs.onSurfaceVariant,
                  fontSize: 12.5,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              if (count != null && count > 0) ...[
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: GoogleFonts.inter(
                    color: isSelected
                        ? cs.onPrimaryContainer.withValues(alpha: 0.75)
                        : cs.onSurfaceVariant.withValues(alpha: 0.6),
                    fontSize: 11,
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

// ────────────────────────────────────────────────────────────────────────────
// MODE SEGMENTED BAR (All · Friends · Explore)
// ────────────────────────────────────────────────────────────────────────────
class _ModeSegmentedBar extends StatelessWidget {
  const _ModeSegmentedBar({
    required this.activeMode,
    required this.unreadCount,
    required this.onSelectMode,
  });

  final _PeopleMode activeMode;
  final int unreadCount;
  final ValueChanged<_PeopleMode> onSelectMode;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: M3Shapes.fullRadius,
      ),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: _SegmentButton(
              label: 'All',
              icon: Icons.grid_view_rounded,
              selected: activeMode == _PeopleMode.all,
              onTap: () => onSelectMode(_PeopleMode.all),
            ),
          ),
          Expanded(
            flex: 3,
            child: _SegmentButton(
              label: 'Friends',
              icon: Icons.chat_bubble_outline_rounded,
              badgeText: unreadCount > 0 ? '$unreadCount' : null,
              highlightBadge: unreadCount > 0,
              selected: activeMode == _PeopleMode.friends,
              onTap: () => onSelectMode(_PeopleMode.friends),
            ),
          ),
          Expanded(
            flex: 3,
            child: _SegmentButton(
              label: 'Explore',
              icon: Icons.explore_outlined,
              selected: activeMode == _PeopleMode.explore,
              onTap: () => onSelectMode(_PeopleMode.explore),
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.badgeText,
    this.highlightBadge = false,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final String? badgeText;
  final bool highlightBadge;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = selected ? cs.onPrimaryContainer : cs.onSurfaceVariant;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: M3Shapes.fullRadius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? cs.primaryContainer : Colors.transparent,
            borderRadius: M3Shapes.fullRadius,
          ),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 15, color: fg),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    style: GoogleFonts.inter(
                      color: fg,
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      letterSpacing: -0.1,
                    ),
                  ),
                  if (badgeText != null) ...[
                    const SizedBox(width: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5.5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: highlightBadge
                            ? cs.primary
                            : (selected
                                ? cs.onPrimaryContainer.withValues(alpha: 0.14)
                                : cs.surfaceContainerHigh),
                        borderRadius: M3Shapes.fullRadius,
                      ),
                      child: Text(
                        badgeText!,
                        style: GoogleFonts.inter(
                          color: highlightBadge ? cs.onPrimary : fg,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────────────
// FILTER CHIP PILL (Friends sub-filter)
// ────────────────────────────────────────────────────────────────────────────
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

// ────────────────────────────────────────────────────────────────────────────
// PENDING LINK REQUESTS CARD
// ────────────────────────────────────────────────────────────────────────────
class _RequestsBannerCard extends StatelessWidget {
  const _RequestsBannerCard({
    required this.pendingCount,
    required this.requesters,
    required this.onTap,
    this.onQuickAccept,
  });

  final int pendingCount;
  final List<Map<String, dynamic>> requesters;
  final VoidCallback onTap;
  final VoidCallback? onQuickAccept;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final firstName = requesters.isNotEmpty
        ? UtopiaApp.sanitizeDisplayName(
            (requesters.first['displayName'] ?? 'Student').toString(),
          )
        : '';

    final subtitle = switch (pendingCount) {
      1 when firstName.isNotEmpty => '$firstName wants to link with you',
      > 1 when firstName.isNotEmpty =>
        '$firstName and ${pendingCount - 1} ${pendingCount - 1 == 1 ? 'other' : 'others'}',
      _ => 'Tap to accept or decline',
    };

    return Material(
      color: cs.primaryContainer.withValues(alpha: 0.42),
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: cs.primary.withValues(alpha: 0.22),
              width: 1,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              if (requesters.isNotEmpty)
                SizedBox(
                  width: 34 + (math.min(requesters.length, 3) - 1) * 14.0,
                  height: 36,
                  child: Stack(
                    children: [
                      for (var i = 0; i < math.min(requesters.length, 3); i++)
                        Positioned(
                          left: i * 14.0,
                          top: 1,
                          child: _MiniAvatar(user: requesters[i], radius: 17),
                        ),
                    ],
                  ),
                )
              else
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.person_add_alt_1_rounded,
                    color: cs.onPrimaryContainer,
                    size: 18,
                  ),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pendingCount == 1
                          ? '1 new link request'
                          : '$pendingCount new link requests',
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (onQuickAccept != null)
                FilledButton(
                  onPressed: onQuickAccept,
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: cs.onPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: M3Shapes.fullRadius,
                    ),
                  ),
                  child: Text(
                    'Accept',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerLowest.withValues(alpha: 0.7),
                    borderRadius: M3Shapes.fullRadius,
                  ),
                  child: Text(
                    'Review',
                    style: GoogleFonts.inter(
                      color: cs.onSurface,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniAvatar extends StatelessWidget {
  const _MiniAvatar({required this.user, this.radius = 17});

  final Map<String, dynamic> user;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final name = UtopiaApp.sanitizeDisplayName(
      (user['displayName'] ?? 'U').toString(),
    );
    final photoUrl = user['photoUrl']?.toString();

    return Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: cs.surfaceContainerLowest, width: 2),
      ),
      child: CircleAvatar(
        radius: radius,
        backgroundColor: cs.primaryContainer,
        backgroundImage: photoUrl != null && photoUrl.isNotEmpty
            ? CachedNetworkImageProvider(photoUrl)
            : null,
        child: photoUrl == null || photoUrl.isEmpty
            ? Text(
                name.isNotEmpty ? name[0].toUpperCase() : 'U',
                style: GoogleFonts.inter(
                  color: cs.onPrimaryContainer,
                  fontSize: radius * 0.7,
                  fontWeight: FontWeight.w700,
                ),
              )
            : null,
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────────────
// HORIZONTAL FRIEND CHAT CARD (All Mode Deck)
// ────────────────────────────────────────────────────────────────────────────
class _FriendDeckCard extends StatelessWidget {
  const _FriendDeckCard({
    super.key,
    required this.user,
    required this.summary,
    required this.currentUid,
    required this.isTyping,
    required this.isOnline,
    required this.width,
    required this.onTap,
    required this.onAvatarTap,
    required this.onLongPress,
  });

  final Map<String, dynamic> user;
  final _FriendChatSummary summary;
  final String currentUid;
  final bool isTyping;
  final bool isOnline;
  final double width;
  final VoidCallback onTap;
  final VoidCallback onAvatarTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final displayName = UtopiaApp.sanitizeDisplayName(
      (user['displayName'] ?? 'Friend').toString(),
    );
    final photoUrl = user['photoUrl']?.toString();
    final branch = (user['branch'] ?? '').toString().trim();
    final unreadCount = summary.unreadCount;
    final hasUnread = unreadCount > 0;
    final hasMessage = summary.lastMessage.isNotEmpty;
    final sentByMe = summary.lastMessageSenderId.isNotEmpty &&
        summary.lastMessageSenderId == currentUid;
    final timeLabel = _formatChatTime(summary.lastMessageTimeMillis);
    final roleBadge = RoleBadge.fromUserData(user, size: 13);

    return SizedBox(
      width: width,
      child: Material(
        color: hasUnread ? cs.surfaceContainerHigh : cs.surfaceContainer,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          splashColor: cs.primary.withValues(alpha: 0.06),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: hasUnread
                    ? cs.primary.withValues(alpha: 0.45)
                    : cs.outlineVariant.withValues(alpha: 0.22),
                width: hasUnread ? 1.2 : 0.9,
              ),
            ),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top row: Avatar + Name + Unread/Time
                Row(
                  children: [
                    GestureDetector(
                      onTap: onAvatarTap,
                      behavior: HitTestBehavior.opaque,
                      child: _AvatarWithOnlineDot(
                        displayName: displayName,
                        photoUrl: photoUrl,
                        radius: 20,
                        isOnline: isOnline,
                        ringColor: hasUnread
                            ? cs.surfaceContainerHigh
                            : cs.surfaceContainer,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    color: cs.onSurface,
                                    fontSize: 14,
                                    fontWeight: hasUnread
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                              ),
                              if (roleBadge is! SizedBox) ...[
                                const SizedBox(width: 4),
                                roleBadge,
                              ],
                            ],
                          ),
                          const SizedBox(height: 1),
                          Text(
                            isOnline
                                ? 'Online now'
                                : (timeLabel.isNotEmpty
                                    ? timeLabel
                                    : (branch.isNotEmpty
                                        ? branch
                                        : 'Linked friend')),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              color: isOnline
                                  ? const Color(0xFF22C55E)
                                  : cs.onSurfaceVariant,
                              fontSize: 11,
                              fontWeight: isOnline
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (hasUnread) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: cs.primary,
                          borderRadius: M3Shapes.fullRadius,
                        ),
                        child: Text(
                          unreadCount > 99 ? '99+' : '$unreadCount',
                          style: GoogleFonts.inter(
                            color: cs.onPrimary,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),

                // Message preview
                Expanded(
                  child: isTyping
                      ? Text(
                          'typing...',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            color: cs.primary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        )
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (hasMessage && sentByMe) ...[
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Icon(
                                  summary.lastMessageRead
                                      ? Icons.done_all_rounded
                                      : Icons.done_rounded,
                                  size: 14,
                                  color: summary.lastMessageRead
                                      ? cs.primary
                                      : cs.onSurfaceVariant
                                          .withValues(alpha: 0.65),
                                ),
                              ),
                              const SizedBox(width: 4),
                            ],
                            Expanded(
                              child: Text(
                                hasMessage
                                    ? summary.lastMessage
                                    : 'No messages yet — say hi!',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  color: hasUnread
                                      ? cs.onSurface
                                      : cs.onSurfaceVariant.withValues(
                                          alpha: hasMessage ? 0.88 : 0.65,
                                        ),
                                  fontSize: 12.5,
                                  height: 1.35,
                                  fontWeight: hasUnread
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                              ),
                            ),
                          ],
                        ),
                ),

                // Bottom action row
                Row(
                  children: [
                    if (branch.isNotEmpty && hasMessage)
                      Expanded(
                        child: Text(
                          branch,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                            fontSize: 11,
                          ),
                        ),
                      )
                    else
                      const Spacer(),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: hasUnread
                            ? cs.primary
                            : cs.primaryContainer,
                        borderRadius: M3Shapes.fullRadius,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 12.5,
                            color: hasUnread
                                ? cs.onPrimary
                                : cs.onPrimaryContainer,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            hasUnread ? 'Reply' : 'Chat',
                            style: GoogleFonts.inter(
                              color: hasUnread
                                  ? cs.onPrimary
                                  : cs.onPrimaryContainer,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FriendsStarterCard extends StatelessWidget {
  const _FriendsStarterCard({required this.onExploreTap});

  final VoidCallback onExploreTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.22),
          width: 0.9,
        ),
      ),
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              Icons.forum_outlined,
              color: cs.onPrimaryContainer,
              size: 21,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Your friends appear here',
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Link up with classmates below to unlock 1-tap chat.',
                  style: GoogleFonts.inter(
                    color: cs.onSurfaceVariant,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          FilledButton.tonal(
            onPressed: onExploreTap,
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: M3Shapes.fullRadius,
              ),
            ),
            child: Text(
              'Explore',
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────────────
// VERTICAL FRIEND CHAT CARD (Friends Mode)
// ────────────────────────────────────────────────────────────────────────────
class _FriendVerticalCard extends StatelessWidget {
  const _FriendVerticalCard({
    super.key,
    required this.user,
    required this.summary,
    required this.currentUid,
    required this.isTyping,
    required this.isOnline,
    this.selected = false,
    required this.onTap,
    required this.onAvatarTap,
    required this.onLongPress,
  });

  final Map<String, dynamic> user;
  final _FriendChatSummary summary;
  final String currentUid;
  final bool isTyping;
  final bool isOnline;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onAvatarTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final displayName = UtopiaApp.sanitizeDisplayName(
      (user['displayName'] ?? 'Friend').toString(),
    );
    final photoUrl = user['photoUrl']?.toString();
    final branch = (user['branch'] ?? '').toString().trim();
    final unreadCount = summary.unreadCount;
    final hasUnread = unreadCount > 0;
    final hasMessage = summary.lastMessage.isNotEmpty;
    final sentByMe = summary.lastMessageSenderId.isNotEmpty &&
        summary.lastMessageSenderId == currentUid;
    final timeLabel = _formatChatTime(summary.lastMessageTimeMillis);
    final roleBadge = RoleBadge.fromUserData(user, size: 14);

    final bg = selected
        ? cs.surfaceContainerHighest
        : (hasUnread ? cs.surfaceContainerHigh : cs.surfaceContainer);

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        splashColor: cs.primary.withValues(alpha: 0.06),
        highlightColor: cs.primary.withValues(alpha: 0.03),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected || hasUnread
                  ? cs.primary.withValues(alpha: 0.4)
                  : cs.outlineVariant.withValues(alpha: 0.2),
              width: selected || hasUnread ? 1.15 : 0.85,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              GestureDetector(
                onTap: onAvatarTap,
                behavior: HitTestBehavior.opaque,
                child: _AvatarWithOnlineDot(
                  displayName: displayName,
                  photoUrl: photoUrl,
                  radius: 25,
                  isOnline: isOnline,
                  ringColor: bg,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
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
                                    fontSize: 15,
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
                    const SizedBox(height: 4),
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
                                  : cs.onSurfaceVariant
                                      .withValues(alpha: 0.65),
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
                                        alpha: hasMessage ? 0.85 : 0.65,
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
                              horizontal: 7.5,
                              vertical: 2,
                            ),
                            constraints: const BoxConstraints(
                              minWidth: 22,
                              minHeight: 22,
                            ),
                            decoration: BoxDecoration(
                              color: cs.primary,
                              borderRadius: M3Shapes.fullRadius,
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

// ────────────────────────────────────────────────────────────────────────────
// EXPLORE PERSON CARD (Responsive 2/3/4-column Card Grid)
// ────────────────────────────────────────────────────────────────────────────
class _ExplorePersonCard extends StatelessWidget {
  const _ExplorePersonCard({
    super.key,
    required this.user,
    required this.currentUid,
    required this.linkStatus,
    required this.isOnline,
    required this.actionLoading,
    required this.onTap,
    required this.onLongPress,
    required this.onPrimaryAction,
  });

  final Map<String, dynamic> user;
  final String currentUid;
  final LinkStatus linkStatus;
  final bool isOnline;
  final bool actionLoading;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onPrimaryAction;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final uid = user['uid'].toString();
    final isMe = uid == currentUid;
    final displayName = UtopiaApp.sanitizeDisplayName(
      (user['displayName'] ?? 'Student').toString(),
    );
    final photoUrl = user['photoUrl']?.toString();
    final branch = (user['branch'] ?? '').toString().trim();
    final bio = (user['bio'] ?? '').toString().trim();
    final wavesCount = (user['wavesReceivedCount'] as num?)?.toInt() ?? 0;
    final roleBadge = RoleBadge.fromUserData(user, size: 13);
    final isLinked = linkStatus == LinkStatus.linked;

    return Material(
      color: cs.surfaceContainer,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        splashColor: cs.primary.withValues(alpha: 0.05),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: isLinked
                  ? cs.primary.withValues(alpha: 0.28)
                  : cs.outlineVariant.withValues(alpha: 0.22),
              width: 0.9,
            ),
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top Row: Avatar + Waves / Friend badge
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _AvatarWithOnlineDot(
                    displayName: displayName,
                    photoUrl: photoUrl,
                    radius: 23,
                    isOnline: isOnline,
                    ringColor: cs.surfaceContainer,
                  ),
                  const Spacer(),
                  if (wavesCount > 0)
                    WaveCountBadge(count: wavesCount, compact: true)
                  else if (isLinked)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: cs.primaryContainer.withValues(alpha: 0.7),
                        borderRadius: M3Shapes.fullRadius,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.link_rounded,
                            size: 11.5,
                            color: cs.onPrimaryContainer,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            'Friend',
                            style: GoogleFonts.inter(
                              color: cs.onPrimaryContainer,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),

              // Middle: Name + Branch + Bio
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              color: cs.onSurface,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.25,
                            ),
                          ),
                        ),
                        if (roleBadge is! SizedBox) ...[
                          const SizedBox(width: 4),
                          roleBadge,
                        ],
                      ],
                    ),
                    const SizedBox(height: 2.5),
                    Text(
                      branch.isNotEmpty ? branch : 'Campus member',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (bio.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        bio,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              // Bottom-aligned Action Pill
              if (isMe)
                Container(
                  height: 34,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    borderRadius: M3Shapes.fullRadius,
                  ),
                  child: Center(
                    child: Text(
                      'You',
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                )
              else
                _ExploreCardActionButton(
                  status: linkStatus,
                  loading: actionLoading,
                  onTap: onPrimaryAction,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExploreCardActionButton extends StatelessWidget {
  const _ExploreCardActionButton({
    required this.status,
    required this.loading,
    required this.onTap,
  });

  final LinkStatus status;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final String label;
    final IconData? icon;
    final Color bg;
    final Color fg;

    switch (status) {
      case LinkStatus.notLinked:
        label = 'Link';
        icon = Icons.person_add_alt_1_rounded;
        bg = cs.primary;
        fg = cs.onPrimary;
        break;
      case LinkStatus.requested:
        label = 'Requested';
        icon = Icons.schedule_rounded;
        bg = cs.surfaceContainerHigh;
        fg = cs.onSurfaceVariant;
        break;
      case LinkStatus.hasIncomingRequest:
        label = 'Accept';
        icon = Icons.check_rounded;
        bg = cs.primary;
        fg = cs.onPrimary;
        break;
      case LinkStatus.linked:
        label = 'Chat';
        icon = Icons.chat_bubble_outline_rounded;
        bg = cs.primaryContainer;
        fg = cs.onPrimaryContainer;
        break;
    }

    return M3Pressable(
      onTap: onTap,
      scaleFactor: 0.96,
      borderRadius: M3Shapes.fullRadius,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        height: 34,
        width: double.infinity,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: M3Shapes.fullRadius,
        ),
        child: Center(
          child: loading
              ? M3ExpressiveShapeLoader(
                  size: 16,
                  showContainer: false,
                  color: fg,
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 13.5, color: fg),
                    const SizedBox(width: 5),
                    Text(
                      label,
                      maxLines: 1,
                      style: GoogleFonts.inter(
                        color: fg,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.1,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────────────
// SHARED AVATAR WITH ONLINE INDICATOR
// ────────────────────────────────────────────────────────────────────────────
class _AvatarWithOnlineDot extends StatelessWidget {
  const _AvatarWithOnlineDot({
    required this.displayName,
    required this.photoUrl,
    required this.radius,
    required this.isOnline,
    required this.ringColor,
  });

  final String displayName;
  final String? photoUrl;
  final double radius;
  final bool isOnline;
  final Color ringColor;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dotSize = radius >= 24 ? 13.0 : 11.0;
    final url = photoUrl;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        CircleAvatar(
          radius: radius,
          backgroundColor: cs.primaryContainer,
          backgroundImage: url != null && url.isNotEmpty
              ? CachedNetworkImageProvider(url)
              : null,
          child: (url == null || url.isEmpty)
              ? Text(
                  displayName.isNotEmpty ? displayName[0].toUpperCase() : 'U',
                  style: GoogleFonts.inter(
                    color: cs.onPrimaryContainer,
                    fontSize: radius * 0.74,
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
              width: dotSize,
              height: dotSize,
              decoration: BoxDecoration(
                color: const Color(0xFF22C55E),
                shape: BoxShape.circle,
                border: Border.all(
                  color: ringColor,
                  width: 2.2,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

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
  if (dayDiff == 1) return 'Yesterday';
  if (dayDiff > 1 && dayDiff < 7) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return days[dt.weekday - 1];
  }
  return '${dt.day}/${dt.month}';
}

// ────────────────────────────────────────────────────────────────────────────
// QUICK PEEK PROFILE SHEET
// ────────────────────────────────────────────────────────────────────────────
class _QuickPeekProfileSheet extends StatefulWidget {
  const _QuickPeekProfileSheet({
    required this.user,
    required this.currentUid,
    required this.interactionService,
    required this.followService,
  });

  final Map<String, dynamic> user;
  final String currentUid;
  final PeopleInteractionService interactionService;
  final FollowService followService;

  @override
  State<_QuickPeekProfileSheet> createState() => _QuickPeekProfileSheetState();
}

class _QuickPeekProfileSheetState extends State<_QuickPeekProfileSheet> {
  bool _loadingFollow = false;
  bool _hasWaved = false;

  @override
  void initState() {
    super.initState();
    widget.interactionService
        .hasWavedRecently(widget.user['uid'].toString())
        .then((waved) {
      if (mounted) setState(() => _hasWaved = waved);
    });
  }

  Future<void> _handleFollow(LinkStatus status) async {
    if (_loadingFollow) return;
    final name = UtopiaApp.sanitizeDisplayName(
      (widget.user['displayName'] ?? 'Student').toString(),
    );
    final targetUid = widget.user['uid'].toString();
    final cs = Theme.of(context).colorScheme;

    if (status == LinkStatus.linked) {
      final confirm = await showModalBottomSheet<bool>(
        context: context,
        backgroundColor: cs.surfaceContainer,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'Unlink with $name?',
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Both of you will be unlinked and won\'t be able to direct message each other until linked again.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    color: cs.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: cs.onSurface,
                          side: BorderSide(
                            color: cs.outlineVariant.withValues(alpha: 0.6),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: M3Shapes.fullRadius,
                          ),
                        ),
                        onPressed: () => Navigator.pop(ctx, false),
                        child: Text(
                          'Cancel',
                          style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: cs.error,
                          foregroundColor: cs.onError,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: M3Shapes.fullRadius,
                          ),
                        ),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: Text(
                          'Unlink',
                          style: GoogleFonts.inter(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      if (confirm != true) return;
    }

    setState(() => _loadingFollow = true);
    try {
      if (status == LinkStatus.linked) {
        await widget.followService.unlink(targetUid);
      } else if (status == LinkStatus.requested) {
        await widget.followService.cancelRequest(targetUid);
      } else if (status == LinkStatus.hasIncomingRequest) {
        await widget.followService.acceptIncomingFrom(targetUid);
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Linked up with $name! 🔗',
            tone: UtopiaSnackBarTone.success,
          );
        }
      } else {
        await widget.followService.sendLinkRequest(targetUid);
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Link request sent to $name',
            tone: UtopiaSnackBarTone.info,
          );
        }
      }
    } finally {
      if (mounted) setState(() => _loadingFollow = false);
    }
  }

  Future<void> _handleWave() async {
    if (_hasWaved) return;
    setState(() => _hasWaved = true);
    await widget.interactionService.sendWave(widget.user['uid'].toString());
  }

  Future<void> _openChat() async {
    final uid = widget.user['uid'].toString();
    final canChat = await widget.followService.canChat(widget.currentUid, uid);
    if (!mounted) return;
    if (!canChat) {
      showUtopiaSnackBar(
        context,
        message: 'You can message students you are linked with.',
        tone: UtopiaSnackBarTone.info,
      );
      return;
    }
    Navigator.pop(context);
    final cleanName = UtopiaApp.sanitizeDisplayName(
      (widget.user['displayName'] ?? 'Student').toString(),
    );
    Navigator.of(context).push(
      buildForwardRoute(
        ChatScreen(
          otherUserId: uid,
          displayName: cleanName,
          email: widget.user['email'] ?? '',
          photoUrl: widget.user['photoUrl']?.toString(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final uid = widget.user['uid'].toString();
    final displayName = UtopiaApp.sanitizeDisplayName(
      (widget.user['displayName'] ?? 'Student').toString(),
    );
    final photoUrl = widget.user['photoUrl']?.toString();
    final bio = (widget.user['bio'] ?? '').toString().trim();
    final branch = (widget.user['branch'] ?? '').toString().trim();
    final instagramId = (widget.user['instagramId'] ?? '').toString().trim();
    final githubId = (widget.user['githubId'] ??
            widget.user['githubUsername'] ??
            '')
        .toString()
        .trim();
    final discordId = (widget.user['discordId'] ??
            widget.user['discordUsername'] ??
            '')
        .toString()
        .trim();
    final letterboxdId = (widget.user['letterboxdId'] ??
            widget.user['letterboxdUsername'] ??
            '')
        .toString()
        .trim();
    final websiteUrl = WebsiteBadge.sanitizeUrl(
      (widget.user['website'] ?? widget.user['websiteUrl'] ?? '').toString(),
    );
    final roleBadge = RoleBadge.fromUserData(widget.user, size: 15);
    final wavesCount = (widget.user['wavesReceivedCount'] as num?)?.toInt() ?? 0;
    final isMe = uid == widget.currentUid;

    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.35),
          width: 0.8,
        ),
      ),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.outlineVariant.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),

            Row(
              children: [
                CircleAvatar(
                  radius: 30,
                  backgroundColor: cs.primaryContainer,
                  backgroundImage: photoUrl != null && photoUrl.isNotEmpty
                      ? CachedNetworkImageProvider(photoUrl)
                      : null,
                  child: (photoUrl == null || photoUrl.isEmpty)
                      ? Text(
                          displayName.isEmpty
                              ? 'U'
                              : displayName[0].toUpperCase(),
                          style: GoogleFonts.inter(
                            color: cs.onPrimaryContainer,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        )
                      : null,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                color: cs.onSurface,
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                              ),
                            ),
                          ),
                          if (roleBadge is! SizedBox) ...[
                            const SizedBox(width: 4),
                            roleBadge,
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (branch.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHigh,
                                borderRadius: M3Shapes.fullRadius,
                              ),
                              child: Text(
                                branch,
                                style: GoogleFonts.inter(
                                  color: cs.onSurfaceVariant,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          if (instagramId.isNotEmpty)
                            InstagramBadge(
                              handle: instagramId,
                              iconSize: 13,
                              compact: true,
                            ),
                          if (githubId.isNotEmpty)
                            GithubBadge(
                              handle: githubId,
                              iconSize: 13,
                              compact: true,
                            ),
                          if (discordId.isNotEmpty)
                            DiscordBadge(
                              handle: discordId,
                              iconSize: 13,
                              compact: true,
                            ),
                          if (letterboxdId.isNotEmpty)
                            LetterboxdBadge(
                              handle: letterboxdId,
                              iconSize: 13,
                              compact: true,
                            ),
                          if (wavesCount > 0)
                            WaveCountBadge(count: wavesCount, compact: true),
                        ],
                      ),
                    ],
                  ),
                ),
                if (!isMe)
                  IconButton(
                    tooltip: 'Report user',
                    onPressed: () => showReportUserSheet(
                      context,
                      reportedUid: uid,
                      reportedName: displayName,
                      reportedEmail: (widget.user['email'] ?? '').toString(),
                      reportedRollNumber: (widget.user['rollNumber'] ??
                              widget.user['rollNo'] ??
                              '')
                          .toString(),
                      reportedUniversityId:
                          (widget.user['selectedUniversityId'] ??
                                  widget.user['universityId'] ??
                                  '')
                              .toString(),
                      reportedPhotoUrl: photoUrl,
                    ),
                    icon: Icon(
                      Icons.flag_outlined,
                      size: 19,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                    ),
                  ),
              ],
            ),

            if (bio.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                bio,
                style: GoogleFonts.inter(
                  color: cs.onSurface,
                  fontSize: 13,
                  height: 1.35,
                ),
              ),
            ],
            if (websiteUrl.isNotEmpty) ...[
              SizedBox(height: bio.isNotEmpty ? 6 : 12),
              WebsiteInlineLink(url: websiteUrl, fontSize: 13, iconSize: 14.5),
            ],

            const SizedBox(height: 18),

            if (!isMe)
              Row(
                children: [
                  Expanded(
                    child: UtopiaWaveButton(
                      hasWaved: _hasWaved,
                      onWave: _handleWave,
                      variant: WaveButtonVariant.outlined,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        side: BorderSide(
                          color: cs.outlineVariant.withValues(alpha: 0.4),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: M3Shapes.fullRadius,
                        ),
                      ),
                      onPressed: _openChat,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 14,
                            color: cs.onSurface,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Message',
                            style: GoogleFonts.inter(
                              color: cs.onSurface,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StreamBuilder<LinkStatus>(
                      stream: widget.followService.linkStatusStream(
                        widget.currentUid,
                        uid,
                      ),
                      builder: (context, statusSnap) {
                        final status = statusSnap.data ?? LinkStatus.notLinked;
                        final isLinked = status == LinkStatus.linked;
                        final isRequested = status == LinkStatus.requested;
                        final hasIncoming =
                            status == LinkStatus.hasIncomingRequest;

                        final String label;
                        if (status == LinkStatus.notLinked) {
                          label = 'Link';
                        } else if (isRequested) {
                          label = 'Requested';
                        } else if (hasIncoming) {
                          label = 'Accept';
                        } else {
                          label = 'Linked';
                        }

                        final isMuted = isLinked || isRequested;

                        return FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor:
                                isMuted ? cs.surfaceContainerHigh : cs.primary,
                            foregroundColor:
                                isMuted ? cs.onSurface : cs.onPrimary,
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: M3Shapes.fullRadius,
                              side: isMuted
                                  ? BorderSide(
                                      color: cs.outlineVariant
                                          .withValues(alpha: 0.4),
                                    )
                                  : BorderSide.none,
                            ),
                          ),
                          onPressed: () => _handleFollow(status),
                          child: Text(
                            label,
                            style: GoogleFonts.inter(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────────────
// BRANCH PICKER SHEET
// ────────────────────────────────────────────────────────────────────────────
class _BranchPickerSheet extends StatefulWidget {
  const _BranchPickerSheet({
    required this.selectedBranch,
    this.branchCounts = const {},
    this.totalCount = 0,
    required this.onSelectBranch,
  });

  final String selectedBranch;
  final Map<String, int> branchCounts;
  final int totalCount;
  final ValueChanged<String> onSelectBranch;

  @override
  State<_BranchPickerSheet> createState() => _BranchPickerSheetState();
}

class _BranchPickerSheetState extends State<_BranchPickerSheet> {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = kBTechBranches;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.75,
      ),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.35),
          width: 0.8,
        ),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SafeArea(
        top: false,
        child: Material(
          color: Colors.transparent,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Filter by Academic Branch',
                style: GoogleFonts.inter(
                  color: cs.onSurface,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  physics: const BouncingScrollPhysics(),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  children: [
                    ListTile(
                      dense: true,
                      shape: RoundedRectangleBorder(
                        borderRadius: M3Shapes.mediumRadius,
                      ),
                      tileColor: widget.selectedBranch == 'All'
                          ? cs.primary.withValues(alpha: 0.12)
                          : null,
                      title: Text(
                        'All Branches',
                        style: GoogleFonts.inter(
                          color: widget.selectedBranch == 'All'
                              ? cs.primary
                              : cs.onSurface,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.totalCount > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: widget.selectedBranch == 'All'
                                    ? cs.primary.withValues(alpha: 0.18)
                                    : cs.surfaceContainerHighest,
                                borderRadius: M3Shapes.fullRadius,
                              ),
                              child: Text(
                                '${widget.totalCount} members',
                                style: GoogleFonts.inter(
                                  color: widget.selectedBranch == 'All'
                                      ? cs.primary
                                      : cs.onSurfaceVariant,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          if (widget.selectedBranch == 'All') ...[
                            const SizedBox(width: 6),
                            Icon(
                              Icons.check_circle_rounded,
                              color: cs.primary,
                              size: 18,
                            ),
                          ],
                        ],
                      ),
                      onTap: () {
                        widget.onSelectBranch('All');
                        Navigator.pop(context);
                      },
                    ),
                    ...filtered.map((b) {
                      final count = widget.branchCounts[b] ?? 0;
                      final isSelected = widget.selectedBranch == b;
                      return ListTile(
                        dense: true,
                        shape: RoundedRectangleBorder(
                          borderRadius: M3Shapes.mediumRadius,
                        ),
                        tileColor: isSelected
                            ? cs.primary.withValues(alpha: 0.12)
                            : null,
                        title: Text(
                          b,
                          style: GoogleFonts.inter(
                            color: isSelected ? cs.primary : cs.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? cs.primary.withValues(alpha: 0.18)
                                    : count > 0
                                        ? cs.surfaceContainerHighest
                                        : Colors.transparent,
                                borderRadius: M3Shapes.fullRadius,
                              ),
                              child: Text(
                                count > 0
                                    ? '$count ${count == 1 ? 'member' : 'members'}'
                                    : '0',
                                style: GoogleFonts.inter(
                                  color: isSelected
                                      ? cs.primary
                                      : count > 0
                                          ? cs.onSurface
                                          : cs.onSurfaceVariant
                                              .withValues(alpha: 0.5),
                                  fontSize: 11,
                                  fontWeight: count > 0
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                            if (isSelected) ...[
                              const SizedBox(width: 6),
                              Icon(
                                Icons.check_circle_rounded,
                                color: cs.primary,
                                size: 18,
                              ),
                            ],
                          ],
                        ),
                        onTap: () {
                          widget.onSelectBranch(b);
                          Navigator.pop(context);
                        },
                      );
                    }),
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

// ────────────────────────────────────────────────────────────────────────────
// SET USER BRANCH BOTTOM SHEET
// ────────────────────────────────────────────────────────────────────────────
class _SetUserBranchSheet extends StatefulWidget {
  const _SetUserBranchSheet({
    required this.currentUid,
    this.branchCounts = const {},
    required this.onBranchSaved,
  });

  final String currentUid;
  final Map<String, int> branchCounts;
  final ValueChanged<String> onBranchSaved;

  @override
  State<_SetUserBranchSheet> createState() => _SetUserBranchSheetState();
}

class _SetUserBranchSheetState extends State<_SetUserBranchSheet> {
  final TextEditingController _filterController = TextEditingController();
  String _query = '';
  bool _saving = false;

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  Future<void> _selectBranch(String branch) async {
    if (_saving) return;
    setState(() => _saving = true);
    HapticFeedback.selectionClick();

    try {
      if (widget.currentUid.isNotEmpty) {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(widget.currentUid)
            .set({'branch': branch}, SetOptions(merge: true));
      }
      if (mounted) {
        Navigator.pop(context);
        widget.onBranchSaved(branch);
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Failed to save branch: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = kBTechBranches.where((b) {
      if (_query.isEmpty) return true;
      return b.toLowerCase().contains(_query.toLowerCase());
    }).toList();

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.8,
      ),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.35),
          width: 0.8,
        ),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SafeArea(
        top: false,
        child: Material(
          color: Colors.transparent,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Select Academic Branch',
                style: GoogleFonts.inter(
                  color: cs.onSurface,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Personalize your peer directory and campus connections.',
                style: GoogleFonts.inter(
                  color: cs.onSurfaceVariant,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                height: 46,
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  borderRadius: M3Shapes.fullRadius,
                  border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.35),
                  ),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Icon(
                      Icons.search_rounded,
                      color: cs.onSurfaceVariant,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _filterController,
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 13.5,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Search branches...',
                          hintStyle: GoogleFonts.inter(
                            color: cs.onSurfaceVariant,
                            fontSize: 13.5,
                          ),
                          border: InputBorder.none,
                          isDense: true,
                        ),
                        onChanged: (v) => setState(() => _query = v.trim()),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  physics: const BouncingScrollPhysics(),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 4),
                  itemBuilder: (context, index) {
                    final branch = filtered[index];
                    final count = widget.branchCounts[branch] ?? 0;
                    return ListTile(
                      dense: true,
                      shape: RoundedRectangleBorder(
                        borderRadius: M3Shapes.mediumRadius,
                      ),
                      title: Text(
                        branch,
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: count > 0
                          ? Text(
                              '$count ${count == 1 ? 'student' : 'students'} in this branch',
                              style: GoogleFonts.inter(
                                color: cs.onSurfaceVariant,
                                fontSize: 11,
                              ),
                            )
                          : null,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (count > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHighest,
                                borderRadius: M3Shapes.fullRadius,
                              ),
                              child: Text(
                                '$count',
                                style: GoogleFonts.inter(
                                  color: cs.primary,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: cs.onSurfaceVariant,
                            size: 18,
                          ),
                        ],
                      ),
                      onTap: () => _selectBranch(branch),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────────────
// SKELETON & EMPTY STATE
// ────────────────────────────────────────────────────────────────────────────
class _PeopleSkeleton extends StatelessWidget {
  const _PeopleSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 80),
      child: Center(child: M3ExpressiveShapeLoader(size: 64)),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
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
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 34, color: cs.primary),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              style: GoogleFonts.inter(
                color: cs.onSurface,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              style: GoogleFonts.inter(
                color: cs.onSurfaceVariant,
                fontSize: 12.5,
                height: 1.4,
              ),
              textAlign: TextAlign.center,
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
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

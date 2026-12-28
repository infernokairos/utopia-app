import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../main.dart';
import '../screens/academic_resource_detail_screen.dart';
import '../services/academics_service.dart';
import '../services/cache_service.dart';
import '../services/file_cache_service.dart';
import '../services/file_upload_service.dart';
import '../services/link_metadata_service.dart';
import '../services/moderation_service.dart';
import '../services/notification_service.dart';
import '../services/role_service.dart';
import '../services/uni_chat_service.dart';
import '../widgets/app_motion.dart';
import '../widgets/chat_media_picker.dart';
import '../widgets/chat_media_viewer.dart';
import '../widgets/chat_rich_content.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/superuser_badge.dart';
import '../widgets/utopia_snackbar.dart';
import 'user_profile_screen.dart';

class _PendingChatAttachment {
  final File file;
  final String fileName;
  final int sizeBytes;
  final String mediaType; // 'image' or 'file'

  const _PendingChatAttachment({
    required this.file,
    required this.fileName,
    required this.sizeBytes,
    required this.mediaType,
  });
}

class _OptimisticUniMessage {
  final String id;
  final Map<String, dynamic> basePayload;
  final Timestamp sentAt;
  final String text;
  final String caption;
  final _PendingChatAttachment? attachment;
  final String? mediaType;
  String? mediaUrl;
  bool isUploading;
  double progress = 0.02;
  String? errorMessage;

  _OptimisticUniMessage({
    required this.id,
    required this.basePayload,
    required this.sentAt,
    required this.text,
    this.caption = '',
    this.attachment,
    this.mediaType,
    this.mediaUrl,
    this.isUploading = false,
  });

  Map<String, dynamic> toMessageData() {
    final effectiveType = mediaType ?? attachment?.mediaType;
    return <String, dynamic>{
      ...basePayload,
      'text': text,
      'timestamp': sentAt,
      if (caption.isNotEmpty) 'caption': caption,
      if (mediaUrl != null && mediaUrl!.isNotEmpty) 'mediaUrl': mediaUrl,
      'mediaType': ?effectiveType,
      if (attachment != null) ...{
        'fileName': attachment!.fileName,
        'fileSizeBytes': attachment!.sizeBytes,
        'fileSizeLabel': _formatBytes(attachment!.sizeBytes),
      },
    };
  }

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class _UniMessageEntry {
  final String id;
  final Map<String, dynamic> data;
  final bool hasPendingWrites;
  final _OptimisticUniMessage? optimistic;

  const _UniMessageEntry({
    required this.id,
    required this.data,
    required this.hasPendingWrites,
    this.optimistic,
  });
}

class UniChatScreen extends StatefulWidget {
  final String universityId;
  const UniChatScreen({super.key, required this.universityId});

  @override
  State<UniChatScreen> createState() => _UniChatScreenState();
}

class _UniChatScreenState extends State<UniChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode();
  final TextEditingController _searchController = TextEditingController();
  final ImagePicker _imagePicker = ImagePicker();

  bool _sending = false;
  bool _isAnonymous = false;
  DateTime? _lastSent;
  String? _editingMessageId;
  Map<String, dynamic>? _replyingToMessage;
  _PendingChatAttachment? _pendingAttachment;
  final List<_OptimisticUniMessage> _optimisticMessages = [];
  final Map<String, File> _localMediaFiles = {};
  bool _showScrollDown = false;
  bool _hasNewMessagesWhileScrolled = false;
  String? _lastSeenTopDocId;
  String _utopiaChatNotifMode = 'replies'; // 'all', 'replies', 'off'
  final Set<String> _touchedMessageIds = {};
  final Set<String> _locallyViewedDocIds = {};
  final Set<String> _downloadingFileIds = {};
  final Map<String, Map<String, dynamic>> _userProfilesByUid = {};
  final Set<String> _fetchedUserUids = {};
  final Set<String> _fetchingUserUids = {};
  List<QueryDocumentSnapshot> _latestVisibleDocs = const [];

  // Search state
  bool _searchActive = false;
  String _searchQuery = '';

  // Moderation & superuser state
  StreamSubscription<UserModerationState>? _moderationSub;
  UserModerationState _moderationState =
      ModerationService.instance.currentCachedState;
  bool _isSuperUser = false;

  String get _currentUid => FirebaseAuth.instance.currentUser?.uid ?? '';
  String get _currentName => FirebaseAuth.instance.currentUser?.displayName ?? 'Student';
  String get _currentEmail => FirebaseAuth.instance.currentUser?.email ?? '';


  int _getViewCount(Map<String, dynamic> data) {
    final views = data['views'];
    if (views is List) {
      return views.isNotEmpty ? views.length : 1;
    }
    final count = data['viewCount'] ?? data['viewsCount'];
    if (count is int && count > 0) {
      return count;
    }
    return 1;
  }

  void _trackVisibleViews(List<QueryDocumentSnapshot> docs) {
    if (_currentUid.isEmpty || _effectiveUniversityId.isEmpty) return;
    final unviewedDocIds = <String>[];
    for (final doc in docs) {
      if (_locallyViewedDocIds.contains(doc.id)) continue;
      final data = doc.data() as Map<String, dynamic>?;
      if (data == null) continue;
      final views = data['views'];
      final hasViewed = views is List && views.contains(_currentUid);
      if (!hasViewed) {
        _locallyViewedDocIds.add(doc.id);
        unviewedDocIds.add(doc.id);
      } else {
        _locallyViewedDocIds.add(doc.id);
      }
    }
    if (unviewedDocIds.isNotEmpty) {
      UniChatService().markMessagesAsViewed(
        universityId: _effectiveUniversityId,
        messageIds: unviewedDocIds,
        userId: _currentUid,
      );
    }
  }

  // Palette for distinctive student sender identity colors
  static const List<Color> _senderPaletteDark = [
    Color(0xFF38BDF8), // Sky
    Color(0xFF818CF8), // Indigo
    Color(0xFFA78BFA), // Violet
    Color(0xFFF472B6), // Pink
    Color(0xFFFB7185), // Rose
    Color(0xFFFBBF24), // Amber
    Color(0xFF34D399), // Emerald
    Color(0xFF2DD4BF), // Teal
  ];

  static const List<Color> _senderPaletteLight = [
    Color(0xFF0284C7), // Deep Sky
    Color(0xFF4F46E5), // Deep Indigo
    Color(0xFF7C3AED), // Deep Violet
    Color(0xFFDB2777), // Deep Pink
    Color(0xFFE11D48), // Deep Rose
    Color(0xFFD97706), // Deep Amber
    Color(0xFF059669), // Deep Emerald
    Color(0xFF0D9488), // Deep Teal
  ];

  Color _getSenderColor(String seed, bool isDarkTheme) {
    final palette = isDarkTheme ? _senderPaletteDark : _senderPaletteLight;
    final hash = seed.hashCode.abs();
    return palette[hash % palette.length];
  }

  bool _isAiMessage(Map<String, dynamic> data) =>
      UniChatService.isAiMessage(data);

  void _ensureSenderProfilesLoaded(List<QueryDocumentSnapshot> docs) {
    final missing = <String>{};
    for (final doc in docs) {
      final data = doc.data() as Map<String, dynamic>? ?? const {};
      if (_isAiMessage(data) || UniChatService.isAnonymousMessage(data)) continue;
      final uid = (data['senderId'] ?? '').toString().trim();
      if (uid.isEmpty ||
          _fetchedUserUids.contains(uid) ||
          _fetchingUserUids.contains(uid)) {
        continue;
      }
      missing.add(uid);
    }
    if (missing.isEmpty) return;

    _fetchingUserUids.addAll(missing);
    unawaited(_fetchUserProfilesBatch(missing.toList()));
  }

  Future<void> _fetchUserProfilesBatch(List<String> uids) async {
    final loaded = <String, Map<String, dynamic>>{};
    try {
      for (var i = 0; i < uids.length; i += 30) {
        final chunk = uids.sublist(i, i + 30 > uids.length ? uids.length : i + 30);
        final qs = await FirebaseFirestore.instance
            .collection('users')
            .where(FieldPath.documentId, whereIn: chunk)
            .get();
        for (final doc in qs.docs) {
          loaded[doc.id] = doc.data();
        }
      }
    } catch (_) {
      // Fall back to message-level senderName/senderEmail if profile fetch fails.
    } finally {
      _fetchingUserUids.removeAll(uids);
      _fetchedUserUids.addAll(uids);
      if (loaded.isNotEmpty && mounted) {
        setState(() {
          _userProfilesByUid.addAll(loaded);
        });
      }
    }
  }

  late String _effectiveUniversityId;
  late Stream<QuerySnapshot> _messagesStream;

  static String _normalizeUniId(String id) {
    final trimmed = id.trim().toLowerCase();
    if (trimmed.isEmpty || trimmed == 'support') return 'support';
    return trimmed;
  }

  @override
  void initState() {
    super.initState();
    _effectiveUniversityId = _normalizeUniId(
      widget.universityId.isNotEmpty && widget.universityId != 'support'
          ? widget.universityId
          : (U.cachedUniversityId.isNotEmpty ? U.cachedUniversityId : widget.universityId),
    );

    NotificationService.setActiveChat('uni_$_effectiveUniversityId');
    _loadNotifPreference();
    _initMessagesStream();
    _resolveUniversityId();
    _scrollController.addListener(_onScroll);
    _moderationSub = ModerationService.instance
        .streamCurrentUserModeration()
        .listen((state) {
      if (mounted) setState(() => _moderationState = state);
    });
    RoleService().isSuperUser().then((isSuper) {
      if (mounted) setState(() => _isSuperUser = isSuper);
    });
  }

  Future<void> _loadNotifPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final mode = prefs.getString('pref_notif_utopia_chat_mode') ?? 'replies';
      if (mounted) {
        setState(() => _utopiaChatNotifMode = mode);
      }
      final uid = _currentUid;
      if (uid.isNotEmpty) {
        final doc = await FirebaseFirestore.instance.collection('users').doc(uid).get();
        if (doc.exists && mounted) {
          final data = doc.data() ?? {};
          final notifPrefs = (data['notification_preferences'] as Map<String, dynamic>?) ?? {};
          final remoteMode = (notifPrefs['utopia_chat'] as String?) ??
              (data['notif_utopia_chat_mode'] as String?);
          if (remoteMode != null && remoteMode.isNotEmpty && mounted) {
            setState(() => _utopiaChatNotifMode = remoteMode);
            await prefs.setString('pref_notif_utopia_chat_mode', remoteMode);
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _updateNotifMode(String mode) async {
    HapticFeedback.selectionClick();
    setState(() => _utopiaChatNotifMode = mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('pref_notif_utopia_chat_mode', mode);

    final uid = _currentUid;
    if (uid.isNotEmpty) {
      try {
        await FirebaseFirestore.instance.collection('users').doc(uid).set({
          'notification_preferences': {
            'utopia_chat': mode,
          },
          'notif_utopia_chat_mode': mode,
        }, SetOptions(merge: true));
      } catch (e) {
        debugPrint('Error updating utopia chat notification mode: $e');
      }
    }
  }

  void _initMessagesStream() {
    final uniId = _normalizeUniId(_effectiveUniversityId);
    _messagesStream = FirebaseFirestore.instance
        .collection('uni_chats')
        .doc(uniId)
        .collection('messages')
        .orderBy('timestamp', descending: true)
        .snapshots(includeMetadataChanges: true);
    UniChatService().markAsSeen(uniId);
  }

  Future<void> _resolveUniversityId() async {
    final uid = _currentUid;
    if (uid.isNotEmpty) {
      try {
        final doc = await FirebaseFirestore.instance.collection('users').doc(uid).get();
        final data = doc.data() ?? {};
        final selectedId = (data['selectedUniversityId'] as String? ?? data['universityId'] as String? ?? '').trim();
        final normalizedSelected = _normalizeUniId(selectedId);
        if (normalizedSelected.isNotEmpty && normalizedSelected != _effectiveUniversityId) {
          if (mounted) {
            setState(() {
              _effectiveUniversityId = normalizedSelected;
              U.cachedUniversityId = normalizedSelected;
              NotificationService.setActiveChat('uni_$normalizedSelected');
              _initMessagesStream();
            });
            unawaited(CacheService().saveAppSetting('cached_university_id', normalizedSelected));
          }
        }
      } catch (_) {}
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final offset = _scrollController.offset;
    final show = offset > 140.0;
    if (show != _showScrollDown) {
      setState(() => _showScrollDown = show);
    }
    if (offset <= 30.0) {
      if (_hasNewMessagesWhileScrolled) {
        setState(() => _hasNewMessagesWhileScrolled = false);
      }
      UniChatService().markAsSeen(_effectiveUniversityId);
    }
  }

  void _scrollToBottom() {
    HapticFeedback.lightImpact();
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0.0,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    }
    if (_hasNewMessagesWhileScrolled) {
      setState(() => _hasNewMessagesWhileScrolled = false);
    }
    UniChatService().markAsSeen(_effectiveUniversityId);
  }

  /// Evaluates whether a string consists ONLY of 1-4 emojis (with optional whitespace).
  bool _isOnlyEmoji(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    final emojiRegex = RegExp(
      r'(\u00a9|\u00ae|[\u2000-\u3300]|\ud83c[\ud000-\udfff]|\ud83d[\ud000-\udfff]|\ud83e[\ud000-\udfff])',
    );
    final stripped = trimmed.replaceAll(emojiRegex, '').replaceAll(RegExp(r'\s+'), '');
    if (stripped.isNotEmpty) return false;

    final matches = emojiRegex.allMatches(trimmed);
    return matches.isNotEmpty && matches.length <= 4;
  }

  int _countEmojiCharacters(String text) {
    final emojiRegex = RegExp(
      r'(\u00a9|\u00ae|[\u2000-\u3300]|\ud83c[\ud000-\udfff]|\ud83d[\ud000-\udfff]|\ud83e[\ud000-\udfff])',
    );
    return emojiRegex.allMatches(text.trim()).length;
  }

  String _formatFileSize(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _mimeTypeForFileName(String fileName) {
    final ext = fileName.split('.').last.toLowerCase();
    switch (ext) {
      case 'pdf':
        return 'application/pdf';
      case 'doc':
        return 'application/msword';
      case 'docx':
        return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      case 'ppt':
        return 'application/vnd.ms-powerpoint';
      case 'pptx':
        return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
      case 'xls':
        return 'application/vnd.ms-excel';
      case 'xlsx':
        return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      case 'csv':
        return 'text/csv';
      case 'txt':
      case 'md':
      case 'log':
        return 'text/plain';
      case 'zip':
        return 'application/zip';
      case 'png':
        return 'image/png';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      default:
        return '*/*';
    }
  }

  Future<void> _send() async {
    if (_moderationState.isCampusChatRestricted ||
        _moderationState.isAccountBlocked) {
      showUtopiaSnackBar(
        context,
        message: 'You are restricted from sending messages in Campus Chat.',
        tone: UtopiaSnackBarTone.error,
      );
      return;
    }
    final text = _controller.text.trim();
    final pendingAttachment = _pendingAttachment;
    if (_sending || (text.isEmpty && pendingAttachment == null)) return;

    if (_editingMessageId != null) {
      final msgId = _editingMessageId!;
      if (text.isEmpty) return;
      setState(() => _sending = true);
      try {
        await FirebaseFirestore.instance
            .collection('uni_chats')
            .doc(_effectiveUniversityId)
            .collection('messages')
            .doc(msgId)
            .update({
          'text': text,
          'isEdited': true,
          'editedAt': FieldValue.serverTimestamp(),
        });
        _controller.clear();
        setState(() {
          _editingMessageId = null;
        });
      } catch (e) {
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Failed to edit message',
            tone: UtopiaSnackBarTone.error,
          );
        }
      } finally {
        if (mounted) setState(() => _sending = false);
      }
      return;
    }

    if (_lastSent != null && DateTime.now().difference(_lastSent!).inSeconds < 2) {
      showUtopiaSnackBar(
        context,
        message: 'Slow down a moment!',
        tone: UtopiaSnackBarTone.error,
      );
      return;
    }

    final replyPayload = _replyingToMessage != null
        ? UniChatService.buildReplyPayload(
            targetMessageId: (_replyingToMessage!['id'] ?? '').toString(),
            targetData: _replyingToMessage!,
          )
        : null;

    final currentPhotoUrl = FirebaseAuth.instance.currentUser?.photoURL;
    final sentAt = Timestamp.now();
    final messageId = FirebaseFirestore.instance
        .collection('uni_chats')
        .doc(_effectiveUniversityId)
        .collection('messages')
        .doc()
        .id;

    final basePayload = UniChatService.buildMessageBasePayload(
      senderId: _currentUid,
      senderName: _currentName,
      senderEmail: _currentEmail,
      senderPhotoUrl: currentPhotoUrl,
      isAnonymous: _isAnonymous,
      replyTo: replyPayload,
      timestamp: sentAt,
    );

    _lastSent = DateTime.now();
    _controller.clear();

    if (pendingAttachment != null) {
      final isImage = pendingAttachment.mediaType == 'image';
      if (isImage) {
        _localMediaFiles[messageId] = pendingAttachment.file;
      }
      final fallbackLabel =
          isImage ? '📷 Photo' : '📎 ${pendingAttachment.fileName}';
      final item = _OptimisticUniMessage(
        id: messageId,
        basePayload: basePayload,
        sentAt: sentAt,
        text: text.isNotEmpty ? text : fallbackLabel,
        caption: text,
        attachment: pendingAttachment,
        mediaType: pendingAttachment.mediaType,
        isUploading: true,
      );

      setState(() {
        _pendingAttachment = null;
        _replyingToMessage = null;
        _optimisticMessages.insert(0, item);
      });

      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        );
      }

      unawaited(_uploadAndCommitUniAttachment(item));
      return;
    }

    final item = _OptimisticUniMessage(
      id: messageId,
      basePayload: basePayload,
      sentAt: sentAt,
      text: text,
    );

    setState(() {
      _replyingToMessage = null;
      _optimisticMessages.insert(0, item);
    });

    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }

    unawaited(_commitUniMessage(item));
  }

  Future<void> _commitUniMessage(_OptimisticUniMessage item) async {
    if (mounted && item.errorMessage != null) {
      setState(() => item.errorMessage = null);
    }
    try {
      await FirebaseFirestore.instance
          .collection('uni_chats')
          .doc(_effectiveUniversityId)
          .collection('messages')
          .doc(item.id)
          .set(item.toMessageData());
      UniChatService().markAsSeen(_effectiveUniversityId);
      if (mounted) {
        setState(() {
          _optimisticMessages.removeWhere((m) => m.id == item.id);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          item.errorMessage =
              e is FirebaseException ? (e.message ?? e.code) : 'Failed to send';
        });
      }
    }
  }

  Future<void> _uploadAndCommitUniAttachment(
    _OptimisticUniMessage item,
  ) async {
    final attachment = item.attachment;
    if (attachment == null) return;

    if (mounted) {
      setState(() {
        item.errorMessage = null;
        item.isUploading = item.mediaUrl == null;
        if (item.isUploading) item.progress = 0.02;
      });
    }

    try {
      var uploadedUrl = item.mediaUrl;
      if (uploadedUrl == null || uploadedUrl.isEmpty) {
        uploadedUrl = await FileUploadService().uploadFile(
          file: attachment.file,
          originalFilename: attachment.fileName,
          universityId: _effectiveUniversityId,
          onProgress: (p) {
            if (!mounted) return;
            if ((p - item.progress).abs() >= 0.03 || p >= 0.99) {
              setState(() => item.progress = p);
            }
          },
        );
        item.mediaUrl = uploadedUrl;
        if (mounted) {
          setState(() => item.isUploading = false);
        }
      }

      await FirebaseFirestore.instance
          .collection('uni_chats')
          .doc(_effectiveUniversityId)
          .collection('messages')
          .doc(item.id)
          .set(item.toMessageData());

      UniChatService().markAsSeen(_effectiveUniversityId);
      if (mounted) {
        setState(() {
          _optimisticMessages.removeWhere((m) => m.id == item.id);
        });
      }
    } on FileUploadException catch (e) {
      if (mounted) {
        setState(() {
          item.isUploading = false;
          item.errorMessage = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          item.isUploading = false;
          item.errorMessage =
              e is FirebaseException ? (e.message ?? e.code) : 'Upload failed';
        });
      }
    }
  }

  Future<void> _sendMedia({
    required String mediaUrl,
    required String mediaType, // 'gif' or 'sticker'
  }) async {
    if (_moderationState.isCampusChatRestricted ||
        _moderationState.isAccountBlocked) {
      showUtopiaSnackBar(
        context,
        message: 'You are restricted from sending media in Campus Chat.',
        tone: UtopiaSnackBarTone.error,
      );
      return;
    }
    if (_sending) return;

    final replyPayload = _replyingToMessage != null
        ? UniChatService.buildReplyPayload(
            targetMessageId: (_replyingToMessage!['id'] ?? '').toString(),
            targetData: _replyingToMessage!,
          )
        : null;
    final currentPhotoUrl = FirebaseAuth.instance.currentUser?.photoURL;
    final sentAt = Timestamp.now();
    final messageId = FirebaseFirestore.instance
        .collection('uni_chats')
        .doc(_effectiveUniversityId)
        .collection('messages')
        .doc()
        .id;
    final basePayload = UniChatService.buildMessageBasePayload(
      senderId: _currentUid,
      senderName: _currentName,
      senderEmail: _currentEmail,
      senderPhotoUrl: currentPhotoUrl,
      isAnonymous: _isAnonymous,
      replyTo: replyPayload,
      timestamp: sentAt,
    );

    final item = _OptimisticUniMessage(
      id: messageId,
      basePayload: basePayload,
      sentAt: sentAt,
      text: mediaType == 'gif' ? '👾 GIF' : '🎨 Sticker',
      mediaUrl: mediaUrl,
      mediaType: mediaType,
    );

    setState(() {
      _replyingToMessage = null;
      _optimisticMessages.insert(0, item);
    });
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }

    unawaited(_commitUniMessage(item));
  }

  void _retryOptimistic(_OptimisticUniMessage item) {
    if (item.attachment != null) {
      unawaited(_uploadAndCommitUniAttachment(item));
    } else {
      unawaited(_commitUniMessage(item));
    }
  }

  void _removeOptimistic(String id) {
    setState(() {
      _optimisticMessages.removeWhere((m) => m.id == id);
      _localMediaFiles.remove(id);
    });
  }

  void _openMediaPicker() {
    ChatMediaPickerSheet.show(
      context,
      onSelectGif: (url) => _sendMedia(mediaUrl: url, mediaType: 'gif'),
      onSelectSticker: (url) => _sendMedia(mediaUrl: url, mediaType: 'sticker'),
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await _imagePicker.pickImage(
        source: source,
        maxWidth: 1920,
        maxHeight: 1920,
        imageQuality: 85,
      );
      if (picked == null) return;

      final file = File(picked.path);
      final sizeBytes = await file.length();
      if (sizeBytes <= 0) {
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Selected image is empty.',
            tone: UtopiaSnackBarTone.error,
          );
        }
        return;
      }
      if (sizeBytes > kMaxUploadBytes) {
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message:
                'Image is too large (${_formatFileSize(sizeBytes)}). Maximum is 9 MB.',
            tone: UtopiaSnackBarTone.error,
          );
        }
        return;
      }

      final fileName = picked.name.trim().isNotEmpty
          ? picked.name.trim()
          : 'photo_${DateTime.now().millisecondsSinceEpoch}.jpg';

      if (mounted) {
        setState(() {
          _editingMessageId = null;
          _pendingAttachment = _PendingChatAttachment(
            file: file,
            fileName: fileName,
            sizeBytes: sizeBytes,
            mediaType: 'image',
          );
        });
        _focusNode.requestFocus();
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Could not pick image: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  Future<void> _pickDocumentFile() async {
    try {
      final picked = await FileUploadService().pickFile();
      if (picked == null) return;

      final (file, fileName) = picked;
      final sizeBytes = await file.length();
      if (sizeBytes <= 0) {
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Selected file is empty.',
            tone: UtopiaSnackBarTone.error,
          );
        }
        return;
      }

      if (mounted) {
        setState(() {
          _editingMessageId = null;
          _pendingAttachment = _PendingChatAttachment(
            file: file,
            fileName: fileName,
            sizeBytes: sizeBytes,
            mediaType: 'file',
          );
        });
        _focusNode.requestFocus();
      }
    } on FileUploadException catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: e.message,
          tone: UtopiaSnackBarTone.error,
        );
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Could not pick file: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  void _clearPendingAttachment() {
    setState(() => _pendingAttachment = null);
  }

  void _showAttachmentSheet() {
    if (_moderationState.isCampusChatRestricted ||
        _moderationState.isAccountBlocked) {
      return;
    }
    if (_editingMessageId != null) {
      showUtopiaSnackBar(
        context,
        message: 'Finish editing your message before attaching media.',
        tone: UtopiaSnackBarTone.info,
      );
      return;
    }

    HapticFeedback.lightImpact();
    final cs = Theme.of(context).colorScheme;

    showModalBottomSheet(
      context: context,
      backgroundColor: cs.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        Widget buildOption({
          required IconData icon,
          required String label,
          required Color accent,
          required VoidCallback onTap,
        }) {
          return Expanded(
            child: Material(
              color: cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () {
                  Navigator.pop(ctx);
                  onTap();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.14),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(icon, color: accent, size: 22),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        label,
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: cs.outlineVariant.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      Text(
                        'Share attachment',
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        'Max 9 MB',
                        style: GoogleFonts.inter(
                          color: cs.onSurfaceVariant,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    buildOption(
                      icon: Icons.photo_library_rounded,
                      label: 'Photo',
                      accent: cs.primary,
                      onTap: () => _pickImage(ImageSource.gallery),
                    ),
                    const SizedBox(width: 10),
                    buildOption(
                      icon: Icons.photo_camera_rounded,
                      label: 'Camera',
                      accent: cs.tertiary,
                      onTap: () => _pickImage(ImageSource.camera),
                    ),
                    const SizedBox(width: 10),
                    buildOption(
                      icon: Icons.insert_drive_file_rounded,
                      label: 'File',
                      accent: U.blue,
                      onTap: _pickDocumentFile,
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openFileAttachment({
    required String messageId,
    required String url,
    required String fileName,
  }) async {
    if (_downloadingFileIds.contains(messageId)) return;

    final fileCache = FileCacheService();
    final cachedPath = await fileCache.getCachedPath(url);
    if (cachedPath != null) {
      await _launchLocalOrRemoteFile(cachedPath, url, fileName);
      return;
    }

    if (mounted) {
      setState(() => _downloadingFileIds.add(messageId));
    }
    try {
      final localPath = await fileCache.downloadFile(url);
      if (localPath != null) {
        await _launchLocalOrRemoteFile(localPath, url, fileName);
      } else {
        final uri = Uri.tryParse(url);
        if (uri != null && await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        } else if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Could not download file.',
            tone: UtopiaSnackBarTone.error,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Error opening file: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _downloadingFileIds.remove(messageId));
      }
    }
  }

  Future<void> _launchLocalOrRemoteFile(
    String localPath,
    String url,
    String fileName,
  ) async {
    final mime = _mimeTypeForFileName(fileName);
    var result = mime == '*/*'
        ? await OpenFilex.open(localPath)
        : await OpenFilex.open(localPath, type: mime);
    if (result.type != ResultType.done && mime != '*/*') {
      result = await OpenFilex.open(localPath);
    }
    if (result.type != ResultType.done) {
      final uri = Uri.tryParse(url);
      if (uri != null && await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else if (mounted) {
        showUtopiaSnackBar(
          context,
          message: result.type == ResultType.noAppToOpen
              ? 'No app available to open $fileName'
              : 'Could not open $fileName',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  List<ChatMediaItem> _buildMediaGalleryItems(bool isDarkTheme) {
    final items = <ChatMediaItem>[];
    // Chronological order (oldest -> newest) for natural WhatsApp-like swipe.
    for (final doc in _latestVisibleDocs.reversed) {
      final data = doc.data() as Map<String, dynamic>? ?? const {};
      final url = (data['mediaUrl'] ?? '').toString();
      if (url.isEmpty) continue;
      final mediaType = (data['mediaType'] ?? '').toString();
      final isGif = mediaType == 'gif' ||
          (url.contains('.gif') && mediaType != 'sticker' && mediaType != 'file');
      final isImage = mediaType == 'image';
      if (!isImage && !isGif) continue;

      final isMe = UniChatService.isOwnMessage(data, _currentUid);
      final senderInfo = _resolveSenderInfo(data, isDarkTheme);
      final ts = data['timestamp'] as Timestamp?;
      items.add(
        ChatMediaItem(
          id: doc.id,
          url: url,
          localFilePath: _localMediaFiles[doc.id]?.path,
          heroTag: 'uni_media_${doc.id}',
          fileName: data['fileName'] as String?,
          caption: (data['caption'] ?? '').toString().trim(),
          senderName: isMe ? 'You' : senderInfo.displayName,
          timestampLabel: ts != null ? _formatTime(ts) : null,
        ),
      );
    }
    return items;
  }

  void _openMediaPreview(
    String url, {
    String? localFilePath,
    String? fileName,
    String? messageId,
    String? caption,
    String? senderName,
    String? timestampLabel,
  }) {
    final isDarkTheme = Theme.of(context).brightness == Brightness.dark;
    final gallery = _buildMediaGalleryItems(isDarkTheme);
    final targetIndex = messageId != null
        ? gallery.indexWhere((item) => item.id == messageId)
        : gallery.indexWhere((item) => item.url == url);

    if (gallery.isNotEmpty && targetIndex >= 0) {
      ChatMediaViewerScreen.open(
        context,
        items: gallery,
        initialIndex: targetIndex,
      );
      return;
    }

    ChatMediaViewerScreen.open(
      context,
      items: [
        ChatMediaItem(
          id: messageId ?? url,
          url: url,
          localFilePath: localFilePath,
          heroTag: messageId != null ? 'uni_media_$messageId' : 'uni_media_$url',
          fileName: fileName,
          caption: caption,
          senderName: senderName,
          timestampLabel: timestampLabel,
        ),
      ],
    );
  }

  void _startEditing(String messageId, String currentText) {
    setState(() {
      _pendingAttachment = null;
      _replyingToMessage = null;
      _editingMessageId = messageId;
      _controller.text = currentText;
      _controller.selection = TextSelection.collapsed(offset: currentText.length);
    });
    _focusNode.requestFocus();
  }

  void _cancelEditing() {
    setState(() {
      _editingMessageId = null;
      _controller.clear();
    });
  }

  void _startReply(Map<String, dynamic> data, String messageId) {
    HapticFeedback.lightImpact();
    setState(() {
      _editingMessageId = null;
      _replyingToMessage = UniChatService.buildReplyPayload(
        targetMessageId: messageId,
        targetData: data,
      );
    });
    _focusNode.requestFocus();
  }

  void _cancelReply() {
    setState(() {
      _replyingToMessage = null;
    });
  }

  Future<void> _unsendMessage(String messageId, Map<String, dynamic> data) async {
    if (!UniChatService.isOwnMessage(data, _currentUid)) {
      return;
    }

    try {
      await FirebaseFirestore.instance
          .collection('uni_chats')
          .doc(_effectiveUniversityId)
          .collection('messages')
          .doc(messageId)
          .delete();
      if (_editingMessageId == messageId) {
        _cancelEditing();
      }
      if (_replyingToMessage != null && _replyingToMessage!['id'] == messageId) {
        _cancelReply();
      }
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Message unsent',
          tone: UtopiaSnackBarTone.info,
        );
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Failed to unsend message',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  Future<void> _showReportSheet(String messageId) async {
    const reasons = [
      'Spam or scam',
      'Harassment or bullying',
      'Hate speech or discrimination',
      'Inappropriate or explicit content',
      'Misinformation or impersonation',
      'Other',
    ];

    String selectedReason = reasons.first;
    final detailsController = TextEditingController();
    bool submitting = false;

    final result = await showModalBottomSheet<UniChatReportResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  12,
                  20,
                  MediaQuery.of(sheetCtx).viewInsets.bottom + 20,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 38,
                          height: 4,
                          decoration: BoxDecoration(
                            color: cs.outlineVariant.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Icon(Icons.flag_outlined, color: cs.error, size: 22),
                          const SizedBox(width: 10),
                          Text(
                            'Report message',
                            style: GoogleFonts.inter(
                              color: cs.onSurface,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Messages that receive 5 or more reports are automatically hidden from Campus Chat.',
                        style: GoogleFonts.inter(
                          color: cs.onSurfaceVariant,
                          fontSize: 13,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: reasons.map((reason) {
                          final isSelected = selectedReason == reason;
                          return ChoiceChip(
                            label: Text(reason),
                            selected: isSelected,
                            onSelected: submitting
                                ? null
                                : (_) => setSheetState(() => selectedReason = reason),
                            selectedColor: cs.errorContainer,
                            labelStyle: GoogleFonts.inter(
                              color: isSelected
                                  ? cs.onErrorContainer
                                  : cs.onSurface,
                              fontSize: 13,
                              fontWeight:
                                  isSelected ? FontWeight.w600 : FontWeight.w500,
                            ),
                            side: BorderSide(
                              color: isSelected
                                  ? cs.error.withValues(alpha: 0.5)
                                  : cs.outlineVariant.withValues(alpha: 0.5),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: detailsController,
                        enabled: !submitting,
                        maxLines: 2,
                        maxLength: 200,
                        style: GoogleFonts.inter(color: cs.onSurface, fontSize: 14),
                        decoration: InputDecoration(
                          hintText: 'Additional context (optional)',
                          hintStyle: GoogleFonts.inter(
                            color: cs.onSurfaceVariant.withValues(alpha: 0.65),
                            fontSize: 13.5,
                          ),
                          filled: true,
                          fillColor: cs.surfaceContainerHigh,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide.none,
                          ),
                          contentPadding: const EdgeInsets.all(14),
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: submitting
                              ? null
                              : () async {
                                  setSheetState(() => submitting = true);
                                  try {
                                    final reportResult =
                                        await UniChatService().reportMessage(
                                      universityId: _effectiveUniversityId,
                                      messageId: messageId,
                                      reason: selectedReason,
                                      details: detailsController.text,
                                    );
                                    if (sheetCtx.mounted) {
                                      Navigator.pop(sheetCtx, reportResult);
                                    }
                                  } catch (e) {
                                    if (sheetCtx.mounted) {
                                      setSheetState(() => submitting = false);
                                      showUtopiaSnackBar(
                                        sheetCtx,
                                        message: e
                                            .toString()
                                            .replaceFirst('Bad state: ', ''),
                                        tone: UtopiaSnackBarTone.error,
                                      );
                                    }
                                  }
                                },
                          style: FilledButton.styleFrom(
                            backgroundColor: cs.error,
                            foregroundColor: cs.onError,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: submitting
                              ? M3ExpressiveShapeLoader(
                                  size: 18,
                                  showContainer: false,
                                  color: cs.onError,
                                )
                              : const Text('Submit report'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    detailsController.dispose();

    if (!mounted || result == null) return;
    if (result.alreadyReported) {
      showUtopiaSnackBar(
        context,
        message: 'You have already reported this message.',
        tone: UtopiaSnackBarTone.info,
      );
    } else if (result.hiddenNow) {
      showUtopiaSnackBar(
        context,
        message: 'Message reported and hidden (5+ reports reached).',
        tone: UtopiaSnackBarTone.success,
      );
    } else {
      showUtopiaSnackBar(
        context,
        message: 'Message reported. Thank you for keeping Campus Chat safe!',
        tone: UtopiaSnackBarTone.success,
      );
    }
  }

  void _showMessageOptions(String messageId, Map<String, dynamic> data, bool isMe) {
    final text = (data['text'] ?? '').toString();
    final caption = (data['caption'] ?? '').toString().trim();
    final mediaUrl = data['mediaUrl'] as String?;
    final mediaType = (data['mediaType'] ?? '').toString();
    final fileName = (data['fileName'] ?? 'Attachment').toString();
    final isMedia = mediaUrl != null && mediaUrl.isNotEmpty;
    final isFile = mediaType == 'file';
    final ownsMessage = isMe && UniChatService.isOwnMessage(data, _currentUid);
    final canUnsend = ownsMessage;
    final alreadyReported = UniChatService.hasUserReported(data, _currentUid);
    final copyableText = isMedia ? caption : text;

    final cs = Theme.of(context).colorScheme;
    showModalBottomSheet(
      context: context,
      backgroundColor: cs.surfaceContainer,
      elevation: 3,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4.5,
                    decoration: BoxDecoration(
                      color: cs.outlineVariant.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                ListTile(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  leading: Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.reply_rounded, color: cs.primary, size: 20),
                  ),
                  title: Text('Reply', style: GoogleFonts.inter(color: cs.onSurface, fontWeight: FontWeight.w600, fontSize: 15)),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _startReply(data, messageId);
                  },
                ),
                if (isMedia && isFile)
                  ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    leading: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.file_open_outlined, color: cs.primary, size: 20),
                    ),
                    title: Text('Open file', style: GoogleFonts.inter(color: cs.onSurface, fontWeight: FontWeight.w600, fontSize: 15)),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      _openFileAttachment(
                        messageId: messageId,
                        url: mediaUrl,
                        fileName: fileName,
                      );
                    },
                  )
                else if (isMedia)
                  ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    leading: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.fullscreen_rounded, color: cs.primary, size: 20),
                    ),
                    title: Text('View Full Size', style: GoogleFonts.inter(color: cs.onSurface, fontWeight: FontWeight.w600, fontSize: 15)),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      _openMediaPreview(
                        mediaUrl,
                        fileName: data['fileName'] as String?,
                        messageId: messageId,
                        caption: caption,
                      );
                    },
                  ),
                if (ownsMessage && !isMedia)
                  ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    leading: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.edit_rounded, color: cs.primary, size: 20),
                    ),
                    title: Text('Edit message', style: GoogleFonts.inter(color: cs.onSurface, fontWeight: FontWeight.w600, fontSize: 15)),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      _startEditing(messageId, text);
                    },
                  ),
                if (copyableText.isNotEmpty)
                  ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    leading: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: cs.onSurfaceVariant.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.copy_rounded, color: cs.onSurfaceVariant, size: 20),
                    ),
                    title: Text('Copy text', style: GoogleFonts.inter(color: cs.onSurface, fontSize: 15)),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      Clipboard.setData(ClipboardData(text: copyableText));
                      showUtopiaSnackBar(
                        context,
                        message: 'Copied to clipboard',
                        tone: UtopiaSnackBarTone.info,
                      );
                    },
                  ),
                if (canUnsend)
                  ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    leading: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: cs.error.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.delete_outline_rounded, color: cs.error, size: 20),
                    ),
                    title: Text('Unsend message', style: GoogleFonts.inter(color: cs.error, fontWeight: FontWeight.w600, fontSize: 15)),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      _unsendMessage(messageId, data);
                    },
                  ),
                if (!ownsMessage)
                  ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    leading: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: (alreadyReported ? cs.onSurfaceVariant : cs.error).withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        alreadyReported ? Icons.flag_rounded : Icons.flag_outlined,
                        color: alreadyReported ? cs.onSurfaceVariant : cs.error,
                        size: 20,
                      ),
                    ),
                    title: Text(
                      alreadyReported ? 'Already reported' : 'Report message',
                      style: GoogleFonts.inter(
                        color: alreadyReported ? cs.onSurfaceVariant : cs.error,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      if (alreadyReported) {
                        showUtopiaSnackBar(
                          context,
                          message: 'You have already reported this message.',
                          tone: UtopiaSnackBarTone.info,
                        );
                      } else {
                        _showReportSheet(messageId);
                      }
                    },
                  ),
                if (_isSuperUser &&
                    !ownsMessage &&
                    (data['senderId'] ?? '').toString().isNotEmpty &&
                    data['senderId'] != 'luna_ai' &&
                    data['isLuna'] != true)
                  ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    leading: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: cs.error.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.speaker_notes_off_rounded, color: cs.error, size: 20),
                    ),
                    title: Text(
                      'Ban sender from Campus Chat',
                      style: GoogleFonts.inter(
                        color: cs.error,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      _showQuickCampusChatBanDialog(
                        targetUid: (data['senderId'] ?? '').toString(),
                        senderName: (data['senderName'] ?? 'Student').toString(),
                      );
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showQuickCampusChatBanDialog({
    required String targetUid,
    required String senderName,
  }) async {
    final cs = Theme.of(context).colorScheme;
    final reasonController = TextEditingController(text: 'Inappropriate chat behavior');
    DateTime? selectedUntil = DateTime.now().add(const Duration(days: 1));
    String selectedLabel = '24 Hours';

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          return AlertDialog(
            backgroundColor: cs.surfaceContainer,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            title: Text(
              'Ban $senderName from Chat',
              style: GoogleFonts.inter(color: cs.onSurface, fontWeight: FontWeight.w700),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final option in [
                      ('24 Hours', const Duration(hours: 24)),
                      ('7 Days', const Duration(days: 7)),
                      ('30 Days', const Duration(days: 30)),
                      ('Permanent', null),
                    ])
                      ChoiceChip(
                        label: Text(option.$1),
                        selected: selectedLabel == option.$1,
                        onSelected: (_) {
                          setDialogState(() {
                            selectedLabel = option.$1;
                            selectedUntil = option.$2 == null
                                ? null
                                : DateTime.now().add(option.$2!);
                          });
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: reasonController,
                  style: GoogleFonts.inter(color: cs.onSurface, fontSize: 13.5),
                  decoration: InputDecoration(
                    labelText: 'Reason',
                    labelStyle: GoogleFonts.inter(color: cs.onSurfaceVariant),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx),
                child: Text('Cancel', style: TextStyle(color: cs.onSurfaceVariant)),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: cs.error,
                  foregroundColor: cs.onError,
                ),
                onPressed: () async {
                  Navigator.pop(dialogCtx);
                  try {
                    await ModerationService.instance.setCampusChatBan(
                      targetUid: targetUid,
                      banned: true,
                      bannedUntil: selectedUntil,
                      reason: reasonController.text.trim(),
                    );
                    if (mounted) {
                      showUtopiaSnackBar(
                        context,
                        message: '$senderName banned from Campus Chat ($selectedLabel)',
                        tone: UtopiaSnackBarTone.success,
                      );
                    }
                  } catch (e) {
                    if (mounted) {
                      showUtopiaSnackBar(
                        context,
                        message: 'Failed to ban user: $e',
                        tone: UtopiaSnackBarTone.error,
                      );
                    }
                  }
                },
                child: const Text('Ban User', style: TextStyle(color: Colors.white)),
              ),
            ],
          );
        },
      ),
    );
    reasonController.dispose();
  }

  @override
  void dispose() {
    NotificationService.setActiveChat(null);
    _moderationSub?.cancel();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _focusNode.dispose();
    _controller.dispose();
    _searchController.dispose();
    UniChatService().markAsSeen(_effectiveUniversityId);
    super.dispose();
  }

  void _showNotificationSettingsSheet() {
    HapticFeedback.lightImpact();
    final cs = Theme.of(context).colorScheme;

    showModalBottomSheet(
      context: context,
      backgroundColor: cs.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            Widget buildOptionTile({
              required String title,
              required String subtitle,
              required IconData icon,
              required String mode,
            }) {
              final isSelected = _utopiaChatNotifMode == mode;
              return InkWell(
                onTap: () {
                  _updateNotifMode(mode);
                  setSheetState(() {});
                  Navigator.pop(ctx);
                },
                borderRadius: BorderRadius.circular(18),
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? cs.primaryContainer.withValues(alpha: 0.55)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: isSelected
                          ? cs.primary.withValues(alpha: 0.45)
                          : Colors.transparent,
                      width: 1.2,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? cs.primaryContainer
                              : cs.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          icon,
                          color: isSelected
                              ? cs.onPrimaryContainer
                              : cs.onSurfaceVariant,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: GoogleFonts.inter(
                                fontSize: 15,
                                fontWeight: isSelected
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                color: isSelected ? cs.primary : cs.onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subtitle,
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (isSelected)
                        Icon(
                          Icons.check_circle_rounded,
                          color: cs.primary,
                          size: 20,
                        ),
                    ],
                  ),
                ),
              );
            }

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: cs.outlineVariant.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Icon(
                          Icons.notifications_active_outlined,
                          color: cs.primary,
                          size: 22,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'Campus Chat Alerts',
                          style: GoogleFonts.inter(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                            color: cs.onSurface,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Choose how you want to be alerted for your university chat.',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 16),
                    buildOptionTile(
                      title: 'All Messages',
                      subtitle: 'Get notified for every message posted in campus chat',
                      icon: Icons.notifications_active_rounded,
                      mode: 'all',
                    ),
                    buildOptionTile(
                      title: 'Replies to You',
                      subtitle: 'Only get notified when someone replies directly',
                      icon: Icons.reply_rounded,
                      mode: 'replies',
                    ),
                    buildOptionTile(
                      title: 'Muted / Off',
                      subtitle: 'Silent mode: No notifications from this chat',
                      icon: Icons.notifications_off_rounded,
                      mode: 'off',
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  String _formatTime(Timestamp? raw) {
    if (raw == null) return 'Sending...';
    final date = raw.toDate();
    final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
    final minute = date.minute.toString().padLeft(2, '0');
    final meridiem = date.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $meridiem';
  }

  String _formatDateLabel(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(date.year, date.month, date.day);
    final diff = today.difference(target).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    if (date.year == now.year) {
      return '${months[date.month - 1]} ${date.day}';
    }
    return '${months[date.month - 1]} ${date.day}, ${date.year}';
  }

  bool _shouldShowDateSeparator(List<_UniMessageEntry> entries, int index) {
    final currentData = entries[index].data;
    final currentTs = currentData['timestamp'] as Timestamp?;
    if (currentTs == null) return false;

    if (index == entries.length - 1) return true;

    final nextData = entries[index + 1].data;
    final nextTs = nextData['timestamp'] as Timestamp?;
    if (nextTs == null) return false;

    final currentDate = currentTs.toDate();
    final nextDate = nextTs.toDate();
    return currentDate.year != nextDate.year ||
        currentDate.month != nextDate.month ||
        currentDate.day != nextDate.day;
  }

  bool _isSameGroup(
    List<_UniMessageEntry> entries,
    int aIndex,
    int bIndex,
  ) {
    if (aIndex < 0 ||
        bIndex < 0 ||
        aIndex >= entries.length ||
        bIndex >= entries.length) {
      return false;
    }
    final a = entries[aIndex].data;
    final b = entries[bIndex].data;
    if (_isAiMessage(a) != _isAiMessage(b)) return false;

    final anonA = UniChatService.isAnonymousMessage(a);
    final anonB = UniChatService.isAnonymousMessage(b);
    if (anonA != anonB) return false;

    final senderA = (a['senderId'] ?? '').toString();
    final senderB = (b['senderId'] ?? '').toString();
    if (senderA.isEmpty || senderA != senderB) return false;

    // Never group consecutive anonymous messages from other senders together so
    // viewers cannot infer that multiple anonymous messages share the same author.
    if (anonA && senderA != _currentUid) return false;

    final tsA = a['timestamp'] as Timestamp?;
    final tsB = b['timestamp'] as Timestamp?;
    if (tsA == null || tsB == null) return false;

    final dA = tsA.toDate();
    final dB = tsB.toDate();
    if (dA.year != dB.year || dA.month != dB.month || dA.day != dB.day) {
      return false;
    }
    return dA.difference(dB).abs() <= const Duration(minutes: 3);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDarkTheme = Theme.of(context).brightness == Brightness.dark;
    final canPop = Navigator.canPop(context);

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: cs.surfaceContainerLowest,
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        titleSpacing: (_searchActive || canPop) ? 4 : 20,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.5),
          child: Divider(
            height: 0.5,
            thickness: 0.5,
            color: cs.outlineVariant.withValues(alpha: 0.22),
          ),
        ),
        leading: _searchActive
            ? IconButton(
                icon: Icon(Icons.arrow_back_rounded, color: cs.onSurface),
                onPressed: () {
                  setState(() {
                    _searchActive = false;
                    _searchQuery = '';
                    _searchController.clear();
                  });
                },
              )
            : (canPop
                ? IconButton(
                    icon: Icon(Icons.arrow_back_rounded, color: cs.onSurface),
                    onPressed: () => Navigator.pop(context),
                  )
                : null),
        title: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: _searchActive
              ? Container(
                  key: const ValueKey('uni_chat_search'),
                  height: 40,
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: TextField(
                    controller: _searchController,
                    autofocus: true,
                    style: GoogleFonts.inter(color: cs.onSurface, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Search messages, links, or files...',
                      hintStyle: GoogleFonts.inter(
                        color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                        fontSize: 13.5,
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: cs.onSurfaceVariant,
                      ),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _searchQuery = '');
                              },
                              icon: Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: cs.onSurfaceVariant,
                              ),
                            )
                          : null,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      contentPadding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 12,
                      ),
                    ),
                    onChanged: (val) {
                      setState(() => _searchQuery = val.trim());
                    },
                  ),
                )
              : Column(
                  key: const ValueKey('uni_chat_title'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text.rich(
                      TextSpan(
                        text: 'campus chat',
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.5,
                        ),
                        children: [
                          TextSpan(
                            text: '.',
                            style: TextStyle(color: cs.primary),
                          ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      'University community',
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w400,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
        ),
        actions: [
          if (!_searchActive)
            IconButton(
              icon: Icon(
                Icons.search_rounded,
                color: cs.onSurfaceVariant,
                size: 21,
              ),
              tooltip: 'Search Messages',
              onPressed: () => setState(() => _searchActive = true),
            ),
          IconButton(
            icon: Icon(
              _utopiaChatNotifMode == 'all'
                  ? Icons.notifications_active_outlined
                  : (_utopiaChatNotifMode == 'replies'
                      ? Icons.notifications_none_rounded
                      : Icons.notifications_off_outlined),
              color: _utopiaChatNotifMode == 'off'
                  ? cs.onSurfaceVariant.withValues(alpha: 0.5)
                  : cs.primary,
              size: 21,
            ),
            tooltip: 'Notification Settings',
            onPressed: _showNotificationSettingsSheet,
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final metrics = ChatAdaptiveMetrics.fromConstraints(
            context,
            maxWidthOverride: constraints.maxWidth,
          );
          final isDesktop = metrics.isDesktop;

          Widget constrainToContent(Widget child) {
            if (!metrics.maxContentWidth.isFinite) return child;
            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: metrics.maxContentWidth),
                child: child,
              ),
            );
          }

          return Column(
            children: [
              // Chat message stream
              Expanded(
                child: Stack(
                  children: [
                    StreamBuilder<QuerySnapshot>(
                      stream: _messagesStream,
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.wifi_off_rounded, color: cs.error, size: 42),
                                  const SizedBox(height: 14),
                                  Text(
                                    'Couldn\'t load chat messages',
                                    style: GoogleFonts.inter(
                                      color: cs.onSurface,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    '${snapshot.error}'.replaceFirst('Exception: ', ''),
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.inter(
                                      color: cs.onSurfaceVariant,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  FilledButton.tonal(
                                    onPressed: () {
                                      setState(() => _initMessagesStream());
                                    },
                                    child: const Text('Retry'),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }

                        if (snapshot.connectionState == ConnectionState.waiting &&
                            !snapshot.hasData) {
                          return const Center(
                            child: M3ExpressiveShapeLoader(size: 64),
                          );
                        }
                        final allDocs = snapshot.data?.docs ?? [];
                        // Hide reported messages immediately once reports reach 5+ (never delete).
                        final visibleDocs = allDocs.where((doc) {
                          final map = doc.data() as Map<String, dynamic>? ?? const {};
                          return !UniChatService.isMessageHidden(map);
                        }).toList();
                        _latestVisibleDocs = visibleDocs;

                        final streamDocIds = allDocs.map((d) => d.id).toSet();
                        final visibleOptimistic = _searchQuery.isEmpty
                            ? _optimisticMessages
                                .where((m) => !streamDocIds.contains(m.id))
                                .toList()
                            : const <_OptimisticUniMessage>[];

                        if (visibleDocs.isEmpty && visibleOptimistic.isEmpty) {
                          return Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 64,
                                    height: 64,
                                    decoration: BoxDecoration(
                                      color: cs.surfaceContainer,
                                      shape: BoxShape.circle,
                                    ),
                                    child: Center(
                                      child: Icon(
                                        Icons.forum_outlined,
                                        color: cs.primary,
                                        size: 28,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    'Say hello to your campus',
                                    style: GoogleFonts.inter(
                                      color: cs.onSurface,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: -0.2,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'Send a message, photo, link, or file.',
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.inter(
                                      color: cs.onSurfaceVariant,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }

                        // Real-time unread synchronization, profile hydration & scroll badge trigger
                        if (visibleDocs.isNotEmpty) {
                          _trackVisibleViews(visibleDocs);
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) {
                              _ensureSenderProfilesLoaded(visibleDocs);
                            }
                          });
                          final topDoc = visibleDocs.first.data() as Map<String, dynamic>;
                          final topSenderId = topDoc['senderId'] as String?;
                          final topTs = topDoc['timestamp'] as Timestamp?;

                          if (_lastSeenTopDocId != visibleDocs.first.id &&
                              topSenderId != _currentUid &&
                              topTs != null) {
                            _lastSeenTopDocId = visibleDocs.first.id;
                            if (_showScrollDown) {
                              if (!_hasNewMessagesWhileScrolled) {
                                WidgetsBinding.instance.addPostFrameCallback((_) {
                                  if (mounted) {
                                    setState(() => _hasNewMessagesWhileScrolled = true);
                                  }
                                });
                              }
                            } else {
                              UniChatService().markAsSeen(_effectiveUniversityId);
                            }
                          }
                        }

                        // Search filtering
                        final docs = _searchQuery.isEmpty
                            ? visibleDocs
                            : visibleDocs.where((d) {
                                final map = d.data() as Map<String, dynamic>;
                                final t = (map['text'] ?? '').toString().toLowerCase();
                                final c = (map['caption'] ?? '').toString().toLowerCase();
                                final s = (map['senderName'] ?? '').toString().toLowerCase();
                                final f = (map['fileName'] ?? '').toString().toLowerCase();
                                final q = _searchQuery.toLowerCase();
                                return t.contains(q) ||
                                    c.contains(q) ||
                                    s.contains(q) ||
                                    f.contains(q);
                              }).toList();

                        if (docs.isEmpty && _searchQuery.isNotEmpty) {
                          return Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.search_off_rounded,
                                  size: 40,
                                  color: cs.onSurfaceVariant,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'No messages found for "$_searchQuery"',
                                  style: GoogleFonts.inter(
                                    color: cs.onSurfaceVariant,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }

                        final entries = <_UniMessageEntry>[
                          for (final opt in visibleOptimistic)
                            _UniMessageEntry(
                              id: opt.id,
                              data: opt.toMessageData(),
                              hasPendingWrites: true,
                              optimistic: opt,
                            ),
                          for (final doc in docs)
                            _UniMessageEntry(
                              id: doc.id,
                              data: doc.data() as Map<String, dynamic>,
                              hasPendingWrites: doc.metadata.hasPendingWrites,
                            ),
                        ];

                        return ListView.builder(
                          reverse: true,
                          controller: _scrollController,
                          padding: EdgeInsets.symmetric(
                            horizontal: metrics.horizontalPadding,
                            vertical: 12,
                          ),
                          itemCount: entries.length,
                          itemBuilder: (context, index) {
                            final entry = entries[index];
                            final data = entry.data;
                            final messageId = entry.id;
                            final isMe = UniChatService.isOwnMessage(data, _currentUid);
                            final ts = data['timestamp'] as Timestamp?;
                            final showDateSep = _shouldShowDateSeparator(entries, index);
                            // List is reversed: index+1 is older (above), index-1 is newer (below).
                            final isGroupedAbove = _isSameGroup(entries, index, index + 1);
                            final isGroupedBelow = _isSameGroup(entries, index, index - 1);
                            final bubble = _buildMessageBubble(
                              data,
                              messageId,
                              isMe,
                              ts,
                              isDarkTheme,
                              metrics: metrics,
                              isGroupedAbove: isGroupedAbove,
                              isGroupedBelow: isGroupedBelow,
                              hasPendingWrites: entry.hasPendingWrites,
                              optimistic: entry.optimistic,
                            );

                            final msgColumn = Column(
                              key: ValueKey(messageId),
                              children: [
                                // Date separator (minimal tonal pill)
                                if (showDateSep && ts != null)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 14),
                                    child: Center(
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: cs.surfaceContainerLow,
                                          borderRadius: BorderRadius.circular(99),
                                        ),
                                        child: Text(
                                          _formatDateLabel(ts.toDate()),
                                          style: GoogleFonts.inter(
                                            color: cs.onSurfaceVariant,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),

                                Align(
                                  alignment: isMe
                                      ? Alignment.centerRight
                                      : Alignment.centerLeft,
                                  child: entry.optimistic != null
                                      ? bubble
                                      : _SwipeToReplyBubble(
                                          onReply: () => _startReply(data, messageId),
                                          child: GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onTap: () {
                                              HapticFeedback.selectionClick();
                                              setState(() {
                                                if (_touchedMessageIds.contains(messageId)) {
                                                  _touchedMessageIds.remove(messageId);
                                                } else {
                                                  _touchedMessageIds.add(messageId);
                                                }
                                              });
                                            },
                                            onLongPress: () =>
                                                _showMessageOptions(messageId, data, isMe),
                                            child: bubble,
                                          ),
                                        ),
                                ),
                              ],
                            );

                            return constrainToContent(msgColumn);
                          },
                        );
                      },
                    ),

                    // Floating Scroll-to-Bottom / New Messages Pill
                    Positioned(
                      bottom: 14,
                      right: metrics.horizontalPadding,
                      child: AnimatedSlide(
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        offset: _showScrollDown ? Offset.zero : const Offset(0, 1.6),
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 180),
                          opacity: _showScrollDown ? 1.0 : 0.0,
                          child: IgnorePointer(
                            ignoring: !_showScrollDown,
                            child: Material(
                              color: _hasNewMessagesWhileScrolled
                                  ? cs.primary
                                  : cs.surfaceContainerHigh,
                              elevation: 2,
                              shadowColor: Colors.black.withValues(alpha: 0.25),
                              borderRadius: BorderRadius.circular(99),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: _scrollToBottom,
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  padding: EdgeInsets.symmetric(
                                    horizontal:
                                        _hasNewMessagesWhileScrolled ? 14 : 10,
                                    vertical: 10,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (_hasNewMessagesWhileScrolled) ...[
                                        Text(
                                          'New messages',
                                          style: GoogleFonts.inter(
                                            color: cs.onPrimary,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                      ],
                                      Icon(
                                        Icons.keyboard_arrow_down_rounded,
                                        color: _hasNewMessagesWhileScrolled
                                            ? cs.onPrimary
                                            : cs.onSurface,
                                        size: 20,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Replying Preview Bar
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: _replyingToMessage != null
                    ? Container(
                        width: double.infinity,
                        padding: EdgeInsets.symmetric(
                          horizontal: metrics.horizontalPadding,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerLow,
                          border: Border(
                            top: BorderSide(
                              color: cs.outlineVariant.withValues(alpha: 0.2),
                              width: 0.5,
                            ),
                          ),
                        ),
                        child: constrainToContent(
                          Row(
                            children: [
                              Container(
                                width: 3,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: cs.primary,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _replyingToMessage!['isAnonymous'] == true
                                          ? 'Replying to ${UniChatService.anonymousDisplayName}'
                                          : 'Replying to ${UtopiaApp.sanitizeDisplayName((_replyingToMessage!['senderName'] ?? 'Student').toString())}',
                                      style: GoogleFonts.inter(
                                        color: cs.primary,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      _replyPreviewText(_replyingToMessage!),
                                      style: GoogleFonts.inter(
                                        color: cs.onSurfaceVariant,
                                        fontSize: 12.5,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                              if (_replyingToMessage!['mediaUrl'] != null &&
                                  _replyingToMessage!['mediaType'] != 'file') ...[
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: SizedBox(
                                    width: 34,
                                    height: 34,
                                    child: CachedNetworkImage(
                                      imageUrl: _replyingToMessage!['mediaUrl'],
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              IconButton(
                                onPressed: _cancelReply,
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: cs.onSurfaceVariant,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),

              // Pending Image / File Attachment Preview Bar
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: _pendingAttachment != null
                    ? Container(
                        width: double.infinity,
                        padding: EdgeInsets.fromLTRB(
                          metrics.horizontalPadding,
                          10,
                          metrics.horizontalPadding,
                          8,
                        ),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerLow,
                          border: Border(
                            top: BorderSide(
                              color: cs.outlineVariant.withValues(alpha: 0.2),
                              width: 0.5,
                            ),
                          ),
                        ),
                        child: constrainToContent(
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  if (_pendingAttachment!.mediaType == 'image')
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: SizedBox(
                                        width: 48,
                                        height: 48,
                                        child: Image.file(
                                          _pendingAttachment!.file,
                                          fit: BoxFit.cover,
                                        ),
                                      ),
                                    )
                                  else
                                    Container(
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(
                                        color: cs.primaryContainer,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Icon(
                                        _fileIconForName(_pendingAttachment!.fileName),
                                        color: cs.onPrimaryContainer,
                                        size: 22,
                                      ),
                                    ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _pendingAttachment!.fileName,
                                          style: GoogleFonts.inter(
                                            color: cs.onSurface,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${_formatFileSize(_pendingAttachment!.sizeBytes)} • Ready to send',
                                          style: GoogleFonts.inter(
                                            color: cs.onSurfaceVariant,
                                            fontSize: 11.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    onPressed: _sending ? null : _clearPendingAttachment,
                                    icon: Icon(
                                      Icons.close_rounded,
                                      size: 18,
                                      color: cs.onSurfaceVariant,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ],
                              ),
                              if (_sending) ...[
                                const SizedBox(height: 8),
                                Center(
                                  child: M3ExpressiveShapeLoader(
                                    size: 18,
                                    showContainer: false,
                                    color: cs.primary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),

              // Editing Preview Bar
              AnimatedSize(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                child: _editingMessageId != null
                    ? Container(
                        width: double.infinity,
                        padding: EdgeInsets.symmetric(
                          horizontal: metrics.horizontalPadding,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerLow,
                          border: Border(
                            top: BorderSide(
                              color: cs.outlineVariant.withValues(alpha: 0.2),
                              width: 0.5,
                            ),
                          ),
                        ),
                        child: constrainToContent(
                          Row(
                            children: [
                              Icon(Icons.edit_rounded, size: 16, color: cs.primary),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Editing message',
                                  style: GoogleFonts.inter(
                                    color: cs.primary,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              IconButton(
                                onPressed: _cancelEditing,
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: cs.onSurfaceVariant,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),

              // Anonymous Mode Banner
              AnimatedSize(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                child: (!_moderationState.isCampusChatRestricted &&
                        _isAnonymous &&
                        _editingMessageId == null)
                    ? Container(
                        width: double.infinity,
                        padding: EdgeInsets.symmetric(
                          horizontal: metrics.horizontalPadding,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: cs.tertiaryContainer.withValues(alpha: 0.42),
                          border: Border(
                            top: BorderSide(
                              color: cs.tertiary.withValues(alpha: 0.2),
                              width: 0.5,
                            ),
                          ),
                        ),
                        child: constrainToContent(
                          Row(
                            children: [
                              Icon(
                                Icons.visibility_off_rounded,
                                size: 15,
                                color: cs.tertiary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Anonymous mode • Name & photo hidden',
                                  style: GoogleFonts.inter(
                                    color: cs.onSurface,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              GestureDetector(
                                onTap: _sending
                                    ? null
                                    : () {
                                        HapticFeedback.selectionClick();
                                        setState(() => _isAnonymous = false);
                                      },
                                child: Text(
                                  'Turn off',
                                  style: GoogleFonts.inter(
                                    color: cs.tertiary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),

              // Composer Bar (or Restricted Banner if banned from Campus Chat)
              if (_moderationState.isCampusChatRestricted)
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: cs.errorContainer.withValues(alpha: 0.35),
                    border: Border(
                      top: BorderSide(
                        color: cs.error.withValues(alpha: 0.35),
                        width: 0.8,
                      ),
                    ),
                  ),
                  padding: EdgeInsets.fromLTRB(
                    metrics.horizontalPadding,
                    12,
                    metrics.horizontalPadding,
                    MediaQuery.paddingOf(context).bottom + 12,
                  ),
                  child: constrainToContent(
                    Row(
                      children: [
                        Icon(
                          Icons.speaker_notes_off_rounded,
                          color: cs.error,
                          size: 20,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _moderationState.campusChatBannedUntil != null
                                    ? 'Campus Chat restricted (${ModerationService.formatExpiry(_moderationState.campusChatBannedUntil)})'
                                    : 'You are banned from posting in Campus Chat',
                                style: GoogleFonts.inter(
                                  color: cs.onSurface,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (_moderationState.campusChatBanReason.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    'Reason: ${_moderationState.campusChatBanReason}',
                                    style: GoogleFonts.inter(
                                      color: cs.onSurfaceVariant,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                Container(
                  color: cs.surfaceContainerLowest,
                  padding: EdgeInsets.fromLTRB(
                    metrics.horizontalPadding,
                    8,
                    metrics.horizontalPadding,
                    MediaQuery.paddingOf(context).bottom + 10,
                  ),
                  child: constrainToContent(
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            decoration: BoxDecoration(
                              color: (_isAnonymous && _editingMessageId == null)
                                  ? cs.tertiaryContainer.withValues(alpha: 0.42)
                                  : cs.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(26),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                IconButton(
                                  onPressed: _sending ? null : _showAttachmentSheet,
                                  tooltip: 'Attach photo or file',
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    Icons.add_rounded,
                                    color: cs.onSurfaceVariant,
                                    size: 22,
                                  ),
                                ),
                                Expanded(
                                  child: Focus(
                                    canRequestFocus: false,
                                    skipTraversal: true,
                                    onKeyEvent: (node, event) {
                                      if (isDesktop &&
                                          event is KeyDownEvent &&
                                          event.logicalKey ==
                                              LogicalKeyboardKey.enter &&
                                          !HardwareKeyboard.instance.isShiftPressed &&
                                          !HardwareKeyboard.instance.isControlPressed &&
                                          !HardwareKeyboard.instance.isAltPressed) {
                                        _send();
                                        return KeyEventResult.handled;
                                      }
                                      return KeyEventResult.ignored;
                                    },
                                    child: TextField(
                                      controller: _controller,
                                      focusNode: _focusNode,
                                      minLines: 1,
                                      maxLines: 5,
                                      style: GoogleFonts.inter(
                                        color: cs.onSurface,
                                        fontSize: 15,
                                        height: 1.35,
                                      ),
                                      decoration: InputDecoration(
                                        hintText: _editingMessageId != null
                                            ? 'Edit message...'
                                            : (_pendingAttachment != null
                                                ? 'Add a caption...'
                                                : (_isAnonymous
                                                    ? 'Message anonymously...'
                                                    : (isDesktop
                                                        ? 'Message campus (Enter to send)'
                                                        : 'Message campus...'))),
                                        hintStyle: GoogleFonts.inter(
                                          color: cs.onSurfaceVariant
                                              .withValues(alpha: 0.65),
                                          fontSize: 14.5,
                                        ),
                                        filled: false,
                                        isDense: true,
                                        contentPadding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 10,
                                        ),
                                        border: InputBorder.none,
                                        enabledBorder: InputBorder.none,
                                        focusedBorder: InputBorder.none,
                                        disabledBorder: InputBorder.none,
                                      ),
                                      onSubmitted: (_) => _send(),
                                    ),
                                  ),
                                ),
                                if (_editingMessageId == null &&
                                    _pendingAttachment == null)
                                  IconButton(
                                    onPressed:
                                        _sending ? null : _openMediaPicker,
                                    tooltip: 'GIFs & Stickers',
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(
                                      Icons.gif_box_outlined,
                                      color: cs.onSurfaceVariant,
                                      size: 21,
                                    ),
                                  ),
                                if (_editingMessageId == null)
                                  Tooltip(
                                    message: _isAnonymous
                                        ? 'Anonymous mode on (tap to disable)'
                                        : 'Send anonymously',
                                    child: IconButton(
                                      onPressed: _sending
                                          ? null
                                          : () {
                                              HapticFeedback.selectionClick();
                                              setState(
                                                () => _isAnonymous = !_isAnonymous,
                                              );
                                            },
                                      visualDensity: VisualDensity.compact,
                                      style: _isAnonymous
                                          ? IconButton.styleFrom(
                                              backgroundColor: cs.tertiary,
                                              foregroundColor: cs.onTertiary,
                                            )
                                          : null,
                                      icon: Icon(
                                        _isAnonymous
                                            ? Icons.visibility_off_rounded
                                            : Icons.visibility_off_outlined,
                                        color: _isAnonymous
                                            ? cs.onTertiary
                                            : cs.onSurfaceVariant,
                                        size: 19,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _controller,
                          builder: (context, value, _) {
                            final canSend = value.text.trim().isNotEmpty ||
                                _pendingAttachment != null;
                            final activeBg =
                                (_isAnonymous && _editingMessageId == null)
                                    ? cs.tertiary
                                    : cs.primary;
                            final activeFg =
                                (_isAnonymous && _editingMessageId == null)
                                    ? cs.onTertiary
                                    : cs.onPrimary;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 2),
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  onTap: canSend || _sending ? _send : null,
                                  customBorder: const CircleBorder(),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 180),
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      color: canSend || _sending
                                          ? activeBg
                                          : cs.surfaceContainerHigh,
                                      shape: BoxShape.circle,
                                    ),
                                    child: Center(
                                      child: _sending
                                          ? M3ExpressiveShapeLoader(
                                              size: 18,
                                              showContainer: false,
                                              color: activeFg,
                                            )
                                          : Icon(
                                              _editingMessageId != null
                                                  ? Icons.check_rounded
                                                  : Icons.arrow_upward_rounded,
                                              color: canSend
                                                  ? activeFg
                                                  : cs.onSurfaceVariant
                                                      .withValues(alpha: 0.6),
                                              size: 20,
                                            ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  IconData _fileIconForName(String name) {
    final ext = name.split('.').last.toLowerCase();
    switch (ext) {
      case 'pdf':
        return Icons.picture_as_pdf_rounded;
      case 'doc':
      case 'docx':
        return Icons.description_rounded;
      case 'xls':
      case 'xlsx':
      case 'csv':
        return Icons.table_chart_rounded;
      case 'ppt':
      case 'pptx':
        return Icons.slideshow_rounded;
      case 'zip':
      case 'rar':
      case '7z':
        return Icons.folder_zip_rounded;
      case 'txt':
      case 'md':
        return Icons.article_rounded;
      default:
        return Icons.insert_drive_file_rounded;
    }
  }

  String _replyPreviewText(Map<String, dynamic> replyData) {
    final mediaUrl = replyData['mediaUrl'] as String?;
    final mediaType = (replyData['mediaType'] ?? '').toString();
    if (mediaUrl != null && mediaUrl.isNotEmpty) {
      if (mediaType == 'sticker') return '🎨 Sticker';
      if (mediaType == 'gif') return '👾 GIF';
      if (mediaType == 'image') return '📷 Photo';
      if (mediaType == 'file') {
        final name = (replyData['fileName'] ?? 'File').toString();
        return '📎 $name';
      }
    }
    return (replyData['text'] ?? '').toString();
  }

  Widget _buildFailedSendBar(_OptimisticUniMessage optimistic) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 4, right: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: () => _retryOptimistic(optimistic),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.refresh_rounded, size: 13, color: cs.error),
                const SizedBox(width: 3),
                Text(
                  'Failed • Retry',
                  style: GoogleFonts.inter(
                    color: cs.error,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          GestureDetector(
            onTap: () => _removeOptimistic(optimistic.id),
            child: Text(
              'Remove',
              style: GoogleFonts.inter(
                color: cs.onSurfaceVariant,
                fontSize: 11,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Builds the message bubble:
  /// - Frameless jumbo emoji if message is only emojis
  /// - Frameless sticker if mediaType == 'sticker'
  /// - Frameless GIF if mediaType == 'gif'
  /// - Image card if mediaType == 'image'
  /// - File attachment card if mediaType == 'file'
  /// - M3 tonal bubble for text
  Widget _buildMessageBubble(
    Map<String, dynamic> data,
    String messageId,
    bool isMe,
    Timestamp? ts,
    bool isDarkTheme, {
    required ChatAdaptiveMetrics metrics,
    bool isGroupedAbove = false,
    bool isGroupedBelow = false,
    bool hasPendingWrites = false,
    _OptimisticUniMessage? optimistic,
  }) {
    final rawText = (data['text'] ?? '').toString();
    final caption = (data['caption'] ?? '').toString().trim();
    final mediaUrl = data['mediaUrl'] as String?;
    final mediaType = data['mediaType'] as String?;
    final isSticker = mediaType == 'sticker';
    final isImage = mediaType == 'image';
    final isFile = mediaType == 'file';
    final isGif = mediaType == 'gif' ||
        (mediaUrl != null && mediaUrl.contains('.gif') && !isSticker && !isImage && !isFile);
    final isOnlyEmojiMsg = mediaUrl == null && _isOnlyEmoji(rawText);
    final isTouched = _touchedMessageIds.contains(messageId);
    final viewCount = _getViewCount(data);
    final isAnonymousMsg = UniChatService.isAnonymousMessage(data);
    final showSenderIdentity = !isMe && !isGroupedAbove;
    final bottomGap = isGroupedBelow ? 3.0 : 10.0;

    // Flat M3-tonal sent/received bubbles
    final cs = Theme.of(context).colorScheme;
    final sentBubbleColor = cs.primaryContainer;
    final sentTextColor = cs.onPrimaryContainer;
    final sentSubColor = cs.onPrimaryContainer.withValues(alpha: 0.72);
    final groupedRadius = groupedChatBubbleRadius(
      isMe: isMe,
      isGroupedAbove: isGroupedAbove,
      isGroupedBelow: isGroupedBelow,
    );
    final senderInfo = _resolveSenderInfo(data, isDarkTheme);
    final senderLabel = isMe ? 'You' : senderInfo.displayName;
    final timeLabel = ts != null ? _formatTime(ts) : null;

    Widget buildViewCountWidget({bool compact = false}) {
      return AnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        child: isTouched
            ? Padding(
                padding: EdgeInsets.only(
                  top: compact ? 2 : 4,
                  bottom: compact ? 1 : 2,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.visibility_outlined,
                      size: 12,
                      color: isMe ? sentSubColor : cs.primary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '$viewCount ${viewCount == 1 ? 'view' : 'views'}',
                      style: GoogleFonts.inter(
                        color: isMe ? sentTextColor : cs.onSurfaceVariant,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              )
            : const SizedBox.shrink(),
      );
    }

    Widget buildPendingStatusIcon({required Color color, double size = 12.5}) {
      if (!isMe) return const SizedBox.shrink();
      if (optimistic?.errorMessage != null) {
        return Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Icon(
            Icons.error_outline_rounded,
            size: size,
            color: color == Colors.white ? const Color(0xFFFCA5A5) : cs.error,
          ),
        );
      }
      if (hasPendingWrites || optimistic != null) {
        return Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Icon(
            Icons.schedule_rounded,
            size: size,
            color: color,
          ),
        );
      }
      return const SizedBox.shrink();
    }

    Widget buildTimestampText({bool insideSentBubble = false, bool isEdited = false}) {
      final tsColor = insideSentBubble
          ? sentSubColor
          : cs.onSurfaceVariant.withValues(alpha: 0.72);
      final tsText = '${_formatTime(ts)}${isEdited ? ' • edited' : ''}';
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isMe && isAnonymousMsg) ...[
            Icon(
              Icons.visibility_off_rounded,
              size: 11,
              color: tsColor,
            ),
            const SizedBox(width: 4),
            Text(
              'Anonymous • $tsText',
              style: GoogleFonts.inter(
                color: tsColor,
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ] else
            Text(
              tsText,
              style: GoogleFonts.inter(
                color: tsColor,
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          buildPendingStatusIcon(color: tsColor, size: 12.5),
        ],
      );
    }

    Widget buildMediaOverlayBadge() {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isMe && isAnonymousMsg) ...[
            const Icon(
              Icons.visibility_off_rounded,
              size: 10.5,
              color: Colors.white,
            ),
            const SizedBox(width: 3),
          ],
          Text(
            _formatTime(ts),
            style: GoogleFonts.inter(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          buildPendingStatusIcon(
            color: Colors.white.withValues(alpha: 0.9),
            size: 12,
          ),
        ],
      );
    }

    // ── 0. Academic Resource Share Card ──
    if (data['type'] == 'academic_resource' && data['academicResource'] != null) {
      final ar = data['academicResource'] as Map<String, dynamic>;
      return _wrapWithIncomingAvatar(
        data: data,
        isMe: isMe,
        isGroupedAbove: isGroupedAbove,
        bottomGap: bottomGap,
        isDarkTheme: isDarkTheme,
        maxWidth: metrics.maxBubbleWidth,
        child: Column(
          crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (showSenderIdentity)
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 4),
                child: _buildSenderNameRow(data, isDarkTheme),
              ),
            if (data['replyTo'] != null)
              _buildReplyPreviewSnippet(data['replyTo'], isMe, isDarkTheme),
            GestureDetector(
              onLongPress: () => _showMessageOptions(messageId, data, isMe),
              onTap: () async {
                final rid = (ar['resourceId'] ?? '').toString();
                if (rid.isEmpty) return;
                try {
                  final res =
                      await AcademicsService.instance.getResourceById(rid);
                  if (!mounted) return;
                  if (res == null) {
                    showUtopiaSnackBar(
                      context,
                      message: 'This resource is no longer available.',
                      tone: UtopiaSnackBarTone.info,
                    );
                    return;
                  }
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => AcademicResourceDetailScreen(
                        resource: res,
                        isOfflineMode: false,
                      ),
                    ),
                  );
                } catch (e) {
                  if (mounted) {
                    showUtopiaSnackBar(
                      context,
                      message: 'Could not open resource: $e',
                      tone: UtopiaSnackBarTone.error,
                    );
                  }
                }
              },
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isMe
                      ? cs.primaryContainer.withValues(alpha: 0.45)
                      : cs.surfaceContainer,
                  borderRadius: groupedRadius,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: cs.primary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(Icons.menu_book_rounded, color: cs.primary, size: 17),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                (ar['title'] ?? 'Academic Resource').toString(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  color: cs.onSurface,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.2,
                                ),
                              ),
                              Text(
                                [
                                  if (ar['semester'] != null) 'Sem ${ar['semester']}',
                                  if ((ar['branch'] ?? '').toString().isNotEmpty) ar['branch'].toString(),
                                  if ((ar['subject'] ?? '').toString().isNotEmpty) ar['subject'].toString(),
                                ].join(' • '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  color: cs.primary,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.arrow_forward_ios_rounded, size: 13, color: cs.onSurfaceVariant),
                      ],
                    ),
                    if ((ar['uploaderName'] ?? '').toString().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        'by ${ar['uploaderName']}',
                        style: GoogleFonts.inter(
                          color: cs.onSurfaceVariant,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            buildViewCountWidget(compact: true),
          ],
        ),
      );
    }

    // ── 1. Pure Emoji Message (Jumbo Emojis with No Background / Border) ──
    if (isOnlyEmojiMsg) {
      final count = _countEmojiCharacters(rawText);
      final fontSize = count == 1 ? 52.0 : (count == 2 ? 40.0 : 34.0);

      return _wrapWithIncomingAvatar(
        data: data,
        isMe: isMe,
        isGroupedAbove: isGroupedAbove,
        bottomGap: bottomGap,
        isDarkTheme: isDarkTheme,
        child: Column(
          crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (showSenderIdentity)
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 2),
                child: _buildSenderNameRow(data, isDarkTheme),
              ),
            if (data['replyTo'] != null)
              _buildReplyPreviewSnippet(data['replyTo'], isMe, isDarkTheme),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Text(
                rawText,
                style: TextStyle(
                  fontSize: fontSize,
                  height: 1.15,
                ),
              ),
            ),
            buildViewCountWidget(compact: true),
            Padding(
              padding: const EdgeInsets.only(left: 4, right: 4, top: 1),
              child: buildTimestampText(isEdited: data['isEdited'] == true),
            ),
            if (optimistic?.errorMessage != null)
              _buildFailedSendBar(optimistic!),
          ],
        ),
      );
    }

    // ── 2. Plain Sticker (Frameless, Transparent, No Background) ──
    if (isSticker && mediaUrl != null) {
      return _wrapWithIncomingAvatar(
        data: data,
        isMe: isMe,
        isGroupedAbove: isGroupedAbove,
        bottomGap: bottomGap,
        isDarkTheme: isDarkTheme,
        child: Column(
          crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (showSenderIdentity)
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 3),
                child: _buildSenderNameRow(data, isDarkTheme),
              ),
            if (data['replyTo'] != null)
              _buildReplyPreviewSnippet(data['replyTo'], isMe, isDarkTheme),
            GestureDetector(
              onTap: () => _openMediaPreview(
                mediaUrl,
                messageId: messageId,
                senderName: senderLabel,
                timestampLabel: timeLabel,
              ),
              child: SizedBox(
                width: 140,
                height: 140,
                child: CachedNetworkImage(
                  imageUrl: mediaUrl,
                  fit: BoxFit.contain,
                  placeholder: (context, _) => Center(
                    child: M3ExpressiveShapeLoader(
                      size: 36,
                      showContainer: false,
                      color: cs.primary,
                    ),
                  ),
                  errorWidget: (context, _, error) =>
                      Icon(Icons.broken_image, color: cs.onSurfaceVariant),
                ),
              ),
            ),
            buildViewCountWidget(compact: true),
            Padding(
              padding: const EdgeInsets.only(left: 4, right: 4, top: 2),
              child: buildTimestampText(),
            ),
            if (optimistic?.errorMessage != null)
              _buildFailedSendBar(optimistic!),
          ],
        ),
      );
    }

    // ── 3. Plain GIF / Meme (Borderless Floating Media) ──
    if (isGif && mediaUrl != null) {
      return _wrapWithIncomingAvatar(
        data: data,
        isMe: isMe,
        isGroupedAbove: isGroupedAbove,
        bottomGap: bottomGap,
        isDarkTheme: isDarkTheme,
        maxWidth: metrics.maxMediaWidth,
        child: Column(
          crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (showSenderIdentity)
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 4),
                child: _buildSenderNameRow(data, isDarkTheme),
              ),
            if (data['replyTo'] != null)
              _buildReplyPreviewSnippet(data['replyTo'], isMe, isDarkTheme),
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => _openMediaPreview(
                  mediaUrl,
                  messageId: messageId,
                  senderName: senderLabel,
                  timestampLabel: timeLabel,
                ),
                child: Hero(
                  tag: 'uni_media_$messageId',
                  child: ClipRRect(
                    borderRadius: groupedRadius,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: metrics.maxMediaWidth,
                        maxHeight: metrics.maxMediaHeight,
                      ),
                      child: Stack(
                        children: [
                          CachedNetworkImage(
                            imageUrl: mediaUrl,
                            fit: BoxFit.cover,
                            placeholder: (context, _) => Container(
                              height: 150,
                              width: 210,
                              color: cs.surfaceContainer,
                              child: Center(
                                child: M3ExpressiveShapeLoader(
                                  size: 36,
                                  showContainer: false,
                                  color: cs.primary,
                                ),
                              ),
                            ),
                            errorWidget: (context, _, error) =>
                                Icon(Icons.broken_image, color: cs.onSurfaceVariant),
                          ),
                          Positioned(
                            right: 8,
                            bottom: 7,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.46),
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: buildMediaOverlayBadge(),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            buildViewCountWidget(compact: true),
            if (optimistic?.errorMessage != null)
              _buildFailedSendBar(optimistic!),
          ],
        ),
      );
    }

    // ── 4. Borderless Shared Image Attachment ──
    final localImageFile =
        optimistic?.attachment?.mediaType == 'image'
            ? optimistic?.attachment?.file
            : _localMediaFiles[messageId];
    if (isImage && (mediaUrl != null || localImageFile != null)) {
      final fileName = data['fileName'] as String?;
      return _wrapWithIncomingAvatar(
        data: data,
        isMe: isMe,
        isGroupedAbove: isGroupedAbove,
        bottomGap: bottomGap,
        isDarkTheme: isDarkTheme,
        maxWidth: metrics.maxMediaWidth,
        child: Column(
          crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (showSenderIdentity)
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 4),
                child: _buildSenderNameRow(data, isDarkTheme),
              ),
            ChatBorderlessImageBubble(
              imageUrl: mediaUrl ?? '',
              localFile: localImageFile,
              heroTag: 'uni_media_$messageId',
              isMe: isMe,
              bubbleRadius: groupedRadius,
              maxWidth: metrics.maxMediaWidth,
              maxHeight: metrics.maxMediaHeight,
              caption: caption,
              isDarkTheme: isDarkTheme,
              isUploading: optimistic?.isUploading == true,
              uploadProgress: optimistic?.progress,
              uploadError: optimistic?.errorMessage,
              onRetryUpload:
                  optimistic != null ? () => _retryOptimistic(optimistic) : null,
              onRemoveUpload:
                  optimistic != null ? () => _removeOptimistic(optimistic.id) : null,
              replySnippet: data['replyTo'] != null
                  ? _buildReplyPreviewSnippet(data['replyTo'], isMe, isDarkTheme)
                  : null,
              overlayBadge: buildMediaOverlayBadge(),
              inlineFooter: buildTimestampText(insideSentBubble: isMe),
              onTap: () {
                if (optimistic?.errorMessage != null) {
                  _retryOptimistic(optimistic!);
                  return;
                }
                _openMediaPreview(
                  mediaUrl ?? '',
                  localFilePath: localImageFile?.path,
                  fileName: fileName,
                  messageId: messageId,
                  caption: caption,
                  senderName: senderLabel,
                  timestampLabel: timeLabel,
                );
              },
            ),
            buildViewCountWidget(compact: true),
          ],
        ),
      );
    }

    // ── 5. Shared File Attachment ──
    if (isFile && (mediaUrl != null || optimistic?.attachment != null)) {
      final fileName = (data['fileName'] ?? 'Shared file').toString();
      final sizeLabel = (data['fileSizeLabel'] ?? '').toString();
      final ext = fileName.contains('.') ? fileName.split('.').last.toUpperCase() : 'FILE';
      final isUploadingFile = optimistic?.isUploading == true;
      final hasUploadError = optimistic?.errorMessage != null;
      final isDownloading = _downloadingFileIds.contains(messageId);
      final hasLinksInCaption =
          caption.isNotEmpty && LinkMetadataService.extractFirstUrl(caption) != null;

      return _wrapWithIncomingAvatar(
        data: data,
        isMe: isMe,
        isGroupedAbove: isGroupedAbove,
        bottomGap: bottomGap,
        isDarkTheme: isDarkTheme,
        maxWidth: metrics.maxBubbleWidth,
        child: Column(
          crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isMe ? sentBubbleColor : cs.surfaceContainer,
                borderRadius: groupedRadius,
              ),
              child: Column(
                crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  if (showSenderIdentity)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                      child: _buildSenderNameRow(data, isDarkTheme),
                    ),
                  if (data['replyTo'] != null)
                    _buildReplyPreviewSnippet(data['replyTo'], isMe, isDarkTheme),
                  Material(
                    color: isMe
                        ? (isDarkTheme
                            ? Colors.black.withValues(alpha: 0.16)
                            : Colors.white.withValues(alpha: 0.45))
                        : cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () {
                        if (hasUploadError && optimistic != null) {
                          _retryOptimistic(optimistic);
                          return;
                        }
                        if (mediaUrl != null && mediaUrl.isNotEmpty) {
                          _openFileAttachment(
                            messageId: messageId,
                            url: mediaUrl,
                            fileName: fileName,
                          );
                        }
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: (isMe ? sentTextColor : cs.primary).withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                _fileIconForName(fileName),
                                color: isMe ? sentTextColor : cs.primary,
                                size: 22,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    fileName,
                                    style: GoogleFonts.inter(
                                      color: isMe ? sentTextColor : cs.onSurface,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    sizeLabel.isNotEmpty ? '$ext • $sizeLabel' : ext,
                                    style: GoogleFonts.inter(
                                      color: isMe ? sentSubColor : cs.onSurfaceVariant,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            if (hasUploadError)
                              Icon(
                                Icons.refresh_rounded,
                                color: cs.error,
                                size: 20,
                              )
                            else if (isUploadingFile || isDownloading)
                              M3ExpressiveShapeLoader(
                                size: 18,
                                showContainer: false,
                                color: isMe ? sentTextColor : cs.primary,
                              )
                            else
                              Icon(
                                Icons.download_for_offline_outlined,
                                color: isMe ? sentSubColor : cs.onSurfaceVariant,
                                size: 20,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (caption.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 2),
                      child: ChatLinkedText(
                        text: caption,
                        style: GoogleFonts.inter(
                          color: isMe ? sentTextColor : cs.onSurface,
                          fontSize: 14.5,
                          height: 1.4,
                        ),
                        linkColor: isMe ? sentTextColor : cs.primary,
                      ),
                    ),
                    if (hasLinksInCaption)
                      ChatLinkPreviewCard(
                        text: caption,
                        isMe: isMe,
                        isDarkTheme: isDarkTheme,
                      ),
                  ],
                  buildViewCountWidget(),
                  const SizedBox(height: 4),
                  buildTimestampText(insideSentBubble: isMe),
                ],
              ),
            ),
            if (hasUploadError && optimistic != null)
              _buildFailedSendBar(optimistic),
          ],
        ),
      );
    }

    // ── 6. Standard Text Bubble (Rich Links + Preview + Grouped Tonal) ──
    final style = _getBubbleStyle(rawText);
    final hasLink = LinkMetadataService.extractFirstUrl(rawText) != null;

    return _wrapWithIncomingAvatar(
      data: data,
      isMe: isMe,
      isGroupedAbove: isGroupedAbove,
      bottomGap: bottomGap,
      isDarkTheme: isDarkTheme,
      maxWidth: metrics.maxBubbleWidth,
      child: Column(
        crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Container(
            padding: style.padding,
            decoration: BoxDecoration(
              color: isMe ? sentBubbleColor : cs.surfaceContainer,
              borderRadius: style.isStadium && !isGroupedAbove && !isGroupedBelow && !hasLink
                  ? BorderRadius.circular(24)
                  : groupedRadius,
            ),
            child: Column(
              crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                if (showSenderIdentity) ...[
                  _buildSenderNameRow(data, isDarkTheme),
                  const SizedBox(height: 3),
                ],
                if (data['replyTo'] != null)
                  _buildReplyPreviewSnippet(data['replyTo'], isMe, isDarkTheme),
                ChatLinkedText(
                  text: rawText,
                  style: GoogleFonts.inter(
                    color: isMe ? sentTextColor : cs.onSurface,
                    fontSize: hasLink ? 14.5 : style.fontSize,
                    fontWeight: hasLink ? FontWeight.w400 : style.fontWeight,
                    letterSpacing: hasLink ? -0.1 : style.letterSpacing,
                    height: hasLink ? 1.45 : style.lineHeight,
                  ),
                  linkColor: isMe ? sentTextColor : cs.primary,
                ),
                if (hasLink)
                  ChatLinkPreviewCard(
                    text: rawText,
                    isMe: isMe,
                    isDarkTheme: isDarkTheme,
                  ),
                buildViewCountWidget(),
                const SizedBox(height: 3),
                buildTimestampText(
                  insideSentBubble: isMe,
                  isEdited: data['isEdited'] == true,
                ),
              ],
            ),
          ),
          if (optimistic?.errorMessage != null)
            _buildFailedSendBar(optimistic!),
        ],
      ),
    );
  }

  Widget _wrapWithIncomingAvatar({
    required Map<String, dynamic> data,
    required bool isMe,
    required bool isGroupedAbove,
    required double bottomGap,
    required bool isDarkTheme,
    required Widget child,
    double? maxWidth,
  }) {
    final constrainedChild = maxWidth != null
        ? ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: child,
          )
        : child;

    if (isMe) {
      return Container(
        margin: EdgeInsets.only(bottom: bottomGap),
        child: constrainedChild,
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: bottomGap),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isGroupedAbove)
            const SizedBox(width: 32)
          else
            _buildSenderAvatar(data, isDarkTheme),
          const SizedBox(width: 8),
          Flexible(child: constrainedChild),
        ],
      ),
    );
  }

  ({
    String senderId,
    String displayName,
    String email,
    String? photoUrl,
    Map<String, dynamic>? userData,
    Color color,
    bool isAi,
    bool isAnonymous,
  }) _resolveSenderInfo(Map<String, dynamic> data, bool isDarkTheme) {
    final isAi = _isAiMessage(data);
    final isAnonymous = UniChatService.isAnonymousMessage(data);
    if (isAnonymous) {
      return (
        senderId: '',
        displayName: UniChatService.anonymousDisplayName,
        email: '',
        photoUrl: null,
        userData: null,
        color: Theme.of(context).colorScheme.tertiary,
        isAi: false,
        isAnonymous: true,
      );
    }
    final senderId = (data['senderId'] ?? '').toString().trim();
    final userData = senderId.isNotEmpty ? _userProfilesByUid[senderId] : null;
    final rawName = (userData?['displayName'] ?? data['senderName'] ?? 'Student').toString();
    final cleanName = isAi ? 'Luna AI' : UtopiaApp.sanitizeDisplayName(rawName);
    final displayName = cleanName.isNotEmpty ? cleanName : 'Student';
    final email = (userData?['email'] ?? data['senderEmail'] ?? '').toString();
    final rawPhoto = (userData?['photoUrl'] ?? data['senderPhotoUrl'] ?? '').toString().trim();
    final photoUrl = rawPhoto.isNotEmpty ? rawPhoto : null;
    final seed = senderId.isNotEmpty ? senderId : displayName;
    final color = _getSenderColor(seed, isDarkTheme);
    return (
      senderId: senderId,
      displayName: displayName,
      email: email,
      photoUrl: photoUrl,
      userData: userData,
      color: color,
      isAi: isAi,
      isAnonymous: false,
    );
  }

  void _openSenderProfile(Map<String, dynamic> data, bool isDarkTheme) {
    final info = _resolveSenderInfo(data, isDarkTheme);
    if (info.isAi || info.isAnonymous || info.senderId.isEmpty) return;
    HapticFeedback.selectionClick();
    Navigator.of(context).push(
      buildForwardRoute(
        UserProfileScreen(
          uid: info.senderId,
          displayName: info.displayName,
          email: info.email,
          photoUrl: info.photoUrl,
        ),
      ),
    );
  }

  Widget _buildSenderAvatar(Map<String, dynamic> data, bool isDarkTheme) {
    final cs = Theme.of(context).colorScheme;
    final info = _resolveSenderInfo(data, isDarkTheme);
    final initial = info.displayName.isNotEmpty ? info.displayName[0].toUpperCase() : 'S';

    if (info.isAnonymous) {
      return Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: cs.tertiaryContainer.withValues(alpha: 0.7),
          shape: BoxShape.circle,
        ),
        child: Icon(
          Icons.visibility_off_rounded,
          size: 16,
          color: cs.onTertiaryContainer,
        ),
      );
    }

    if (info.isAi) {
      return Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: cs.primaryContainer,
          shape: BoxShape.circle,
        ),
        child: Icon(
          Icons.auto_awesome_rounded,
          size: 16,
          color: cs.onPrimaryContainer,
        ),
      );
    }

    return GestureDetector(
      onTap: () => _openSenderProfile(data, isDarkTheme),
      behavior: HitTestBehavior.opaque,
      child: CircleAvatar(
        radius: 16,
        backgroundColor: info.color.withValues(alpha: isDarkTheme ? 0.18 : 0.14),
        backgroundImage: info.photoUrl != null
            ? CachedNetworkImageProvider(info.photoUrl!)
            : null,
        child: info.photoUrl == null
            ? Text(
                initial,
                style: GoogleFonts.inter(
                  color: info.color,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              )
            : null,
      ),
    );
  }

  Widget _buildSenderNameRow(Map<String, dynamic> data, bool isDarkTheme) {
    final cs = Theme.of(context).colorScheme;
    final info = _resolveSenderInfo(data, isDarkTheme);
    if (info.isAnonymous) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.visibility_off_rounded,
            size: 12,
            color: cs.tertiary,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              info.displayName,
              style: GoogleFonts.inter(
                color: cs.tertiary,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.1,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    }
    final badge = info.isAi
        ? const SizedBox.shrink()
        : RoleBadge.fromUserData(info.userData, size: 13);

    return GestureDetector(
      onTap: () => _openSenderProfile(data, isDarkTheme),
      behavior: HitTestBehavior.opaque,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              info.displayName,
              style: GoogleFonts.inter(
                color: info.isAi ? cs.primary : info.color,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.1,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (badge is! SizedBox) ...[
            const SizedBox(width: 4),
            badge,
          ],
        ],
      ),
    );
  }

  Widget _buildReplyPreviewSnippet(
    dynamic replyData,
    bool isMe,
    bool isDarkTheme,
  ) {
    if (replyData is! Map) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final sentTextColor = cs.onPrimaryContainer;
    final sentDimColor = cs.onPrimaryContainer.withValues(alpha: 0.72);

    final sender = replyData['isAnonymous'] == true
        ? UniChatService.anonymousDisplayName
        : UtopiaApp.sanitizeDisplayName(
            (replyData['senderName'] ?? 'Student').toString(),
          );
    final text = _replyPreviewText(Map<String, dynamic>.from(replyData));
    final mediaUrl = replyData['mediaUrl'] as String?;
    final mediaType = (replyData['mediaType'] ?? '').toString();
    final isFileReply = mediaType == 'file';

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isMe
            ? (isDarkTheme
                ? Colors.black.withValues(alpha: 0.16)
                : Colors.white.withValues(alpha: 0.45))
            : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
        border: Border(
          left: BorderSide(
            color: isMe ? sentTextColor : cs.primary,
            width: 3,
          ),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  sender,
                  style: GoogleFonts.inter(
                    color: isMe ? sentTextColor : cs.primary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  text,
                  style: GoogleFonts.inter(
                    color: isMe ? sentDimColor : cs.onSurfaceVariant,
                    fontSize: 12,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (mediaUrl != null && mediaUrl.isNotEmpty) ...[
            const SizedBox(width: 6),
            if (isFileReply)
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Icon(
                  _fileIconForName((replyData['fileName'] ?? 'file').toString()),
                  size: 16,
                  color: cs.primary,
                ),
              )
            else
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: CachedNetworkImage(
                    imageUrl: mediaUrl,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  _MessageStyleConfig _getBubbleStyle(String text) {
    final trimmed = text.trim();
    final words =
        trimmed.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final wordCount = words.length;
    final charCount = trimmed.length;

    if (wordCount <= 3 && charCount <= 14) {
      return _MessageStyleConfig(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
        lineHeight: 1.25,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        isStadium: true,
      );
    } else if (wordCount <= 8 && charCount <= 40) {
      return _MessageStyleConfig(
        fontSize: 15.5,
        fontWeight: FontWeight.w500,
        letterSpacing: -0.2,
        lineHeight: 1.35,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      );
    } else {
      return _MessageStyleConfig(
        fontSize: 14.5,
        fontWeight: FontWeight.w400,
        letterSpacing: -0.1,
        lineHeight: 1.45,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      );
    }
  }
}

class _MessageStyleConfig {
  final double fontSize;
  final FontWeight fontWeight;
  final double letterSpacing;
  final double lineHeight;
  final EdgeInsetsGeometry padding;
  final bool isStadium;

  _MessageStyleConfig({
    required this.fontSize,
    required this.fontWeight,
    required this.letterSpacing,
    required this.lineHeight,
    required this.padding,
    this.isStadium = false,
  });
}

class _SwipeToReplyBubble extends StatefulWidget {
  final Widget child;
  final VoidCallback onReply;

  const _SwipeToReplyBubble({
    required this.child,
    required this.onReply,
  });

  @override
  State<_SwipeToReplyBubble> createState() => _SwipeToReplyBubbleState();
}

class _SwipeToReplyBubbleState extends State<_SwipeToReplyBubble> {
  double _dragOffset = 0.0;
  bool _triggeredHaptic = false;

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    if (details.delta.dx > 0 || _dragOffset > 0) {
      setState(() {
        _dragOffset = (_dragOffset + details.delta.dx).clamp(0.0, 70.0);
        if (_dragOffset >= 45.0 && !_triggeredHaptic) {
          _triggeredHaptic = true;
          HapticFeedback.lightImpact();
        }
      });
    }
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    if (_dragOffset >= 45.0) {
      widget.onReply();
    }
    setState(() {
      _dragOffset = 0.0;
      _triggeredHaptic = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onHorizontalDragUpdate: _onHorizontalDragUpdate,
      onHorizontalDragEnd: _onHorizontalDragEnd,
      onHorizontalDragCancel: () {
        setState(() {
          _dragOffset = 0.0;
          _triggeredHaptic = false;
        });
      },
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          if (_dragOffset > 0)
            Positioned(
              left: 8,
              child: Opacity(
                opacity: (_dragOffset / 45.0).clamp(0.0, 1.0),
                child: Transform.scale(
                  scale: (_dragOffset / 45.0).clamp(0.5, 1.0),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.reply_rounded,
                      color: cs.primary,
                      size: 18,
                    ),
                  ),
                ),
              ),
            ),
          Transform.translate(
            offset: Offset(_dragOffset, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

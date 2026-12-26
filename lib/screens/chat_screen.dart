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
import 'package:url_launcher/url_launcher.dart';

import '../main.dart';
import '../screens/academic_resource_detail_screen.dart';
import '../services/academics_service.dart';
import '../services/chat_service.dart';
import '../services/file_cache_service.dart';
import '../services/file_upload_service.dart';
import '../services/link_metadata_service.dart';
import '../services/notification_service.dart';
import '../widgets/app_motion.dart';
import '../widgets/chat_media_picker.dart';
import '../widgets/chat_media_viewer.dart';
import '../widgets/chat_rich_content.dart';
import '../widgets/saved_files_sheets.dart';
import '../widgets/superuser_badge.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/utopia_snackbar.dart';
import 'note_viewer_screen.dart';
import 'user_profile_screen.dart';

class _PendingDmAttachment {
  final File file;
  final String fileName;
  final int sizeBytes;
  final String mediaType; // 'image' or 'file'

  const _PendingDmAttachment({
    required this.file,
    required this.fileName,
    required this.sizeBytes,
    required this.mediaType,
  });
}

class _OptimisticAttachmentSend {
  final String id;
  final _PendingDmAttachment attachment;
  final String caption;
  final Map<String, dynamic>? replyPayload;
  double progress = 0.02;
  String? errorMessage;

  _OptimisticAttachmentSend({
    required this.id,
    required this.attachment,
    required this.caption,
    required this.replyPayload,
  });
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.otherUserId,
    required this.displayName,
    required this.email,
    this.photoUrl,
    this.initialText,
    this.embedded = false,
  });

  final String otherUserId;
  final String displayName;
  final String email;
  final String? photoUrl;
  final String? initialText;
  final bool embedded;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final ChatService _chatService = ChatService();
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _composerFocusNode = FocusNode();
  final TextEditingController _searchController = TextEditingController();
  final ImagePicker _imagePicker = ImagePicker();

  late Stream<DocumentSnapshot<Map<String, dynamic>>> _chatStream;
  late Stream<DocumentSnapshot<Map<String, dynamic>>> _otherUserStream;
  late Stream<QuerySnapshot<Map<String, dynamic>>> _messagesStream;

  Timer? _typingDebounce;
  bool _sending = false;
  bool _typingActive = false;
  bool _markingRead = false;
  Map<String, dynamic>? _replyTo;
  String? _editingMessageId;
  _PendingDmAttachment? _pendingAttachment;
  final List<_OptimisticAttachmentSend> _pendingUploads = [];

  bool _showScrollDown = false;
  bool _hasNewMessagesWhileScrolled = false;
  String? _lastSeenTopDocId;
  final Set<String> _downloadingFileIds = {};
  final Map<String, GlobalKey> _messageKeys = {};
  String? _highlightedMessageId;
  Timer? _highlightTimer;

  // Search & reaction states
  bool _searchActive = false;
  String _searchQuery = '';
  String? _activeReactionMessageId;
  List<QueryDocumentSnapshot<Map<String, dynamic>>> _latestVisibleDocs =
      const [];

  static const List<String> _quickReactions = [
    '❤️',
    '🔥',
    '😂',
    '⚡',
    '💀',
    '🎓',
  ];

  String get _currentUid => FirebaseAuth.instance.currentUser?.uid ?? '';
  String get _currentName =>
      FirebaseAuth.instance.currentUser?.displayName ?? 'You';
  String get _chatId => _chatService.chatIdFor(_currentUid, widget.otherUserId);

  bool get _isEditing => _editingMessageId != null;

  @override
  void initState() {
    super.initState();
    if (widget.initialText != null && widget.initialText!.isNotEmpty) {
      _messageController.text = widget.initialText!;
    }
    _initStreams();

    NotificationService.setActiveChat(_chatId);
    unawaited(NotificationService.clearChatNotification(_chatId));
    _triggerMarkRead();
    _messageController.addListener(_handleComposerChanged);
    _scrollController.addListener(_onScroll);
  }

  void _initStreams() {
    _chatStream = _chatService.chatStream(_chatId).asBroadcastStream();
    _otherUserStream = _chatService.userStream(widget.otherUserId);
    _messagesStream = _chatService.messagesStream(_chatId);
  }

  @override
  void dispose() {
    unawaited(NotificationService.clearChatNotification(_chatId));
    _triggerMarkRead();
    NotificationService.setActiveChat(null);
    _typingDebounce?.cancel();
    _highlightTimer?.cancel();
    unawaited(
      _chatService.setTypingState(
        otherUserId: widget.otherUserId,
        isTyping: false,
      ),
    );
    _messageController.removeListener(_handleComposerChanged);
    _scrollController.removeListener(_onScroll);
    _composerFocusNode.dispose();
    _messageController.dispose();
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _triggerMarkRead() async {
    if (_markingRead) return;
    _markingRead = true;
    try {
      await _chatService.markChatRead(widget.otherUserId);
    } catch (_) {
    } finally {
      _markingRead = false;
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final offset = _scrollController.offset;
    final show = offset > 140.0;
    if (show != _showScrollDown) {
      setState(() => _showScrollDown = show);
    }
    if (offset <= 30.0 && _hasNewMessagesWhileScrolled) {
      setState(() => _hasNewMessagesWhileScrolled = false);
      _triggerMarkRead();
    }
  }

  void _scrollToBottom() {
    HapticFeedback.lightImpact();
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0.0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
    if (_hasNewMessagesWhileScrolled) {
      setState(() => _hasNewMessagesWhileScrolled = false);
    }
    _triggerMarkRead();
  }

  void _scrollToMessageId(String? messageId) {
    if (messageId == null || messageId.isEmpty) return;
    final key = _messageKeys[messageId];
    final targetContext = key?.currentContext;
    if (targetContext != null) {
      HapticFeedback.selectionClick();
      Scrollable.ensureVisible(
        targetContext,
        duration: const Duration(milliseconds: 340),
        curve: Curves.easeOutCubic,
        alignment: 0.45,
      );
      _highlightTimer?.cancel();
      setState(() => _highlightedMessageId = messageId);
      _highlightTimer = Timer(const Duration(milliseconds: 1100), () {
        if (mounted) setState(() => _highlightedMessageId = null);
      });
    } else {
      showUtopiaSnackBar(
        context,
        message: 'Original message is further up in history.',
        tone: UtopiaSnackBarTone.info,
      );
    }
  }

  void _handleComposerChanged() {
    final hasText = _messageController.text.trim().isNotEmpty;
    if (hasText != _typingActive) {
      _typingActive = hasText;
      unawaited(
        _chatService.setTypingState(
          otherUserId: widget.otherUserId,
          isTyping: hasText,
        ),
      );
    }

    _typingDebounce?.cancel();
    if (!hasText) {
      return;
    }

    _typingDebounce = Timer(const Duration(seconds: 2), () {
      _typingActive = false;
      unawaited(
        _chatService.setTypingState(
          otherUserId: widget.otherUserId,
          isTyping: false,
        ),
      );
    });
  }

  Future<bool> _handleBackNavigation() async {
    if (_searchActive) {
      setState(() {
        _searchActive = false;
        _searchQuery = '';
        _searchController.clear();
      });
      return false;
    }
    final keyboardVisible = MediaQuery.of(context).viewInsets.bottom > 0;
    if (_composerFocusNode.hasFocus || keyboardVisible) {
      _composerFocusNode.unfocus();
      return false;
    }
    return true;
  }

  bool _isPeerTyping(Map<String, dynamic>? chatData) {
    if (chatData == null) return false;
    if (chatData['typing_${widget.otherUserId}'] != true) return false;
    final updatedAt = chatData['typingUpdatedAt_${widget.otherUserId}'];
    if (updatedAt is Timestamp) {
      return DateTime.now().difference(updatedAt.toDate()).inSeconds <= 15;
    }
    return true;
  }

  bool _isOnlyEmoji(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    final emojiRegex = RegExp(
      r'(\u00a9|\u00ae|[\u2000-\u3300]|\ud83c[\ud000-\udfff]|\ud83d[\ud000-\udfff]|\ud83e[\ud000-\udfff])',
    );
    final stripped =
        trimmed.replaceAll(emojiRegex, '').replaceAll(RegExp(r'\s+'), '');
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

  void _startReply(
    Map<String, dynamic> data,
    String messageId,
    String senderName,
  ) {
    HapticFeedback.lightImpact();
    setState(() {
      _editingMessageId = null;
      _activeReactionMessageId = null;
      _replyTo = {
        'id': messageId,
        'messageId': messageId,
        'text': data['caption'] ?? data['text'] ?? '',
        'senderName': senderName,
        'senderId': data['senderId'] ?? '',
        'mediaUrl': data['mediaUrl'],
        'mediaType': data['mediaType'],
        if (data['fileName'] != null) 'fileName': data['fileName'],
      };
    });
    _composerFocusNode.requestFocus();
  }

  void _cancelReply() {
    setState(() => _replyTo = null);
  }

  void _startEditing(String messageId, String currentText) {
    setState(() {
      _pendingAttachment = null;
      _replyTo = null;
      _editingMessageId = messageId;
      _messageController.text = currentText;
      _messageController.selection = TextSelection.collapsed(
        offset: currentText.length,
      );
    });
    _composerFocusNode.requestFocus();
  }

  void _cancelEditing() {
    setState(() {
      _editingMessageId = null;
      _messageController.clear();
    });
  }

  Map<String, dynamic>? _buildReplyPayload() {
    if (_replyTo == null) return null;
    return {
      'id': _replyTo!['id'] ?? _replyTo!['messageId'],
      'messageId': _replyTo!['messageId'] ?? _replyTo!['id'],
      'text': _replyTo!['text'] ?? '',
      'senderName': _replyTo!['senderName'] ?? '',
      'senderId': _replyTo!['senderId'] ?? '',
      if (_replyTo!['mediaUrl'] != null) 'mediaUrl': _replyTo!['mediaUrl'],
      if (_replyTo!['mediaType'] != null) 'mediaType': _replyTo!['mediaType'],
      if (_replyTo!['fileName'] != null) 'fileName': _replyTo!['fileName'],
    };
  }

  Future<void> _send() async {
    final composedText = _messageController.text.trim();
    final pendingAttachment = _pendingAttachment;
    if (_sending || (composedText.isEmpty && pendingAttachment == null)) {
      return;
    }

    if (_isEditing) {
      final msgId = _editingMessageId!;
      if (composedText.isEmpty) return;
      setState(() => _sending = true);
      try {
        await _chatService.editMessage(
          otherUserId: widget.otherUserId,
          messageId: msgId,
          text: composedText,
        );
        _messageController.clear();
        if (mounted) {
          setState(() => _editingMessageId = null);
        }
      } catch (e) {
        if (mounted) {
          final message =
              e is FirebaseException ? (e.message ?? e.code) : 'Failed to edit message';
          showUtopiaSnackBar(
            context,
            message: message,
            tone: UtopiaSnackBarTone.error,
          );
        }
      } finally {
        if (mounted) setState(() => _sending = false);
      }
      return;
    }

    final replyPayload = _buildReplyPayload();

    if (pendingAttachment != null) {
      final uploadItem = _OptimisticAttachmentSend(
        id: 'local_${DateTime.now().microsecondsSinceEpoch}',
        attachment: pendingAttachment,
        caption: composedText,
        replyPayload: replyPayload,
      );

      _typingDebounce?.cancel();
      _typingActive = false;
      unawaited(
        _chatService.setTypingState(
          otherUserId: widget.otherUserId,
          isTyping: false,
        ),
      );

      _messageController.clear();
      setState(() {
        _pendingAttachment = null;
        _replyTo = null;
        _editingMessageId = null;
        _pendingUploads.insert(0, uploadItem);
      });

      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        );
      }

      unawaited(_uploadAndCommitAttachment(uploadItem));
      return;
    }

    setState(() => _sending = true);
    try {
      await _chatService.sendMessage(
        otherUserId: widget.otherUserId,
        text: composedText,
        replyTo: replyPayload,
      );

      _typingDebounce?.cancel();
      _typingActive = false;
      unawaited(
        _chatService.setTypingState(
          otherUserId: widget.otherUserId,
          isTyping: false,
        ),
      );

      _messageController.clear();
      if (mounted) {
        setState(() {
          _replyTo = null;
          _editingMessageId = null;
        });
      }

      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      }
    } catch (e) {
      if (mounted) {
        final message = e is FirebaseException
            ? (e.message ?? e.code)
            : 'Failed to send message';
        showUtopiaSnackBar(
          context,
          message: message,
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _sending = false);
      }
    }
  }

  Future<void> _uploadAndCommitAttachment(
    _OptimisticAttachmentSend item,
  ) async {
    if (mounted) {
      setState(() {
        item.errorMessage = null;
        item.progress = 0.02;
      });
    }

    try {
      final uploadScope =
          U.cachedUniversityId.isNotEmpty ? U.cachedUniversityId : 'dm_chats';
      final uploadedUrl = await FileUploadService().uploadFile(
        file: item.attachment.file,
        originalFilename: item.attachment.fileName,
        universityId: uploadScope,
        onProgress: (p) {
          if (!mounted) return;
          if ((p - item.progress).abs() >= 0.03 || p >= 0.99) {
            setState(() => item.progress = p);
          }
        },
      );

      await _chatService.sendMedia(
        otherUserId: widget.otherUserId,
        mediaUrl: uploadedUrl,
        mediaType: item.attachment.mediaType,
        caption: item.caption,
        fileName: item.attachment.fileName,
        fileSizeBytes: item.attachment.sizeBytes,
        fileSizeLabel: _formatFileSize(item.attachment.sizeBytes),
        replyTo: item.replyPayload,
      );

      if (mounted) {
        setState(() {
          _pendingUploads.removeWhere((u) => u.id == item.id);
        });
      }
    } on FileUploadException catch (e) {
      if (mounted) {
        setState(() => item.errorMessage = e.message);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          item.errorMessage = e is FirebaseException
              ? (e.message ?? e.code)
              : 'Upload failed';
        });
      }
    }
  }

  Future<void> _sendMedia({
    required String mediaUrl,
    required String mediaType, // 'gif' or 'sticker'
  }) async {
    if (_sending) return;

    setState(() => _sending = true);
    try {
      await _chatService.sendMedia(
        otherUserId: widget.otherUserId,
        mediaUrl: mediaUrl,
        mediaType: mediaType,
        replyTo: _buildReplyPayload(),
      );

      if (mounted) {
        setState(() => _replyTo = null);
      }

      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      }
    } catch (_) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Failed to send $mediaType',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await _imagePicker.pickImage(
        source: source,
        maxWidth: 1440,
        maxHeight: 1440,
        imageQuality: 72,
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
          _pendingAttachment = _PendingDmAttachment(
            file: file,
            fileName: fileName,
            sizeBytes: sizeBytes,
            mediaType: 'image',
          );
        });
        _composerFocusNode.requestFocus();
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
          _pendingAttachment = _PendingDmAttachment(
            file: file,
            fileName: fileName,
            sizeBytes: sizeBytes,
            mediaType: 'file',
          );
        });
        _composerFocusNode.requestFocus();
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

  Future<void> _pickFromSavedFiles() async {
    final picked = await showPickSavedFileSheet(context: context);
    if (picked == null || !mounted) return;
    try {
      await _chatService.sendSavedFileItem(
        otherUserId: widget.otherUserId,
        item: picked,
      );
      HapticFeedback.lightImpact();
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Could not send "${picked.name}": $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  void _showAttachmentSheet() {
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
                  padding: const EdgeInsets.symmetric(
                    vertical: 16,
                    horizontal: 4,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.14),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(icon, color: accent, size: 21),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 12.5,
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
                    const SizedBox(width: 8),
                    buildOption(
                      icon: Icons.photo_camera_rounded,
                      label: 'Camera',
                      accent: cs.tertiary,
                      onTap: () => _pickImage(ImageSource.camera),
                    ),
                    const SizedBox(width: 8),
                    buildOption(
                      icon: Icons.insert_drive_file_rounded,
                      label: 'File',
                      accent: U.blue,
                      onTap: _pickDocumentFile,
                    ),
                    const SizedBox(width: 8),
                    buildOption(
                      icon: Icons.folder_copy_rounded,
                      label: 'Saved',
                      accent: cs.secondary,
                      onTap: _pickFromSavedFiles,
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

  Future<void> _toggleReaction(
    String messageId,
    String emoji,
    dynamic rawReactions,
  ) async {
    HapticFeedback.lightImpact();
    final reactions = rawReactions is Map
        ? Map<String, dynamic>.from(rawReactions)
        : <String, dynamic>{};

    final userList = List<dynamic>.from(reactions[emoji] ?? []);
    if (userList.contains(_currentUid)) {
      userList.remove(_currentUid);
      if (userList.isEmpty) {
        reactions.remove(emoji);
      } else {
        reactions[emoji] = userList;
      }
    } else {
      userList.add(_currentUid);
      reactions[emoji] = userList;
    }

    try {
      await FirebaseFirestore.instance
          .collection('chats')
          .doc(_chatId)
          .collection('messages')
          .doc(messageId)
          .update({'reactions': reactions});
    } catch (e) {
      debugPrint('Error toggling reaction: $e');
    }
  }

  void _openMediaPicker() {
    ChatMediaPickerSheet.show(
      context,
      onSelectGif: (url) => _sendMedia(mediaUrl: url, mediaType: 'gif'),
      onSelectSticker: (url) => _sendMedia(mediaUrl: url, mediaType: 'sticker'),
    );
  }

  List<ChatMediaItem> _buildMediaGalleryItems({
    List<QueryDocumentSnapshot<Map<String, dynamic>>>? sourceDocs,
  }) {
    final docsToScan = sourceDocs ?? _latestVisibleDocs;
    final cleanPeerName = UtopiaApp.sanitizeDisplayName(widget.displayName);
    final items = <ChatMediaItem>[];

    for (final doc in docsToScan.reversed) {
      final data = doc.data();
      final url = (data['mediaUrl'] ?? '').toString();
      if (url.isEmpty) continue;
      final mediaType = (data['mediaType'] ?? '').toString();
      final isGif = mediaType == 'gif' ||
          (url.contains('.gif') &&
              mediaType != 'sticker' &&
              mediaType != 'file');
      final isImage = mediaType == 'image';
      if (!isImage && !isGif) continue;

      final isMe = (data['senderId'] ?? '') == _currentUid;
      final ts = data['timestamp'] as Timestamp?;
      items.add(
        ChatMediaItem(
          id: doc.id,
          url: url,
          heroTag: 'dm_media_${doc.id}',
          fileName: data['fileName'] as String?,
          caption: (data['caption'] ?? '').toString().trim(),
          senderName: isMe ? 'You' : cleanPeerName,
          timestampLabel: ts != null ? _formatTime(ts) : null,
        ),
      );
    }
    return items;
  }

  void _openMediaPreview(
    String url, {
    String? fileName,
    String? messageId,
    String? caption,
    String? senderName,
    String? timestampLabel,
    List<QueryDocumentSnapshot<Map<String, dynamic>>>? sourceDocs,
  }) {
    final gallery = _buildMediaGalleryItems(sourceDocs: sourceDocs);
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
          heroTag: messageId != null ? 'dm_media_$messageId' : 'dm_media_$url',
          fileName: fileName,
          caption: caption,
          senderName: senderName,
          timestampLabel: timestampLabel,
        ),
      ],
    );
  }

  Future<void> _unsendMessage(String messageId) async {
    try {
      await _chatService.unsendMessage(
        otherUserId: widget.otherUserId,
        messageId: messageId,
      );
      if (_editingMessageId == messageId) {
        _cancelEditing();
      }
      if (_replyTo != null &&
          (_replyTo!['id'] == messageId ||
              _replyTo!['messageId'] == messageId)) {
        _cancelReply();
      }
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Message unsent',
          tone: UtopiaSnackBarTone.info,
        );
      }
    } catch (_) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Failed to unsend message',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  Future<void> _confirmClearChat() async {
    final cs = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cs.surfaceContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(
          'Clear chat?',
          style: GoogleFonts.inter(
            color: cs.onSurface,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          'All messages in this conversation will be deleted.',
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
      await _chatService.clearChatHistory(widget.otherUserId);
      if (mounted) {
        setState(() {
          _replyTo = null;
          _editingMessageId = null;
          _pendingAttachment = null;
          _activeReactionMessageId = null;
          _lastSeenTopDocId = null;
        });
        showUtopiaSnackBar(
          context,
          message: 'Chat cleared',
          tone: UtopiaSnackBarTone.info,
        );
      }
    } catch (e) {
      debugPrint('[CHAT] Failed to clear chat: $e');
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Failed to clear chat',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  Future<void> _openSharedMediaSheet() async {
    final cs = Theme.of(context).colorScheme;
    final snap = await FirebaseFirestore.instance
        .collection('chats')
        .doc(_chatId)
        .collection('messages')
        .orderBy('timestamp', descending: true)
        .limit(200)
        .get();

    if (!mounted) return;

    final mediaDocs = snap.docs.where((d) {
      final data = d.data();
      if (data['deleted'] == true) return false;
      final url = (data['mediaUrl'] ?? '').toString();
      return url.isNotEmpty;
    }).toList();

    final images = mediaDocs.where((d) {
      final t = (d.data()['mediaType'] ?? '').toString();
      return t == 'image' || t == 'gif';
    }).toList();

    final files = mediaDocs.where((d) {
      return (d.data()['mediaType'] ?? '').toString() == 'file';
    }).toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: cs.surfaceContainerLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => DefaultTabController(
        length: 2,
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.68,
          minChildSize: 0.4,
          maxChildSize: 0.9,
          builder: (_, scrollController) => SafeArea(
            top: false,
            child: Column(
              children: [
                const SizedBox(height: 12),
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
                  child: Row(
                    children: [
                      Text(
                        'Shared media & files',
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                TabBar(
                  labelStyle: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                  indicatorColor: cs.primary,
                  labelColor: cs.primary,
                  unselectedLabelColor: cs.onSurfaceVariant,
                  tabs: [
                    Tab(text: 'Photos (${images.length})'),
                    Tab(text: 'Files (${files.length})'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      images.isEmpty
                          ? Center(
                              child: Text(
                                'No shared photos yet',
                                style: GoogleFonts.inter(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            )
                          : GridView.builder(
                              controller: scrollController,
                              padding: const EdgeInsets.all(14),
                              gridDelegate:
                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                crossAxisSpacing: 6,
                                mainAxisSpacing: 6,
                              ),
                              itemCount: images.length,
                              itemBuilder: (_, i) {
                                final doc = images[i];
                                final d = doc.data();
                                final url = d['mediaUrl'].toString();
                                return GestureDetector(
                                  onTap: () => _openMediaPreview(
                                    url,
                                    fileName: d['fileName'] as String?,
                                    messageId: doc.id,
                                    caption: (d['caption'] ?? '').toString().trim(),
                                    sourceDocs: images,
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: CachedNetworkImage(
                                      imageUrl: url,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                );
                              },
                            ),
                      files.isEmpty
                          ? Center(
                              child: Text(
                                'No shared files yet',
                                style: GoogleFonts.inter(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            )
                          : ListView.builder(
                              controller: scrollController,
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              itemCount: files.length,
                              itemBuilder: (_, i) {
                                final doc = files[i];
                                final d = doc.data();
                                final fileName =
                                    (d['fileName'] ?? 'Shared file').toString();
                                final sizeLabel =
                                    (d['fileSizeLabel'] ?? '').toString();
                                final url = d['mediaUrl'].toString();
                                return ListTile(
                                  leading: Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      color: cs.primaryContainer,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(
                                      _fileIconForName(fileName),
                                      color: cs.onPrimaryContainer,
                                      size: 20,
                                    ),
                                  ),
                                  title: Text(
                                    fileName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.inter(
                                      color: cs.onSurface,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: sizeLabel.isNotEmpty
                                      ? Text(
                                          sizeLabel,
                                          style: GoogleFonts.inter(
                                            color: cs.onSurfaceVariant,
                                            fontSize: 12,
                                          ),
                                        )
                                      : null,
                                  trailing: Icon(
                                    Icons.open_in_new_rounded,
                                    size: 18,
                                    color: cs.onSurfaceVariant,
                                  ),
                                  onTap: () {
                                    Navigator.pop(ctx);
                                    _openFileAttachment(
                                      messageId: doc.id,
                                      url: url,
                                      fileName: fileName,
                                    );
                                  },
                                );
                              },
                            ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showMessageOptions(
    String messageId,
    Map<String, dynamic> data,
    bool isMe,
  ) {
    final cs = Theme.of(context).colorScheme;
    final text = (data['text'] ?? '').toString();
    final caption = (data['caption'] ?? '').toString().trim();
    final mediaUrl = data['mediaUrl'] as String?;
    final mediaType = (data['mediaType'] ?? '').toString();
    final fileName = (data['fileName'] ?? 'Attachment').toString();
    final isMedia = mediaUrl != null && mediaUrl.isNotEmpty;
    final isFile = mediaType == 'file';
    final messageType = (data['type'] ?? 'text').toString();
    final senderName = isMe ? _currentName : widget.displayName;
    final copyableText = isMedia ? caption : text;

    showModalBottomSheet(
      context: context,
      backgroundColor: cs.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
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

                // Quick Reaction Bar
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: _quickReactions.map((emoji) {
                      return GestureDetector(
                        onTap: () {
                          Navigator.pop(sheetCtx);
                          _toggleReaction(messageId, emoji, data['reactions']);
                        },
                        child: Text(emoji, style: const TextStyle(fontSize: 25)),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 12),

                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  leading: Icon(Icons.reply_rounded, color: cs.primary),
                  title: Text(
                    'Reply',
                    style: GoogleFonts.inter(
                      color: cs.onSurface,
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    _startReply(data, messageId, senderName);
                  },
                ),
                if (isMedia && isFile)
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    leading: Icon(
                      Icons.file_open_outlined,
                      color: cs.primary,
                    ),
                    title: Text(
                      'Open file',
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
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
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    leading: Icon(
                      Icons.fullscreen_rounded,
                      color: cs.primary,
                    ),
                    title: Text(
                      'View full size',
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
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
                if (isMe && !isMedia && messageType == 'text')
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    leading: Icon(Icons.edit_rounded, color: cs.primary),
                    title: Text(
                      'Edit message',
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      _startEditing(messageId, text);
                    },
                  ),
                if (copyableText.isNotEmpty)
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    leading: Icon(
                      Icons.copy_rounded,
                      color: cs.onSurfaceVariant,
                    ),
                    title: Text(
                      'Copy text',
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontWeight: FontWeight.w500,
                        fontSize: 15,
                      ),
                    ),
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
                if (isMe)
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    leading: Icon(Icons.delete_outline_rounded, color: cs.error),
                    title: Text(
                      'Unsend message',
                      style: GoogleFonts.inter(
                        color: cs.error,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                    onTap: () {
                      Navigator.pop(sheetCtx);
                      _unsendMessage(messageId);
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openNoteShare(Map<String, dynamic> noteShare) {
    final filePath = (noteShare['filePath'] ?? '').toString();
    if (filePath.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => NoteViewerScreen(
          title: (noteShare['noteTitle'] ?? 'Shared note').toString(),
          filePath: filePath,
          folderPath: (noteShare['folderPath'] ?? '').toString(),
          initialSegmentId: (noteShare['segmentId'] ?? '').toString(),
        ),
      ),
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
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    if (date.year == now.year) {
      return '${months[date.month - 1]} ${date.day}';
    }
    return '${months[date.month - 1]} ${date.day}, ${date.year}';
  }

  bool _shouldShowDateSeparator(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    int index,
  ) {
    final currentData = docs[index].data();
    final currentTs = currentData['timestamp'] as Timestamp?;
    if (currentTs == null) return false;

    if (index == docs.length - 1) return true;

    final nextData = docs[index + 1].data();
    final nextTs = nextData['timestamp'] as Timestamp?;
    if (nextTs == null) return false;

    final currentDate = currentTs.toDate();
    final nextDate = nextTs.toDate();
    return currentDate.year != nextDate.year ||
        currentDate.month != nextDate.month ||
        currentDate.day != nextDate.day;
  }

  bool _isSameGroup(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    int aIndex,
    int bIndex,
  ) {
    if (aIndex < 0 ||
        bIndex < 0 ||
        aIndex >= docs.length ||
        bIndex >= docs.length) {
      return false;
    }
    final a = docs[aIndex].data();
    final b = docs[bIndex].data();
    if ((a['senderId'] ?? '') != (b['senderId'] ?? '')) return false;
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

  String _lastSeenLabel(dynamic raw, {required String fallback}) {
    if (raw is! Timestamp) return fallback;
    final dt = raw.toDate();
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return 'last seen just now';
    if (diff.inMinutes < 60) return 'last seen ${diff.inMinutes}m ago';
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(dt.year, dt.month, dt.day);
    final dayDiff = today.difference(target).inDays;
    final hour = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final minute = dt.minute.toString().padLeft(2, '0');
    final meridiem = dt.hour >= 12 ? 'PM' : 'AM';
    if (dayDiff == 0) return 'last seen today at $hour:$minute $meridiem';
    if (dayDiff == 1) return 'last seen yesterday at $hour:$minute $meridiem';
    if (dayDiff < 7) return 'last seen ${diff.inDays}d ago';
    return 'last seen ${dt.day}/${dt.month}';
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDarkTheme = Theme.of(context).brightness == Brightness.dark;
    final cleanPeerName = UtopiaApp.sanitizeDisplayName(widget.displayName);
    final showBack = !widget.embedded && Navigator.canPop(context);

    return PopScope(
      canPop: widget.embedded,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || widget.embedded) return;
        final navigator = Navigator.of(context);
        final canLeave = await _handleBackNavigation();
        if (canLeave && mounted) {
          navigator.pop();
        }
      },
      child: Scaffold(
        backgroundColor: cs.surfaceContainerLowest,
        appBar: AppBar(
          backgroundColor: cs.surfaceContainerLowest,
          elevation: 0,
          scrolledUnderElevation: 0,
          automaticallyImplyLeading: false,
          titleSpacing: (_searchActive || showBack) ? 4 : 18,
          foregroundColor: cs.onSurface,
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
              : (showBack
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
                    key: const ValueKey('dm_search_bar'),
                    height: 40,
                    margin: const EdgeInsets.only(right: 12),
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
                      onChanged: (val) =>
                          setState(() => _searchQuery = val.trim()),
                    ),
                  )
                : StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                    key: const ValueKey('dm_peer_header'),
                    stream: _chatStream,
                    builder: (context, chatSnapshot) {
                      return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                        stream: _otherUserStream,
                        builder: (context, userSnapshot) {
                          final chatData = chatSnapshot.data?.data();
                          final userData = userSnapshot.data?.data();
                          final isOtherTyping = _isPeerTyping(chatData);
                          final lastSeen = userData?['lastSeen'];
                          final isOnline = lastSeen is Timestamp &&
                              DateTime.now().difference(lastSeen.toDate()) <=
                                  const Duration(minutes: 5);
                          final subtitle = isOtherTyping
                              ? 'typing...'
                              : (isOnline
                                  ? 'online'
                                  : _lastSeenLabel(
                                      lastSeen,
                                      fallback: 'tap for info',
                                    ));
                          final effectivePhoto =
                              (userData?['photoUrl']?.toString().isNotEmpty ??
                                      false)
                                  ? userData!['photoUrl'].toString()
                                  : widget.photoUrl;

                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              Navigator.of(context).push(
                                buildForwardRoute(
                                  UserProfileScreen(
                                    uid: widget.otherUserId,
                                    displayName: cleanPeerName,
                                    email: widget.email,
                                    photoUrl: effectivePhoto,
                                  ),
                                ),
                              );
                            },
                            child: Row(
                              children: [
                                Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    CircleAvatar(
                                      radius: 18,
                                      backgroundColor: cs.primaryContainer,
                                      backgroundImage: effectivePhoto != null &&
                                              effectivePhoto.isNotEmpty
                                          ? CachedNetworkImageProvider(
                                              effectivePhoto,
                                            )
                                          : null,
                                      child: effectivePhoto == null ||
                                              effectivePhoto.isEmpty
                                          ? Text(
                                              cleanPeerName.isEmpty
                                                  ? 'U'
                                                  : cleanPeerName[0].toUpperCase(),
                                              style: GoogleFonts.inter(
                                                color: cs.onPrimaryContainer,
                                                fontSize: 14,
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
                                          width: 10.5,
                                          height: 10.5,
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF22C55E),
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: cs.surfaceContainerLowest,
                                              width: 2,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              cleanPeerName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: GoogleFonts.inter(
                                                color: cs.onSurface,
                                                fontSize: 15.5,
                                                fontWeight: FontWeight.w700,
                                                letterSpacing: -0.3,
                                              ),
                                            ),
                                          ),
                                          if (RoleBadge.fromUserData(userData)
                                              is! SizedBox) ...[
                                            const SizedBox(width: 5),
                                            RoleBadge.fromUserData(
                                              userData,
                                              size: 14,
                                            ),
                                          ],
                                        ],
                                      ),
                                      const SizedBox(height: 1),
                                      AnimatedSwitcher(
                                        duration: const Duration(milliseconds: 180),
                                        layoutBuilder: (currentChild, previousChildren) {
                                          return Stack(
                                            alignment: Alignment.centerLeft,
                                            children: [
                                              ...previousChildren,
                                              ?currentChild,
                                            ],
                                          );
                                        },
                                        child: Text(
                                          subtitle,
                                          key: ValueKey(subtitle),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.inter(
                                            color: isOtherTyping
                                                ? cs.primary
                                                : (isOnline
                                                    ? const Color(0xFF22C55E)
                                                    : cs.onSurfaceVariant),
                                            fontSize: 11.5,
                                            fontWeight: isOtherTyping || isOnline
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      );
                    },
                  ),
          ),
          actions: [
            if (!_searchActive) ...[
              IconButton(
                icon: Icon(
                  Icons.search_rounded,
                  color: cs.onSurfaceVariant,
                  size: 21,
                ),
                tooltip: 'Search chat',
                onPressed: () => setState(() => _searchActive = true),
              ),
              PopupMenuButton<String>(
                icon: Icon(
                  Icons.more_vert_rounded,
                  color: cs.onSurfaceVariant,
                  size: 20,
                ),
                color: cs.surfaceContainer,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
                onSelected: (val) {
                  switch (val) {
                    case 'media':
                      _openSharedMediaSheet();
                      break;
                    case 'profile':
                      Navigator.of(context).push(
                        buildForwardRoute(
                          UserProfileScreen(
                            uid: widget.otherUserId,
                            displayName: cleanPeerName,
                            email: widget.email,
                            photoUrl: widget.photoUrl,
                          ),
                        ),
                      );
                      break;
                    case 'clear':
                      _confirmClearChat();
                      break;
                  }
                },
                itemBuilder: (ctx) => [
                  PopupMenuItem(
                    value: 'media',
                    child: Row(
                      children: [
                        Icon(
                          Icons.perm_media_outlined,
                          size: 19,
                          color: cs.onSurface,
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Media & files',
                          style: GoogleFonts.inter(
                            color: cs.onSurface,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'profile',
                    child: Row(
                      children: [
                        Icon(
                          Icons.person_outline_rounded,
                          size: 19,
                          color: cs.onSurface,
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'View profile',
                          style: GoogleFonts.inter(
                            color: cs.onSurface,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'clear',
                    child: Row(
                      children: [
                        Icon(
                          Icons.cleaning_services_outlined,
                          size: 19,
                          color: cs.error,
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Clear chat',
                          style: GoogleFonts.inter(
                            color: cs.error,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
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

            return GestureDetector(
              onTap: () {
                if (_activeReactionMessageId != null) {
                  setState(() => _activeReactionMessageId = null);
                }
              },
              child: Column(
                children: [
                  Expanded(
                    child: Stack(
                      children: [
                        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                          stream: _messagesStream,
                          builder: (context, snapshot) {
                            if (snapshot.hasError) {
                              return Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.wifi_off_rounded,
                                        color: cs.error,
                                        size: 42,
                                      ),
                                      const SizedBox(height: 14),
                                      Text(
                                        'Couldn\'t load messages',
                                        style: GoogleFonts.inter(
                                          color: cs.onSurface,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        '${snapshot.error}'.replaceFirst(
                                          'Exception: ',
                                          '',
                                        ),
                                        textAlign: TextAlign.center,
                                        style: GoogleFonts.inter(
                                          color: cs.onSurfaceVariant,
                                          fontSize: 13,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      FilledButton.tonal(
                                        onPressed: () {
                                          setState(() => _initStreams());
                                        },
                                        child: const Text('Retry'),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }

                            if (snapshot.connectionState ==
                                    ConnectionState.waiting &&
                                !snapshot.hasData) {
                              return const Center(
                                child: M3ExpressiveShapeLoader(size: 64),
                              );
                            }

                            final allDocs = (snapshot.data?.docs ??
                                    const <
                                        QueryDocumentSnapshot<
                                            Map<String, dynamic>>>[])
                                .where((doc) {
                              final data = doc.data();
                              return (data['deleted'] ?? false) != true;
                            }).toList();
                            _latestVisibleDocs = allDocs;

                            if (allDocs.isEmpty && _pendingUploads.isEmpty) {
                              return Center(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 24,
                                  ),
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
                                        child: Icon(
                                          Icons.forum_outlined,
                                          color: cs.primary,
                                          size: 28,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        'Say hello to $cleanPeerName',
                                        textAlign: TextAlign.center,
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

                            // Only mark read when unread incoming messages exist
                            final hasUnreadIncoming = allDocs.any((d) {
                              final m = d.data();
                              return (m['senderId'] ?? '') ==
                                      widget.otherUserId &&
                                  m['read'] != true;
                            });

                            final topDoc = allDocs.first.data();
                            final topSenderId = topDoc['senderId'] as String?;
                            final topTs = topDoc['timestamp'] as Timestamp?;
                            if (_lastSeenTopDocId != allDocs.first.id &&
                                topSenderId != _currentUid &&
                                topTs != null) {
                              _lastSeenTopDocId = allDocs.first.id;
                              if (_showScrollDown) {
                                if (!_hasNewMessagesWhileScrolled) {
                                  WidgetsBinding.instance
                                      .addPostFrameCallback((_) {
                                    if (mounted) {
                                      setState(
                                        () => _hasNewMessagesWhileScrolled =
                                            true,
                                      );
                                    }
                                  });
                                }
                              } else if (hasUnreadIncoming) {
                                WidgetsBinding.instance
                                    .addPostFrameCallback((_) {
                                  _triggerMarkRead();
                                });
                              }
                            } else if (hasUnreadIncoming && !_showScrollDown) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                _triggerMarkRead();
                              });
                            }

                            // Search filtering across text, caption, and fileName
                            final docs = _searchQuery.isEmpty
                                ? allDocs
                                : allDocs.where((d) {
                                    final map = d.data();
                                    final q = _searchQuery.toLowerCase();
                                    final t = (map['text'] ?? '')
                                        .toString()
                                        .toLowerCase();
                                    final c = (map['caption'] ?? '')
                                        .toString()
                                        .toLowerCase();
                                    final f = (map['fileName'] ?? '')
                                        .toString()
                                        .toLowerCase();
                                    return t.contains(q) ||
                                        c.contains(q) ||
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

                            final visibleUploads = _searchQuery.isEmpty
                                ? _pendingUploads
                                : const <_OptimisticAttachmentSend>[];

                            return ListView.builder(
                              reverse: true,
                              controller: _scrollController,
                              padding: EdgeInsets.symmetric(
                                horizontal: metrics.horizontalPadding,
                                vertical: 12,
                              ),
                              itemCount: visibleUploads.length + docs.length,
                              itemBuilder: (context, rawIndex) {
                                if (rawIndex < visibleUploads.length) {
                                  final uploadItem = visibleUploads[rawIndex];
                                  return constrainToContent(
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: _buildOptimisticUploadBubble(
                                        uploadItem,
                                        isDarkTheme,
                                        metrics: metrics,
                                      ),
                                    ),
                                  );
                                }
                                final index = rawIndex - visibleUploads.length;
                                final data = docs[index].data();
                                final messageId = docs[index].id;
                                final isMe =
                                    (data['senderId'] ?? '') == _currentUid;
                                final ts = data['timestamp'] as Timestamp?;
                                final showDateSep =
                                    _shouldShowDateSeparator(docs, index);
                                final senderName =
                                    isMe ? _currentName : cleanPeerName;

                                // List is reversed: index+1 is older (above), index-1 is newer (below)
                                final isGroupedAbove =
                                    _isSameGroup(docs, index, index + 1);
                                final isGroupedBelow =
                                    _isSameGroup(docs, index, index - 1);
                                final msgKey = _messageKeys.putIfAbsent(
                                  messageId,
                                  () => GlobalKey(),
                                );
                                final isHighlighted =
                                    _highlightedMessageId == messageId;

                                return constrainToContent(
                                  Column(
                                    key: msgKey,
                                    children: [
                                      if (showDateSep && ts != null)
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 14,
                                          ),
                                          child: Center(
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 12,
                                                vertical: 4,
                                              ),
                                              decoration: BoxDecoration(
                                                color: cs.surfaceContainerLow,
                                                borderRadius:
                                                    BorderRadius.circular(99),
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
                                      AnimatedContainer(
                                        duration:
                                            const Duration(milliseconds: 280),
                                        decoration: BoxDecoration(
                                          color: isHighlighted
                                              ? cs.primary.withValues(
                                                  alpha: 0.14,
                                                )
                                              : Colors.transparent,
                                          borderRadius:
                                              BorderRadius.circular(16),
                                        ),
                                        child: Align(
                                          alignment: isMe
                                              ? Alignment.centerRight
                                              : Alignment.centerLeft,
                                          child: _SwipeToReplyBubble(
                                            onReply: () => _startReply(
                                              data,
                                              messageId,
                                              senderName,
                                            ),
                                            child: GestureDetector(
                                              behavior: HitTestBehavior.opaque,
                                              onTap: () {
                                                if (_activeReactionMessageId ==
                                                    messageId) {
                                                  setState(
                                                    () =>
                                                        _activeReactionMessageId =
                                                            null,
                                                  );
                                                }
                                              },
                                              onDoubleTap: () {
                                                HapticFeedback.mediumImpact();
                                                setState(() {
                                                  _activeReactionMessageId =
                                                      _activeReactionMessageId ==
                                                              messageId
                                                          ? null
                                                          : messageId;
                                                });
                                              },
                                              onLongPress: () =>
                                                  _showMessageOptions(
                                                messageId,
                                                data,
                                                isMe,
                                              ),
                                              child: Stack(
                                                clipBehavior: Clip.none,
                                                children: [
                                                  _buildMessageBubble(
                                                    data,
                                                    messageId,
                                                    isMe,
                                                    ts,
                                                    isDarkTheme,
                                                    metrics: metrics,
                                                    isGroupedAbove:
                                                        isGroupedAbove,
                                                    isGroupedBelow:
                                                        isGroupedBelow,
                                                  ),
                                                  if (_activeReactionMessageId ==
                                                      messageId)
                                                    Positioned(
                                                      top: -46,
                                                      right: isMe ? 0 : null,
                                                      left: isMe ? null : 0,
                                                      child:
                                                          _buildFloatingReactionDock(
                                                        messageId,
                                                        data['reactions'],
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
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
                            offset: _showScrollDown
                                ? Offset.zero
                                : const Offset(0, 1.6),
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
                                  shadowColor:
                                      Colors.black.withValues(alpha: 0.25),
                                  borderRadius: BorderRadius.circular(99),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: _scrollToBottom,
                                    child: AnimatedContainer(
                                      duration:
                                          const Duration(milliseconds: 200),
                                      padding: EdgeInsets.symmetric(
                                        horizontal: _hasNewMessagesWhileScrolled
                                            ? 14
                                            : 10,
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

                  // ── Live Typing Indicator Bubble ──
                  StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                    stream: _chatStream,
                    builder: (context, snapshot) {
                      final isOtherTyping =
                          _isPeerTyping(snapshot.data?.data());
                      return AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        child: isOtherTyping
                            ? constrainToContent(
                                Padding(
                                  key: const ValueKey('typing_indicator'),
                                  padding: EdgeInsets.fromLTRB(
                                    metrics.horizontalPadding,
                                    0,
                                    metrics.horizontalPadding,
                                    6,
                                  ),
                                  child: const Align(
                                    alignment: Alignment.centerLeft,
                                    child: _TypingIndicatorBubble(),
                                  ),
                                ),
                              )
                            : const SizedBox.shrink(
                                key: ValueKey('typing_indicator_empty'),
                              ),
                      );
                    },
                  ),

                  // Replying Preview Bar
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    child: _replyTo != null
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
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Replying to ${_replyTo!['senderName'] ?? 'Message'}',
                                          style: GoogleFonts.inter(
                                            color: cs.primary,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 1),
                                        Text(
                                          _replyPreviewText(_replyTo!),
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
                                  if (_replyTo!['mediaUrl'] != null &&
                                      _replyTo!['mediaType'] != 'file') ...[
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: SizedBox(
                                        width: 34,
                                        height: 34,
                                        child: CachedNetworkImage(
                                          imageUrl: _replyTo!['mediaUrl'],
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
                                      if (_pendingAttachment!.mediaType ==
                                          'image')
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(10),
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
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                          child: Icon(
                                            _fileIconForName(
                                              _pendingAttachment!.fileName,
                                            ),
                                            color: cs.onPrimaryContainer,
                                            size: 22,
                                          ),
                                        ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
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
                                        onPressed: _sending
                                            ? null
                                            : _clearPendingAttachment,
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
                                  Icon(
                                    Icons.edit_rounded,
                                    size: 16,
                                    color: cs.primary,
                                  ),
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

                  // Unified Modern Pill Composer Bar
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
                            child: Container(
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHigh,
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
                                    onPressed:
                                        _sending ? null : _showAttachmentSheet,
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
                                            !HardwareKeyboard
                                                .instance.isShiftPressed &&
                                            !HardwareKeyboard
                                                .instance.isControlPressed &&
                                            !HardwareKeyboard
                                                .instance.isAltPressed) {
                                          _send();
                                          return KeyEventResult.handled;
                                        }
                                        return KeyEventResult.ignored;
                                      },
                                      child: TextField(
                                        controller: _messageController,
                                        focusNode: _composerFocusNode,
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
                                                  : (isDesktop
                                                      ? 'Message (Enter to send)'
                                                      : 'Message...')),
                                          hintStyle: GoogleFonts.inter(
                                            color: cs.onSurfaceVariant
                                                .withValues(alpha: 0.65),
                                            fontSize: 14.5,
                                          ),
                                          filled: false,
                                          isDense: true,
                                          contentPadding:
                                              const EdgeInsets.symmetric(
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
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ValueListenableBuilder<TextEditingValue>(
                            valueListenable: _messageController,
                            builder: (context, value, _) {
                              final canSend = value.text.trim().isNotEmpty ||
                                  _pendingAttachment != null;
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 2),
                                child: Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    onTap: canSend || _sending ? _send : null,
                                    customBorder: const CircleBorder(),
                                    child: AnimatedContainer(
                                      duration:
                                          const Duration(milliseconds: 180),
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(
                                        color: canSend || _sending
                                            ? cs.primary
                                            : cs.surfaceContainerHigh,
                                        shape: BoxShape.circle,
                                      ),
                                      child: Center(
                                        child: _sending
                                            ? M3ExpressiveShapeLoader(
                                                size: 18,
                                                showContainer: false,
                                                color: cs.onPrimary,
                                              )
                                            : Icon(
                                                _editingMessageId != null
                                                    ? Icons.check_rounded
                                                    : Icons.arrow_upward_rounded,
                                                color: canSend
                                                    ? cs.onPrimary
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
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildFloatingReactionDock(
    String messageId,
    dynamic existingReactions,
  ) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(30),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.2),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: _quickReactions.map((emoji) {
          return GestureDetector(
            onTap: () {
              setState(() => _activeReactionMessageId = null);
              _toggleReaction(messageId, emoji, existingReactions);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              child: Text(emoji, style: const TextStyle(fontSize: 22)),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildOptimisticUploadBubble(
    _OptimisticAttachmentSend item,
    bool isDarkTheme, {
    required ChatAdaptiveMetrics metrics,
  }) {
    final cs = Theme.of(context).colorScheme;
    final sentBubbleColor = cs.primaryContainer;
    final sentTextColor = cs.onPrimaryContainer;
    final sentSubColor = cs.onPrimaryContainer.withValues(alpha: 0.72);
    final isImage = item.attachment.mediaType == 'image';
    final hasError = item.errorMessage != null;
    final pct = (item.progress * 100).round().clamp(1, 100);
    final hasCaption = item.caption.isNotEmpty;
    final hasReply = item.replyPayload != null;
    final isStandaloneImage = isImage && !hasCaption && !hasReply;

    if (isStandaloneImage) {
      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        constraints: BoxConstraints(maxWidth: metrics.maxMediaWidth),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Stack(
            alignment: Alignment.center,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: metrics.maxMediaWidth,
                  maxHeight: metrics.maxMediaHeight,
                  minHeight: 120,
                  minWidth: 160,
                ),
                child: Image.file(
                  item.attachment.file,
                  fit: BoxFit.cover,
                ),
              ),
              Positioned.fill(
                child: Container(
                  color: Colors.black.withValues(alpha: hasError ? 0.55 : 0.35),
                ),
              ),
              if (hasError)
                GestureDetector(
                  onTap: () => _uploadAndCommitAttachment(item),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.refresh_rounded,
                          color: Colors.white,
                          size: 16,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Retry',
                          style: GoogleFonts.inter(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.52),
                    shape: BoxShape.circle,
                  ),
                  child: const M3ExpressiveShapeLoader(
                    size: 36,
                    showContainer: false,
                    color: Colors.white,
                  ),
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
                    color: Colors.black.withValues(alpha: 0.54),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        hasError ? 'Failed' : '$pct%',
                        style: GoogleFonts.inter(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        hasError
                            ? Icons.error_outline_rounded
                            : Icons.schedule_rounded,
                        size: 12,
                        color: Colors.white,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      constraints: BoxConstraints(
        maxWidth: isImage ? metrics.maxMediaWidth : metrics.maxBubbleWidth,
      ),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: sentBubbleColor,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (hasReply)
            Padding(
              padding: EdgeInsets.fromLTRB(
                isImage ? 8 : 10,
                10,
                isImage ? 8 : 10,
                4,
              ),
              child: _buildReplyPreviewSnippet(
                item.replyPayload,
                true,
                isDarkTheme,
              ),
            ),
          if (isImage)
            Stack(
              alignment: Alignment.center,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: metrics.maxMediaWidth,
                    maxHeight: metrics.maxMediaHeight,
                    minHeight: 120,
                    minWidth: 160,
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    child: Image.file(
                      item.attachment.file,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
                Positioned.fill(
                  child: Container(
                    color:
                        Colors.black.withValues(alpha: hasError ? 0.55 : 0.35),
                  ),
                ),
                if (hasError)
                  GestureDetector(
                    onTap: () => _uploadAndCommitAttachment(item),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.refresh_rounded,
                            color: Colors.white,
                            size: 16,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Retry',
                            style: GoogleFonts.inter(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.52),
                      shape: BoxShape.circle,
                    ),
                    child: const M3ExpressiveShapeLoader(
                      size: 36,
                      showContainer: false,
                      color: Colors.white,
                    ),
                  ),
              ],
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: isDarkTheme
                      ? Colors.black.withValues(alpha: 0.16)
                      : Colors.white.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: sentTextColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        _fileIconForName(item.attachment.fileName),
                        color: sentTextColor,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.attachment.fileName,
                            style: GoogleFonts.inter(
                              color: sentTextColor,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            hasError
                                ? item.errorMessage!
                                : '${_formatFileSize(item.attachment.sizeBytes)} • Uploading $pct%',
                            style: GoogleFonts.inter(
                              color: hasError ? cs.error : sentSubColor,
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (hasError)
                      IconButton(
                        onPressed: () => _uploadAndCommitAttachment(item),
                        icon: Icon(
                          Icons.refresh_rounded,
                          color: cs.error,
                          size: 20,
                        ),
                        visualDensity: VisualDensity.compact,
                      )
                    else
                      M3ExpressiveShapeLoader(
                        size: 18,
                        showContainer: false,
                        color: sentTextColor,
                      ),
                  ],
                ),
              ),
            ),
          if (hasCaption)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
              child: Text(
                item.caption,
                style: GoogleFonts.inter(
                  color: sentTextColor,
                  fontSize: 14.5,
                  height: 1.4,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasError) ...[
                  GestureDetector(
                    onTap: () => setState(() {
                      _pendingUploads.removeWhere((u) => u.id == item.id);
                    }),
                    child: Text(
                      'Remove',
                      style: GoogleFonts.inter(
                        color: cs.error,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Text(
                  hasError ? 'Failed' : 'Sending $pct%',
                  style: GoogleFonts.inter(
                    color: hasError ? cs.error : sentSubColor,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  hasError ? Icons.error_outline_rounded : Icons.schedule_rounded,
                  size: 13,
                  color: hasError ? cs.error : sentSubColor,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageBubble(
    Map<String, dynamic> data,
    String messageId,
    bool isMe,
    Timestamp? ts,
    bool isDarkTheme, {
    required ChatAdaptiveMetrics metrics,
    bool isGroupedAbove = false,
    bool isGroupedBelow = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    final rawText = (data['text'] ?? '').toString();
    final caption = (data['caption'] ?? '').toString().trim();
    final mediaUrl = data['mediaUrl'] as String?;
    final mediaType = data['mediaType'] as String?;
    final isSticker = mediaType == 'sticker';
    final isImage = mediaType == 'image';
    final isFile = mediaType == 'file';
    final isGif = mediaType == 'gif' ||
        (mediaUrl != null &&
            mediaUrl.contains('.gif') &&
            !isSticker &&
            !isImage &&
            !isFile);
    final isNoteShare = data['type'] == 'note_share';
    final isAcademicShare = data['type'] == 'academic_resource';
    final isOnlyEmojiMsg =
        mediaUrl == null && !isNoteShare && !isAcademicShare && _isOnlyEmoji(rawText);
    final isRead = (data['read'] ?? false) == true;
    final reactions = data['reactions'] as Map<String, dynamic>?;
    final bottomGap = isGroupedBelow ? 3.0 : 8.0;

    // Flat M3-tonal sent/received bubbles
    final sentBubbleColor = cs.primaryContainer;
    final sentTextColor = cs.onPrimaryContainer;
    final sentSubColor = cs.onPrimaryContainer.withValues(alpha: 0.72);
    final groupedRadius = groupedChatBubbleRadius(
      isMe: isMe,
      isGroupedAbove: isGroupedAbove,
      isGroupedBelow: isGroupedBelow,
    );
    final cleanPeerName = UtopiaApp.sanitizeDisplayName(widget.displayName);
    final senderLabel = isMe ? 'You' : cleanPeerName;
    final timeLabel = ts != null ? _formatTime(ts) : null;

    Widget buildDeliveryStatus({bool insideSentBubble = false, bool overlay = false}) {
      if (!isMe) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Icon(
          isRead ? Icons.done_all_rounded : Icons.done_rounded,
          size: overlay ? 13 : 14,
          color: overlay
              ? (isRead ? const Color(0xFF60A5FA) : Colors.white.withValues(alpha: 0.85))
              : (isRead
                  ? cs.primary
                  : (insideSentBubble ? sentSubColor : cs.onSurfaceVariant)),
        ),
      );
    }

    Widget buildFooterRow({bool insideSentBubble = false}) {
      final isEdited = data['edited'] == true || data['isEdited'] == true;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${_formatTime(ts)}${isEdited ? ' • edited' : ''}',
            style: GoogleFonts.inter(
              color: insideSentBubble
                  ? sentSubColor
                  : cs.onSurfaceVariant.withValues(alpha: 0.72),
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
            ),
          ),
          buildDeliveryStatus(insideSentBubble: insideSentBubble),
        ],
      );
    }

    Widget buildMediaOverlayBadge() {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _formatTime(ts),
            style: GoogleFonts.inter(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          buildDeliveryStatus(overlay: true),
        ],
      );
    }

    // ── 1. Pure Emoji Message ──
    if (isOnlyEmojiMsg) {
      final count = _countEmojiCharacters(rawText);
      final fontSize = count == 1 ? 50.0 : (count == 2 ? 40.0 : 34.0);

      return Container(
        margin: EdgeInsets.only(bottom: bottomGap),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (data['replyTo'] != null)
              _buildReplyPreviewSnippet(data['replyTo'], isMe, isDarkTheme),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Text(
                rawText,
                style: TextStyle(fontSize: fontSize, height: 1.15),
              ),
            ),
            _buildReactionsRow(messageId, reactions, isMe, isDarkTheme),
            Padding(
              padding: const EdgeInsets.only(right: 4, top: 1),
              child: buildFooterRow(),
            ),
          ],
        ),
      );
    }

    // ── 2. Plain Sticker ──
    if (isSticker && mediaUrl != null) {
      return Container(
        margin: EdgeInsets.only(bottom: bottomGap),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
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
            _buildReactionsRow(messageId, reactions, isMe, isDarkTheme),
            Padding(
              padding: const EdgeInsets.only(right: 4, top: 2),
              child: buildFooterRow(),
            ),
          ],
        ),
      );
    }

    // ── 3. Borderless GIF ──
    if (isGif && mediaUrl != null) {
      return Container(
        margin: EdgeInsets.only(bottom: bottomGap),
        constraints: BoxConstraints(maxWidth: metrics.maxMediaWidth),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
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
                  tag: 'dm_media_$messageId',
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
                            errorWidget: (context, _, error) => Icon(
                              Icons.broken_image,
                              color: cs.onSurfaceVariant,
                            ),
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
            _buildReactionsRow(messageId, reactions, isMe, isDarkTheme),
          ],
        ),
      );
    }

    // ── 4. Borderless Shared Image Attachment ──
    if (isImage && mediaUrl != null) {
      final fileName = data['fileName'] as String?;
      return Container(
        margin: EdgeInsets.only(bottom: bottomGap),
        constraints: BoxConstraints(maxWidth: metrics.maxMediaWidth),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            ChatBorderlessImageBubble(
              imageUrl: mediaUrl,
              heroTag: 'dm_media_$messageId',
              isMe: isMe,
              bubbleRadius: groupedRadius,
              maxWidth: metrics.maxMediaWidth,
              maxHeight: metrics.maxMediaHeight,
              caption: caption,
              isDarkTheme: isDarkTheme,
              replySnippet: data['replyTo'] != null
                  ? _buildReplyPreviewSnippet(
                      data['replyTo'],
                      isMe,
                      isDarkTheme,
                    )
                  : null,
              overlayBadge: buildMediaOverlayBadge(),
              inlineFooter: buildFooterRow(insideSentBubble: isMe),
              onTap: () => _openMediaPreview(
                mediaUrl,
                fileName: fileName,
                messageId: messageId,
                caption: caption,
                senderName: senderLabel,
                timestampLabel: timeLabel,
              ),
            ),
            _buildReactionsRow(messageId, reactions, isMe, isDarkTheme),
          ],
        ),
      );
    }

    // ── 5. Shared File Attachment ──
    if (isFile && mediaUrl != null) {
      final fileName = (data['fileName'] ?? 'Shared file').toString();
      final sizeLabel = (data['fileSizeLabel'] ?? '').toString();
      final ext =
          fileName.contains('.') ? fileName.split('.').last.toUpperCase() : 'FILE';
      final isDownloading = _downloadingFileIds.contains(messageId);
      final hasLinksInCaption = caption.isNotEmpty &&
          LinkMetadataService.extractFirstUrl(caption) != null;

      return Container(
        margin: EdgeInsets.only(bottom: bottomGap),
        constraints: BoxConstraints(maxWidth: metrics.maxBubbleWidth),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isMe ? sentBubbleColor : cs.surfaceContainer,
                borderRadius: groupedRadius,
              ),
              child: Column(
                crossAxisAlignment:
                    isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  if (data['replyTo'] != null)
                    _buildReplyPreviewSnippet(
                      data['replyTo'],
                      isMe,
                      isDarkTheme,
                    ),
                  Material(
                    color: isMe
                        ? (isDarkTheme
                            ? Colors.black.withValues(alpha: 0.16)
                            : Colors.white.withValues(alpha: 0.45))
                        : cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _openFileAttachment(
                        messageId: messageId,
                        url: mediaUrl,
                        fileName: fileName,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: (isMe ? sentTextColor : cs.primary)
                                    .withValues(alpha: 0.14),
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
                                      color:
                                          isMe ? sentTextColor : cs.onSurface,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    sizeLabel.isNotEmpty
                                        ? '$ext • $sizeLabel'
                                        : ext,
                                    style: GoogleFonts.inter(
                                      color: isMe
                                          ? sentSubColor
                                          : cs.onSurfaceVariant,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            if (isDownloading)
                              M3ExpressiveShapeLoader(
                                size: 18,
                                showContainer: false,
                                color: isMe ? sentTextColor : cs.primary,
                              )
                            else
                              Icon(
                                Icons.download_for_offline_outlined,
                                color:
                                    isMe ? sentSubColor : cs.onSurfaceVariant,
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
                  const SizedBox(height: 4),
                  buildFooterRow(insideSentBubble: isMe),
                ],
              ),
            ),
            _buildReactionsRow(messageId, reactions, isMe, isDarkTheme),
          ],
        ),
      );
    }

    // ── 6. Note Share Message ──
    if (isNoteShare && data['noteShare'] != null) {
      final noteShare = data['noteShare'] as Map<String, dynamic>;
      return Container(
        margin: EdgeInsets.only(bottom: bottomGap),
        constraints: BoxConstraints(maxWidth: metrics.maxBubbleWidth),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isMe ? sentBubbleColor.withValues(alpha: 0.45) : cs.surfaceContainer,
          borderRadius: groupedRadius,
        ),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (data['replyTo'] != null)
              _buildReplyPreviewSnippet(data['replyTo'], isMe, isDarkTheme),
            _NoteShareCard(
              noteShare: noteShare,
              onTap: () => _openNoteShare(noteShare),
            ),
            _buildReactionsRow(messageId, reactions, isMe, isDarkTheme),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: buildFooterRow(),
            ),
          ],
        ),
      );
    }

    // ── 7. Academic Resource Share Card ──
    if (isAcademicShare && data['academicResource'] != null) {
      final ar = data['academicResource'] as Map<String, dynamic>;
      return Container(
        margin: EdgeInsets.only(bottom: bottomGap),
        constraints: BoxConstraints(maxWidth: metrics.maxBubbleWidth),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isMe ? sentBubbleColor.withValues(alpha: 0.45) : cs.surfaceContainer,
          borderRadius: groupedRadius,
        ),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (data['replyTo'] != null)
              _buildReplyPreviewSnippet(data['replyTo'], isMe, isDarkTheme),
            _AcademicResourceShareCard(
              resource: ar,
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
            ),
            _buildReactionsRow(messageId, reactions, isMe, isDarkTheme),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: buildFooterRow(),
            ),
          ],
        ),
      );
    }

    // ── 8. Standard Text Bubble (Rich Links + Preview + Grouped Tonal) ──
    final style = _getBubbleStyle(rawText);
    final hasLink = LinkMetadataService.extractFirstUrl(rawText) != null;

    return Container(
      margin: EdgeInsets.only(bottom: bottomGap),
      constraints: BoxConstraints(maxWidth: metrics.maxBubbleWidth),
      child: Column(
        crossAxisAlignment:
            isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Container(
            padding: style.padding,
            decoration: BoxDecoration(
              color: isMe ? sentBubbleColor : cs.surfaceContainer,
              borderRadius: style.isStadium &&
                      !isGroupedAbove &&
                      !isGroupedBelow &&
                      !hasLink
                  ? BorderRadius.circular(24)
                  : groupedRadius,
            ),
            child: Column(
              crossAxisAlignment:
                  isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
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
                const SizedBox(height: 3),
                buildFooterRow(insideSentBubble: isMe),
              ],
            ),
          ),
          _buildReactionsRow(messageId, reactions, isMe, isDarkTheme),
        ],
      ),
    );
  }

  Widget _buildReactionsRow(
    String messageId,
    Map<String, dynamic>? reactions,
    bool isMe,
    bool isDarkTheme,
  ) {
    if (reactions == null || reactions.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Wrap(
        alignment: isMe ? WrapAlignment.end : WrapAlignment.start,
        spacing: 4,
        runSpacing: 3,
        children: reactions.entries.map((entry) {
          final emoji = entry.key;
          final userList = entry.value is List ? entry.value as List : [];
          if (userList.isEmpty) return const SizedBox.shrink();
          final userReacted = userList.contains(_currentUid);

          return GestureDetector(
            onTap: () => _toggleReaction(messageId, emoji, reactions),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
              decoration: BoxDecoration(
                color: userReacted
                    ? cs.primaryContainer
                    : cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(emoji, style: const TextStyle(fontSize: 12)),
                  const SizedBox(width: 3),
                  Text(
                    '${userList.length}',
                    style: GoogleFonts.inter(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: userReacted
                          ? cs.onPrimaryContainer
                          : cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          );
        }).toList(),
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
    final map = Map<String, dynamic>.from(replyData);
    final sender =
        (map['senderName'] ?? (isMe ? 'You' : widget.displayName)).toString();
    final text = _replyPreviewText(map);
    final mediaUrl = map['mediaUrl'] as String?;
    final mediaType = (map['mediaType'] ?? '').toString();
    final isFileReply = mediaType == 'file';
    final replyId = (map['messageId'] ?? map['id'] ?? '').toString();

    return GestureDetector(
      onTap: () => _scrollToMessageId(replyId),
      child: Container(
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
              color: isMe ? cs.onPrimaryContainer : cs.primary,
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
                      color: isMe ? cs.onPrimaryContainer : cs.primary,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    text,
                    style: GoogleFonts.inter(
                      color: isMe
                          ? cs.onPrimaryContainer.withValues(alpha: 0.78)
                          : cs.onSurfaceVariant,
                      fontSize: 12,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (mediaUrl != null && mediaUrl.isNotEmpty) ...[
              const SizedBox(width: 8),
              if (isFileReply)
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Icon(
                    _fileIconForName((map['fileName'] ?? 'file').toString()),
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
        _dragOffset = (_dragOffset + details.delta.dx).clamp(0.0, 68.0);
        if (_dragOffset >= 44.0 && !_triggeredHaptic) {
          _triggeredHaptic = true;
          HapticFeedback.lightImpact();
        }
      });
    }
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    if (_dragOffset >= 44.0) {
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
                opacity: (_dragOffset / 44.0).clamp(0.0, 1.0),
                child: Transform.scale(
                  scale: (_dragOffset / 44.0).clamp(0.5, 1.0),
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.reply_rounded,
                      color: cs.onPrimaryContainer,
                      size: 17,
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

class _AcademicResourceShareCard extends StatelessWidget {
  const _AcademicResourceShareCard({required this.resource, this.onTap});

  final Map<String, dynamic> resource;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final title = (resource['title'] ?? 'Resource').toString();
    final branch = (resource['branch'] ?? '').toString();
    final semester = resource['semester'];
    final subject = (resource['subject'] ?? '').toString();
    final uploaderName = (resource['uploaderName'] ?? '').toString();
    final meta = [
      if (semester != null) 'Sem $semester',
      if (branch.isNotEmpty) branch,
      if (subject.isNotEmpty) subject,
    ].join(' • ');

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.menu_book_rounded,
                    color: cs.primary,
                    size: 16,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (meta.isNotEmpty)
                        Text(
                          meta,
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
                const SizedBox(width: 8),
                Icon(
                  Icons.open_in_new_rounded,
                  size: 15,
                  color: cs.onSurfaceVariant,
                ),
              ],
            ),
            if (uploaderName.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'by $uploaderName',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  color: cs.onSurfaceVariant,
                  fontSize: 11.5,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NoteShareCard extends StatelessWidget {
  const _NoteShareCard({required this.noteShare, this.onTap});

  final Map<String, dynamic> noteShare;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final noteTitle = (noteShare['noteTitle'] ?? 'Shared note').toString();
    final preview = (noteShare['segmentPreview'] ?? '').toString();
    final segmentType = (noteShare['segmentType'] ?? 'section').toString();

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.notes_rounded, color: cs.primary, size: 16),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        noteTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        'Shared ${segmentType.replaceAll('_', ' ')}',
                        style: GoogleFonts.inter(
                          color: cs.primary,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.open_in_new_rounded,
                  size: 15,
                  color: cs.onSurfaceVariant,
                ),
              ],
            ),
            if (preview.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                preview,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  color: cs.onSurfaceVariant,
                  fontSize: 12,
                  height: 1.45,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TypingIndicatorBubble extends StatefulWidget {
  const _TypingIndicatorBubble();

  @override
  State<_TypingIndicatorBubble> createState() => _TypingIndicatorBubbleState();
}

class _TypingIndicatorBubbleState extends State<_TypingIndicatorBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(3, (index) {
          return Padding(
            padding: EdgeInsets.only(right: index == 2 ? 0 : 5),
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, child) {
                final progress = (_controller.value + (index * 0.18)) % 1.0;
                final emphasized = Curves.easeInOutCubicEmphasized.transform(
                  progress < 0.5 ? progress * 2 : (1 - progress) * 2,
                );
                final scale = 0.72 + (emphasized * 0.45);
                final opacity = 0.35 + (emphasized * 0.65);
                return Opacity(
                  opacity: opacity,
                  child: Transform.scale(scale: scale, child: child),
                );
              },
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: cs.primary,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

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
import '../services/notification_service.dart';
import '../widgets/app_motion.dart';
import '../widgets/chat_media_picker.dart';
import '../widgets/desktop_shell_scope.dart';
import '../widgets/superuser_badge.dart';
import '../widgets/unread_indicator_dot.dart';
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

  String? _extractFirstUrl(String text) {
    final urlRegex = RegExp(
      r'(https?:\/\/[^\s]+)',
      caseSensitive: false,
    );
    final match = urlRegex.firstMatch(text);
    return match?.group(0);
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
                    vertical: 18,
                    horizontal: 8,
                  ),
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

  void _openMediaPreview(String url, {String? fileName}) {
    showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.9),
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                IconButton(
                  tooltip: 'Open / Save',
                  icon: const Icon(
                    Icons.download_rounded,
                    color: Colors.white,
                    size: 24,
                  ),
                  onPressed: () async {
                    final localPath = await FileCacheService().getOrDownload(url);
                    if (localPath != null) {
                      await OpenFilex.open(localPath);
                    } else {
                      final uri = Uri.tryParse(url);
                      if (uri != null && await canLaunchUrl(uri)) {
                        await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                      }
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(
                    Icons.close_rounded,
                    color: Colors.white,
                    size: 28,
                  ),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),
            Flexible(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: InteractiveViewer(
                  minScale: 0.8,
                  maxScale: 4.0,
                  child: CachedNetworkImage(
                    imageUrl: url,
                    fit: BoxFit.contain,
                    placeholder: (c, _) => const Center(
                      child: M3ExpressiveShapeLoader(
                        size: 32,
                        showContainer: false,
                        color: Colors.white,
                      ),
                    ),
                    errorWidget: (c, _, error) => const Icon(
                      Icons.broken_image_outlined,
                      color: Colors.white70,
                    ),
                  ),
                ),
              ),
            ),
            if (fileName != null && fileName.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                fileName,
                style: GoogleFonts.inter(
                  color: Colors.white70,
                  fontSize: 12,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ],
        ),
      ),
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
                                final d = images[i].data();
                                final url = d['mediaUrl'].toString();
                                return GestureDetector(
                                  onTap: () => _openMediaPreview(
                                    url,
                                    fileName: d['fileName'] as String?,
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
    final isDesktop = isDesktopLayout(context);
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
          titleSpacing: (_searchActive || showBack) ? 0 : 18,
          foregroundColor: cs.onSurface,
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(0.6),
            child: Divider(
              height: 0.6,
              thickness: 0.6,
              color: cs.outlineVariant.withValues(alpha: 0.3),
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
          title: _searchActive
              ? Container(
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
                      hintText: 'Search messages or files...',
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
                                    radius: 19,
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
                                              fontSize: 15,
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
                                        width: 11,
                                        height: 11,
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
                                              fontSize: 16,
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
                                    Text(
                                      subtitle,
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
          actions: [
            if (!_searchActive) ...[
              IconButton(
                icon: Icon(
                  Icons.search_rounded,
                  color: cs.onSurfaceVariant,
                  size: 22,
                ),
                tooltip: 'Search chat',
                onPressed: () => setState(() => _searchActive = true),
              ),
              PopupMenuButton<String>(
                icon: Icon(
                  Icons.more_vert_rounded,
                  color: cs.onSurfaceVariant,
                  size: 21,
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
        body: GestureDetector(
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
                                    size: 44,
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
                            child: M3ExpressiveShapeLoader(size: 48),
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

                        if (allDocs.isEmpty && _pendingUploads.isEmpty) {
                          return Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 68,
                                  height: 68,
                                  decoration: BoxDecoration(
                                    color: cs.surfaceContainer,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    Icons.forum_outlined,
                                    color: cs.primary,
                                    size: 30,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  'Say hello to $cleanPeerName',
                                  style: GoogleFonts.inter(
                                    color: cs.onSurface,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Send a message, photo, file, or GIF.',
                                  style: GoogleFonts.inter(
                                    color: cs.onSurfaceVariant,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }

                        // Only mark read when unread incoming messages exist
                        final hasUnreadIncoming = allDocs.any((d) {
                          final m = d.data();
                          return (m['senderId'] ?? '') == widget.otherUserId &&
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
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted) {
                                  setState(
                                    () => _hasNewMessagesWhileScrolled = true,
                                  );
                                }
                              });
                            }
                          } else if (hasUnreadIncoming) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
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
                                final t =
                                    (map['text'] ?? '').toString().toLowerCase();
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
                                  size: 42,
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
                            horizontal: isDesktop ? 24 : 14,
                            vertical: 10,
                          ),
                          itemCount: visibleUploads.length + docs.length,
                          itemBuilder: (context, rawIndex) {
                            Widget wrapBubbleRow(Widget child) {
                              if (!isDesktop) return child;
                              return Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 860,
                                  ),
                                  child: child,
                                ),
                              );
                            }

                            if (rawIndex < visibleUploads.length) {
                              final uploadItem = visibleUploads[rawIndex];
                              return wrapBubbleRow(
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: _buildOptimisticUploadBubble(
                                    uploadItem,
                                    isDarkTheme,
                                  ),
                                ),
                              );
                            }
                            final index = rawIndex - visibleUploads.length;
                            final data = docs[index].data();
                            final messageId = docs[index].id;
                            final isMe = (data['senderId'] ?? '') == _currentUid;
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

                            return wrapBubbleRow(
                              Column(
                              key: msgKey,
                              children: [
                                // Date separator (Interceptor pill)
                                if (showDateSep && ts != null)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 14,
                                    ),
                                    child: Center(
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: cs.surfaceContainer,
                                          borderRadius:
                                              BorderRadius.circular(16),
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
                                  duration: const Duration(milliseconds: 280),
                                  decoration: BoxDecoration(
                                    color: isHighlighted
                                        ? cs.primary.withValues(alpha: 0.14)
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(16),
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
                                              () => _activeReactionMessageId =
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
                                        onLongPress: () => _showMessageOptions(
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
                                              isGroupedAbove: isGroupedAbove,
                                              isGroupedBelow: isGroupedBelow,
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

                    // Floating Scroll-to-Bottom Button (Interceptor flat circle)
                    Positioned(
                      bottom: 12,
                      right: 16,
                      child: AnimatedSlide(
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        offset: _showScrollDown
                            ? Offset.zero
                            : const Offset(0, 1.5),
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 180),
                          opacity: _showScrollDown ? 1.0 : 0.0,
                          child: IgnorePointer(
                            ignoring: !_showScrollDown,
                            child: GestureDetector(
                              onTap: _scrollToBottom,
                              child: Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: cs.surfaceContainerHigh,
                                  shape: BoxShape.circle,
                                ),
                                child: Stack(
                                  alignment: Alignment.center,
                                  clipBehavior: Clip.none,
                                  children: [
                                    Icon(
                                      Icons.keyboard_arrow_down_rounded,
                                      color: cs.primary,
                                      size: 24,
                                    ),
                                    if (_hasNewMessagesWhileScrolled)
                                      Positioned(
                                        top: 2,
                                        right: 2,
                                        child: UnreadIndicatorDot(
                                          size: 9,
                                          color: cs.primary,
                                        ),
                                      ),
                                  ],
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
                  final isOtherTyping = _isPeerTyping(snapshot.data?.data());
                  return AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: isOtherTyping
                        ? Padding(
                            key: const ValueKey('typing_indicator'),
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: const _TypingIndicatorBubble(),
                            ),
                          )
                        : const SizedBox.shrink(
                            key: ValueKey('typing_indicator_empty'),
                          ),
                  );
                },
              ),

              // Replying Preview Bar
              if (_replyTo != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainer,
                    border: Border(
                      top: BorderSide(
                        color: cs.outlineVariant.withValues(alpha: 0.35),
                        width: 0.6,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 3.5,
                        height: 36,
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
                            width: 32,
                            height: 32,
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

              // Pending Image / File Attachment Preview Bar
              if (_pendingAttachment != null)
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainer,
                    border: Border(
                      top: BorderSide(
                        color: cs.outlineVariant.withValues(alpha: 0.35),
                        width: 0.6,
                      ),
                    ),
                  ),
                  child: Column(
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

              // Editing Preview Bar
              if (_editingMessageId != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainer,
                    border: Border(
                      top: BorderSide(
                        color: cs.outlineVariant.withValues(alpha: 0.35),
                        width: 0.6,
                      ),
                    ),
                  ),
                  child: Row(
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
                      GestureDetector(
                        onTap: _cancelEditing,
                        child: Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),

              // Interceptor Composer Bar
              Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLowest,
                  border: Border(
                    top: BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.28),
                      width: 0.6,
                    ),
                  ),
                ),
                padding: EdgeInsets.fromLTRB(
                  isDesktop ? 24 : 14,
                  8,
                  isDesktop ? 24 : 14,
                  MediaQuery.paddingOf(context).bottom + 10,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: isDesktop ? 860 : double.infinity,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        // Attachment (+) Button
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2, right: 8),
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: _sending ? null : _showAttachmentSheet,
                              customBorder: const CircleBorder(),
                              child: Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: cs.surfaceContainer,
                                  shape: BoxShape.circle,
                                ),
                                child: Center(
                                  child: Icon(
                                    Icons.add_rounded,
                                    color: cs.onSurfaceVariant,
                                    size: 22,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),

                        // Stroke-free Input Pill + GIF/Stickers Button
                        Expanded(
                          child: Container(
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(24),
                            ),
                            child: Focus(
                              canRequestFocus: false,
                              skipTraversal: true,
                              onKeyEvent: (node, event) {
                                if (isDesktop &&
                                    event is KeyDownEvent &&
                                    event.logicalKey ==
                                        LogicalKeyboardKey.enter &&
                                    !HardwareKeyboard.instance.isShiftPressed &&
                                    !HardwareKeyboard
                                        .instance.isControlPressed &&
                                    !HardwareKeyboard.instance.isAltPressed) {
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
                                ),
                                decoration: InputDecoration(
                                  hintText: _editingMessageId != null
                                      ? 'Edit message...'
                                      : (_pendingAttachment != null
                                          ? 'Add a caption (optional)...'
                                          : (isDesktop
                                              ? 'Message (Enter to send)'
                                              : 'Message')),
                                  hintStyle: GoogleFonts.inter(
                                    color: cs.onSurfaceVariant
                                        .withValues(alpha: 0.65),
                                    fontSize: 14.5,
                                  ),
                                  suffixIcon: _editingMessageId == null &&
                                          _pendingAttachment == null
                                      ? IconButton(
                                          onPressed: _sending
                                              ? null
                                              : _openMediaPicker,
                                          tooltip: 'GIFs & Stickers',
                                          icon: Icon(
                                            Icons.gif_box_outlined,
                                            color: cs.onSurfaceVariant,
                                            size: 22,
                                          ),
                                        )
                                      : null,
                                  filled: false,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 11,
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
                        ),
                        const SizedBox(width: 8),

                        // Flat Send Button
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: _send,
                              customBorder: const CircleBorder(),
                              child: Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: cs.primary,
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
                                          color: cs.onPrimary,
                                          size: 20,
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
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

  BorderRadius _groupedBubbleRadius({
    required bool isMe,
    required bool isGroupedAbove,
    required bool isGroupedBelow,
  }) {
    const outer = Radius.circular(20);
    const inner = Radius.circular(6);
    if (isMe) {
      return BorderRadius.only(
        topLeft: outer,
        bottomLeft: outer,
        topRight: isGroupedAbove ? inner : outer,
        bottomRight: isGroupedBelow ? inner : const Radius.circular(6),
      );
    }
    return BorderRadius.only(
      topRight: outer,
      bottomRight: outer,
      topLeft: isGroupedAbove ? inner : outer,
      bottomLeft: isGroupedBelow ? inner : const Radius.circular(6),
    );
  }

  Widget _buildOptimisticUploadBubble(
    _OptimisticAttachmentSend item,
    bool isDarkTheme,
  ) {
    final cs = Theme.of(context).colorScheme;
    final sentBubbleColor = cs.primaryContainer;
    final sentTextColor = cs.onPrimaryContainer;
    final sentSubColor = cs.onPrimaryContainer.withValues(alpha: 0.72);
    final isImage = item.attachment.mediaType == 'image';
    final hasError = item.errorMessage != null;
    final pct = (item.progress * 100).round().clamp(1, 100);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      constraints: BoxConstraints(
        maxWidth: MediaQuery.of(context).size.width * 0.76,
      ),
      padding: EdgeInsets.all(isImage ? 6 : 10),
      decoration: BoxDecoration(
        color: sentBubbleColor,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (item.replyPayload != null)
            Padding(
              padding: EdgeInsets.fromLTRB(isImage ? 4 : 0, 2, isImage ? 4 : 0, 4),
              child: _buildReplyPreviewSnippet(
                item.replyPayload,
                true,
                isDarkTheme,
              ),
            ),
          if (isImage)
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxHeight: 260,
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
                        size: 28,
                        showContainer: false,
                        color: Colors.white,
                      ),
                    ),
                ],
              ),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
                      icon: Icon(Icons.refresh_rounded, color: cs.error, size: 20),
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
          if (item.caption.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(isImage ? 8 : 4, 8, isImage ? 8 : 4, 2),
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
            padding: EdgeInsets.fromLTRB(isImage ? 8 : 0, 4, isImage ? 8 : 0, 2),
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

    // Flat M3-tonal sent/received bubbles (Interceptor aesthetic)
    final sentBubbleColor = cs.primaryContainer;
    final sentTextColor = cs.onPrimaryContainer;
    final sentSubColor = cs.onPrimaryContainer.withValues(alpha: 0.72);

    Widget buildDeliveryStatus({bool insideSentBubble = false}) {
      if (!isMe) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Icon(
          isRead ? Icons.done_all_rounded : Icons.done_rounded,
          size: 14,
          color: isRead
              ? cs.primary
              : (insideSentBubble ? sentSubColor : cs.onSurfaceVariant),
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
              onTap: () => _openMediaPreview(mediaUrl),
              child: SizedBox(
                width: 140,
                height: 140,
                child: CachedNetworkImage(
                  imageUrl: mediaUrl,
                  fit: BoxFit.contain,
                  placeholder: (context, _) => Center(
                    child: M3ExpressiveShapeLoader(
                      size: 24,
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

    // ── 3. Plain GIF ──
    if (isGif && mediaUrl != null) {
      return Container(
        margin: EdgeInsets.only(bottom: bottomGap),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.74,
        ),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (data['replyTo'] != null)
              _buildReplyPreviewSnippet(data['replyTo'], isMe, isDarkTheme),
            GestureDetector(
              onTap: () => _openMediaPreview(mediaUrl),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: CachedNetworkImage(
                  imageUrl: mediaUrl,
                  fit: BoxFit.cover,
                  placeholder: (context, _) => Container(
                    height: 140,
                    width: 200,
                    color: cs.surfaceContainer,
                    child: Center(
                      child: M3ExpressiveShapeLoader(
                        size: 24,
                        showContainer: false,
                        color: cs.primary,
                      ),
                    ),
                  ),
                  errorWidget: (context, _, error) =>
                      Icon(Icons.broken_image, color: cs.onSurfaceVariant),
                ),
              ),
            ),
            _buildReactionsRow(messageId, reactions, isMe, isDarkTheme),
            const SizedBox(height: 2),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: buildFooterRow(),
            ),
          ],
        ),
      );
    }

    // ── 4. Shared Image Attachment ──
    if (isImage && mediaUrl != null) {
      final fileName = data['fileName'] as String?;
      return Container(
        margin: EdgeInsets.only(bottom: bottomGap),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.74,
        ),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: isMe ? sentBubbleColor : cs.surfaceContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment:
                    isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  if (data['replyTo'] != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 2, 4, 4),
                      child: _buildReplyPreviewSnippet(
                        data['replyTo'],
                        isMe,
                        isDarkTheme,
                      ),
                    ),
                  GestureDetector(
                    onTap: () => _openMediaPreview(mediaUrl, fileName: fileName),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxHeight: 280,
                          minHeight: 110,
                          minWidth: 160,
                        ),
                        child: CachedNetworkImage(
                          imageUrl: mediaUrl,
                          fit: BoxFit.cover,
                          placeholder: (context, _) => Container(
                            height: 170,
                            width: 220,
                            color: cs.surfaceContainerHigh,
                            child: Center(
                              child: M3ExpressiveShapeLoader(
                                size: 22,
                                showContainer: false,
                                color: cs.primary,
                              ),
                            ),
                          ),
                          errorWidget: (context, _, error) => Container(
                            height: 120,
                            width: 200,
                            color: cs.surfaceContainerHigh,
                            child: Icon(
                              Icons.broken_image_outlined,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (caption.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
                      child: Text(
                        caption,
                        style: GoogleFonts.inter(
                          color: isMe ? sentTextColor : cs.onSurface,
                          fontSize: 14.5,
                          height: 1.4,
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
                    child: buildFooterRow(insideSentBubble: isMe),
                  ),
                ],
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

      return Container(
        margin: EdgeInsets.only(bottom: bottomGap),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.78,
        ),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isMe ? sentBubbleColor : cs.surfaceContainer,
                borderRadius: BorderRadius.circular(18),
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
                  if (caption.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 2),
                      child: Text(
                        caption,
                        style: GoogleFonts.inter(
                          color: isMe ? sentTextColor : cs.onSurface,
                          fontSize: 14.5,
                          height: 1.4,
                        ),
                      ),
                    ),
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
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.78,
        ),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isMe ? sentBubbleColor.withValues(alpha: 0.45) : cs.surfaceContainer,
          borderRadius: BorderRadius.circular(20),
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
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.78,
        ),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isMe ? sentBubbleColor.withValues(alpha: 0.45) : cs.surfaceContainer,
          borderRadius: BorderRadius.circular(20),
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

    // ── 8. Standard Text Bubble (Interceptor Tonal + Grouped WhatsApp Radii) ──
    final style = _getBubbleStyle(rawText);
    final linkWidget = _buildLinkPreview(rawText, isMe, isDarkTheme);
    final groupedRadius = _groupedBubbleRadius(
      isMe: isMe,
      isGroupedAbove: isGroupedAbove,
      isGroupedBelow: isGroupedBelow,
    );

    return Container(
      margin: EdgeInsets.only(bottom: bottomGap),
      constraints: BoxConstraints(
        maxWidth: MediaQuery.of(context).size.width * 0.80,
      ),
      child: Column(
        crossAxisAlignment:
            isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Container(
            padding: style.padding,
            decoration: BoxDecoration(
              color: isMe ? sentBubbleColor : cs.surfaceContainer,
              borderRadius: style.isStadium && !isGroupedAbove && !isGroupedBelow
                  ? BorderRadius.circular(26)
                  : groupedRadius,
            ),
            child: Column(
              crossAxisAlignment:
                  isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                if (data['replyTo'] != null)
                  _buildReplyPreviewSnippet(data['replyTo'], isMe, isDarkTheme),
                Text(
                  rawText,
                  style: GoogleFonts.inter(
                    color: isMe ? sentTextColor : cs.onSurface,
                    fontSize: style.fontSize,
                    fontWeight: style.fontWeight,
                    letterSpacing: style.letterSpacing,
                    height: style.lineHeight,
                  ),
                ),
                ?linkWidget,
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

  Widget? _buildLinkPreview(String text, bool isMe, bool isDarkTheme) {
    final url = _extractFirstUrl(text);
    if (url == null) return null;
    final uri = Uri.tryParse(url);
    final host = uri?.host ?? 'Link';
    final cs = Theme.of(context).colorScheme;
    final sentTextColor = cs.onPrimaryContainer;
    final sentDimColor = cs.onPrimaryContainer.withValues(alpha: 0.65);

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: InkWell(
        onTap: () async {
          HapticFeedback.lightImpact();
          if (uri != null && await canLaunchUrl(uri)) {
            await launchUrl(uri, mode: LaunchMode.externalApplication);
          }
        },
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: isMe
                ? (isDarkTheme
                    ? Colors.black.withValues(alpha: 0.16)
                    : Colors.white.withValues(alpha: 0.45))
                : cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.link_rounded,
                size: 14,
                color: isMe ? sentTextColor : cs.primary,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  host,
                  style: GoogleFonts.inter(
                    color: isMe ? sentTextColor : cs.primary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    decoration: TextDecoration.underline,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.open_in_new_rounded,
                size: 11,
                color: isMe ? sentDimColor : cs.onSurfaceVariant,
              ),
            ],
          ),
        ),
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

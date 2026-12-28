import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../main.dart';
import '../models/saved_file_model.dart';
import '../services/chat_service.dart';
import '../services/device_download_service.dart';
import '../services/follow_service.dart';
import '../services/saved_files_service.dart';
import '../theme/m3_expressive_theme.dart';
import 'academics_widgets.dart'
    show formatRelativeTimeShort, iconForFileExtension;
import 'm3_expressive_shape_loader.dart';

/// Prompts the user to create or rename a saved file/folder/note.
Future<String?> showSavedItemNameDialog(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  String initialValue = '',
  String hintText = 'Name',
  bool selectBaseName = false,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _SavedItemNameDialog(
      title: title,
      confirmLabel: confirmLabel,
      initialValue: initialValue,
      hintText: hintText,
      selectBaseName: selectBaseName,
    ),
  );
}

class _SavedItemNameDialog extends StatefulWidget {
  const _SavedItemNameDialog({
    required this.title,
    required this.confirmLabel,
    required this.initialValue,
    required this.hintText,
    required this.selectBaseName,
  });

  final String title;
  final String confirmLabel;
  final String initialValue;
  final String hintText;
  final bool selectBaseName;

  @override
  State<_SavedItemNameDialog> createState() => _SavedItemNameDialogState();
}

class _SavedItemNameDialogState extends State<_SavedItemNameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    if (widget.initialValue.isNotEmpty) {
      final dotIndex =
          widget.selectBaseName ? widget.initialValue.lastIndexOf('.') : -1;
      final endOffset = dotIndex > 0 ? dotIndex : widget.initialValue.length;
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: endOffset,
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isEmpty = _controller.text.trim().isEmpty;

    return AlertDialog(
      backgroundColor: cs.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
      ),
      title: Text(
        widget.title,
        style: GoogleFonts.inter(
          fontWeight: FontWeight.w700,
          fontSize: 18,
        ),
      ),
      content: SizedBox(
        width: 360,
        child: TextField(
          controller: _controller,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (value) {
            final trimmed = value.trim();
            if (trimmed.isNotEmpty) Navigator.pop(context, trimmed);
          },
          decoration: InputDecoration(
            hintText: widget.hintText,
            filled: true,
            fillColor: cs.surfaceContainer,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: isEmpty
              ? null
              : () => Navigator.pop(context, _controller.text.trim()),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

/// Opens a Google Drive-style bottom sheet to move [item] into any folder
/// (or back to root), with inline folder creation.
Future<void> showMoveSavedItemSheet({
  required BuildContext context,
  required SavedFileItem item,
  required List<SavedFileItem> allItems,
  required Future<void> Function(String? targetFolderId) onMove,
  required Future<SavedFileItem> Function(String name, String? parentId)
      onCreateFolder,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _MoveSavedItemSheet(
      item: item,
      initialItems: allItems,
      onMove: onMove,
      onCreateFolder: onCreateFolder,
    ),
  );
}

class _MoveSavedItemSheet extends StatefulWidget {
  const _MoveSavedItemSheet({
    required this.item,
    required this.initialItems,
    required this.onMove,
    required this.onCreateFolder,
  });

  final SavedFileItem item;
  final List<SavedFileItem> initialItems;
  final Future<void> Function(String? targetFolderId) onMove;
  final Future<SavedFileItem> Function(String name, String? parentId)
      onCreateFolder;

  @override
  State<_MoveSavedItemSheet> createState() => _MoveSavedItemSheetState();
}

class _MoveSavedItemSheetState extends State<_MoveSavedItemSheet> {
  late List<SavedFileItem> _items;
  String? _browsingFolderId;
  bool _isMoving = false;
  bool _isCreatingFolder = false;

  @override
  void initState() {
    super.initState();
    _items = List<SavedFileItem>.from(widget.initialItems);
    _browsingFolderId = widget.item.parentId;
  }

  Set<String> get _blockedFolderIds {
    if (!widget.item.isFolder) return const {};
    return {
      widget.item.id,
      ...SavedFilesService.collectDescendantIds(_items, widget.item.id),
    };
  }

  Future<void> _handleCreateFolderHere() async {
    if (_isCreatingFolder || _isMoving) return;
    final name = await showSavedItemNameDialog(
      context,
      title: 'New folder',
      confirmLabel: 'Create',
      hintText: 'Folder name',
    );
    if (name == null || name.isEmpty || !mounted) return;
    setState(() => _isCreatingFolder = true);
    try {
      final created = await widget.onCreateFolder(name, _browsingFolderId);
      if (!mounted) return;
      setState(() {
        if (!_items.any((e) => e.id == created.id)) {
          _items = SavedFilesService.sortDriveItems([created, ..._items]);
        }
        _browsingFolderId = created.id;
        _isCreatingFolder = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isCreatingFolder = false);
    }
  }

  Future<void> _handleConfirmMove() async {
    if (_isMoving) return;
    setState(() => _isMoving = true);
    try {
      await widget.onMove(_browsingFolderId);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) setState(() => _isMoving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final blocked = _blockedFolderIds;
    final breadcrumbs =
        SavedFilesService.breadcrumbsFor(_browsingFolderId, _items);
    final childFolders = SavedFilesService.sortDriveItems(
      _items
          .where(
            (e) =>
                e.isFolder &&
                e.parentId == _browsingFolderId &&
                !blocked.contains(e.id),
          )
          .toList(),
    );

    final canMoveHere = SavedFilesService.canMoveItem(
      item: widget.item,
      targetFolderId: _browsingFolderId,
      allItems: _items,
    );

    return Center(
      heightFactor: 1.0,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Container(
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewPaddingOf(context).bottom + 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 10),
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant.withValues(alpha: 0.7),
                    borderRadius: M3Shapes.fullRadius,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Move "${widget.item.name}"',
                            style: GoogleFonts.inter(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: cs.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Choose destination folder',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed:
                          _isCreatingFolder ? null : _handleCreateFolderHere,
                      tooltip: 'New folder here',
                      icon: const Icon(Icons.create_new_folder_outlined),
                    ),
                  ],
                ),
              ),
              // Breadcrumbs
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
                child: Row(
                  children: [
                    _BreadcrumbChip(
                      label: 'My Files',
                      isCurrent: _browsingFolderId == null,
                      onTap: _browsingFolderId == null
                          ? null
                          : () => setState(() => _browsingFolderId = null),
                    ),
                    for (var i = 0; i < breadcrumbs.length; i++) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Icon(
                          Icons.chevron_right_rounded,
                          size: 16,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      _BreadcrumbChip(
                        label: breadcrumbs[i].name,
                        isCurrent: i == breadcrumbs.length - 1,
                        onTap: i == breadcrumbs.length - 1
                            ? null
                            : () => setState(
                                  () => _browsingFolderId = breadcrumbs[i].id,
                                ),
                      ),
                    ],
                  ],
                ),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280, minHeight: 140),
                child: childFolders.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.folder_open_rounded,
                                size: 32,
                                color: cs.onSurfaceVariant
                                    .withValues(alpha: 0.65),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'No subfolders here',
                                style: GoogleFonts.inter(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                        itemCount: childFolders.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (_, idx) {
                          final folder = childFolders[idx];
                          return Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: () => setState(
                                () => _browsingFolderId = folder.id,
                              ),
                              borderRadius: BorderRadius.circular(14),
                              child: Ink(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: cs.surfaceContainer,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.folder_rounded,
                                      size: 22,
                                      color: cs.primary,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        folder.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.inter(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          color: cs.onSurface,
                                        ),
                                      ),
                                    ),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      size: 20,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed:
                            _isMoving ? null : () => Navigator.pop(context),
                        style: OutlinedButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton(
                        onPressed:
                            canMoveHere && !_isMoving ? _handleConfirmMove : null,
                        style: FilledButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: _isMoving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Text(
                                canMoveHere ? 'Move here' : 'Current folder',
                                style: GoogleFonts.inter(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                      ),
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

class _BreadcrumbChip extends StatelessWidget {
  const _BreadcrumbChip({
    required this.label,
    required this.isCurrent,
    this.onTap,
  });

  final String label;
  final bool isCurrent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: isCurrent ? cs.primaryContainer : cs.surfaceContainerHigh,
      borderRadius: M3Shapes.fullRadius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 12.5,
              fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
              color: isCurrent ? cs.onPrimaryContainer : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens a bottom sheet to share a saved file, note, or folder's items
/// directly to linked friends via DM chats.
Future<void> showShareSavedItemSheet({
  required BuildContext context,
  required SavedFileItem item,
  required List<SavedFileItem> allItems,
  String? currentUidOverride,
  Stream<List<Map<String, dynamic>>>? friendsStreamOverride,
  Future<void> Function(
    String otherUid,
    String otherName,
    List<SavedFileItem> itemsToSend,
  )? onSendToFriendOverride,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => SavedFileShareSheet(
      item: item,
      allItems: allItems,
      currentUidOverride: currentUidOverride,
      friendsStreamOverride: friendsStreamOverride,
      onSendToFriendOverride: onSendToFriendOverride,
    ),
  );
}

class SavedFileShareSheet extends StatefulWidget {
  const SavedFileShareSheet({
    super.key,
    required this.item,
    required this.allItems,
    this.currentUidOverride,
    this.friendsStreamOverride,
    this.onSendToFriendOverride,
  });

  final SavedFileItem item;
  final List<SavedFileItem> allItems;
  final String? currentUidOverride;
  final Stream<List<Map<String, dynamic>>>? friendsStreamOverride;
  final Future<void> Function(
    String otherUid,
    String otherName,
    List<SavedFileItem> itemsToSend,
  )? onSendToFriendOverride;

  @override
  State<SavedFileShareSheet> createState() => _SavedFileShareSheetState();
}

class _SavedFileShareSheetState extends State<SavedFileShareSheet> {
  ChatService get _chatService => ChatService();
  FollowService get _followService => FollowService();

  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();

  String _searchQuery = '';
  bool _isSearchFocused = false;
  final Map<String, bool> _sending = {};
  final Set<String> _sent = {};
  String? _inlineError;

  late final Stream<List<String>> _linkedUidsStream;
  late final Stream<Map<String, int>> _recentRanksStream;
  String? _cachedUidsKey;
  Stream<List<Map<String, dynamic>>>? _cachedFriendsStream;

  String get _currentUid {
    if (widget.currentUidOverride != null) return widget.currentUidOverride!;
    try {
      return FirebaseAuth.instance.currentUser?.uid ?? '';
    } catch (_) {
      return '';
    }
  }

  late final List<SavedFileItem> _shareableItems;

  @override
  void initState() {
    super.initState();
    _shareableItems = _resolveShareableItems();
    _searchFocusNode.addListener(() {
      if (mounted) setState(() => _isSearchFocused = _searchFocusNode.hasFocus);
    });
    final uid = _currentUid;
    if (widget.friendsStreamOverride == null && uid.isNotEmpty) {
      _linkedUidsStream = _followService.linkedUidsStream(uid);
      _recentRanksStream = _chatService.recentChatRanksStream();
    } else {
      _linkedUidsStream = Stream.value(const <String>[]);
      _recentRanksStream = Stream.value(const <String, int>{});
    }
  }

  List<SavedFileItem> _resolveShareableItems() {
    if (!widget.item.isFolder) return [widget.item];
    final descendantIds = SavedFilesService.collectDescendantIds(
      widget.allItems,
      widget.item.id,
    );
    return widget.allItems
        .where((e) => !e.isFolder && descendantIds.contains(e.id))
        .toList();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  Stream<List<Map<String, dynamic>>> _friendsDocsStreamFor(
    List<String> rawUids,
  ) {
    final uids = rawUids
        .where((id) => id.isNotEmpty && id != _currentUid)
        .toSet()
        .toList()
      ..sort();
    if (uids.isEmpty) {
      return Stream.value(const <Map<String, dynamic>>[]);
    }
    final key = uids.join(',');
    if (_cachedUidsKey == key && _cachedFriendsStream != null) {
      return _cachedFriendsStream!;
    }
    _cachedUidsKey = key;

    final chunks = <List<String>>[];
    for (var i = 0; i < uids.length; i += 30) {
      chunks.add(uids.sublist(i, i + 30 > uids.length ? uids.length : i + 30));
    }

    if (chunks.length == 1) {
      _cachedFriendsStream = FirebaseFirestore.instance
          .collection('users')
          .where(FieldPath.documentId, whereIn: chunks.first)
          .snapshots()
          .map(
            (snap) => snap.docs
                .map((d) => <String, dynamic>{'uid': d.id, ...d.data()})
                .toList(),
          );
      return _cachedFriendsStream!;
    }

    final chunkStreams = chunks
        .map(
          (chunk) => FirebaseFirestore.instance
              .collection('users')
              .where(FieldPath.documentId, whereIn: chunk)
              .snapshots()
              .map(
                (snap) => snap.docs
                    .map((d) => <String, dynamic>{'uid': d.id, ...d.data()})
                    .toList(),
              ),
        )
        .toList();

    _cachedFriendsStream = _combineUserChunks(chunkStreams);
    return _cachedFriendsStream!;
  }

  Stream<List<Map<String, dynamic>>> _combineUserChunks(
    List<Stream<List<Map<String, dynamic>>>> streams,
  ) {
    final latest = List<List<Map<String, dynamic>>?>.filled(streams.length, null);
    late final StreamController<List<Map<String, dynamic>>> controller;
    final subs = <StreamSubscription<List<Map<String, dynamic>>>>[];

    void emit() {
      if (controller.isClosed) return;
      final merged = <String, Map<String, dynamic>>{};
      for (final chunk in latest) {
        if (chunk == null) continue;
        for (final user in chunk) {
          final uid = (user['uid'] ?? '').toString();
          if (uid.isNotEmpty) merged[uid] = user;
        }
      }
      controller.add(merged.values.toList());
    }

    controller = StreamController<List<Map<String, dynamic>>>(
      onListen: () {
        for (var i = 0; i < streams.length; i++) {
          final idx = i;
          subs.add(
            streams[idx].listen(
              (items) {
                latest[idx] = items;
                emit();
              },
              onError: (Object e, StackTrace st) {
                if (!controller.isClosed) controller.addError(e, st);
              },
            ),
          );
        }
      },
      onCancel: () {
        for (final sub in subs) {
          sub.cancel();
        }
      },
    );

    return controller.stream;
  }

  Future<void> _sendToDm(String otherUid, String otherName) async {
    if (_sending[otherUid] == true ||
        _sent.contains(otherUid) ||
        _shareableItems.isEmpty) {
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _sending[otherUid] = true;
      _inlineError = null;
    });
    try {
      if (widget.onSendToFriendOverride != null) {
        await widget.onSendToFriendOverride!(
          otherUid,
          otherName,
          _shareableItems,
        );
      } else {
        for (final savedItem in _shareableItems) {
          await _chatService.sendSavedFileItem(
            otherUserId: otherUid,
            item: savedItem,
          );
        }
      }
      if (mounted) {
        setState(() {
          _sending[otherUid] = false;
          _sent.add(otherUid);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _sending[otherUid] = false;
          _inlineError = 'Could not send to $otherName: $e';
        });
      }
    }
  }

  List<Map<String, dynamic>> _filterAndSortFriends(
    List<Map<String, dynamic>> rawUsers,
    Map<String, int> ranks,
  ) {
    final seen = <String>{};
    final list = <Map<String, dynamic>>[];

    for (final user in rawUsers) {
      final uid = (user['uid'] ?? '').toString();
      if (uid.isEmpty || uid == _currentUid || !seen.add(uid)) continue;

      final rawName = (user['displayName'] ?? 'Friend').toString();
      final cleanName = UtopiaApp.sanitizeDisplayName(rawName);
      final email = (user['email'] ?? '').toString();
      final branch = (user['branch'] ?? '').toString();

      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery;
        final matches = cleanName.toLowerCase().contains(q) ||
            rawName.toLowerCase().contains(q) ||
            branch.toLowerCase().contains(q) ||
            email.toLowerCase().contains(q);
        if (!matches) continue;
      }

      list.add({
        ...user,
        '_cleanName': cleanName,
      });
    }

    list.sort((a, b) {
      final uidA = (a['uid'] ?? '').toString();
      final uidB = (b['uid'] ?? '').toString();
      final rankA = ranks[uidA];
      final rankB = ranks[uidB];
      if (rankA != null && rankB != null) {
        final cmp = rankA.compareTo(rankB);
        if (cmp != 0) return cmp;
      } else if (rankA != null) {
        return -1;
      } else if (rankB != null) {
        return 1;
      }
      return (a['_cleanName'] as String)
          .toLowerCase()
          .compareTo((b['_cleanName'] as String).toLowerCase());
    });

    return list;
  }

  Widget _buildFriendsList(
    BuildContext context,
    ColorScheme cs,
    ScrollController scrollCtrl,
  ) {
    if (_shareableItems.isEmpty) {
      return const _SheetEmptyState(
        icon: Icons.folder_off_outlined,
        title: 'This folder is empty',
        subtitle: 'Add files or notes inside this folder before sharing.',
      );
    }

    if (widget.friendsStreamOverride != null) {
      return StreamBuilder<List<Map<String, dynamic>>>(
        stream: widget.friendsStreamOverride,
        builder: (context, snap) {
          if (snap.hasError) {
            return const _SheetEmptyState(
              icon: Icons.error_outline_rounded,
              title: 'Could not load friends',
              subtitle: 'Please check your connection and try again.',
            );
          }
          if (!snap.hasData) {
            return const Center(
              child: M3ExpressiveShapeLoader(size: 48, showContainer: false),
            );
          }
          final friends = _filterAndSortFriends(snap.data!, const {});
          return _buildFriendsListView(cs, scrollCtrl, friends);
        },
      );
    }

    if (_currentUid.isEmpty) {
      return const _SheetEmptyState(
        icon: Icons.lock_outline_rounded,
        title: 'Sign in to share with friends',
        subtitle: 'Sign in to send saved files directly to your friends.',
      );
    }

    return StreamBuilder<Map<String, int>>(
      stream: _recentRanksStream,
      builder: (context, rankSnap) {
        final ranks = rankSnap.data ?? const <String, int>{};
        return StreamBuilder<List<String>>(
          stream: _linkedUidsStream,
          builder: (context, uidsSnap) {
            if (uidsSnap.hasError) {
              return const _SheetEmptyState(
                icon: Icons.error_outline_rounded,
                title: 'Could not load friends',
                subtitle: 'Please try again in a moment.',
              );
            }
            if (uidsSnap.connectionState == ConnectionState.waiting &&
                !uidsSnap.hasData) {
              return const Center(
                child: M3ExpressiveShapeLoader(size: 48, showContainer: false),
              );
            }

            final friendUids = uidsSnap.data ?? const <String>[];
            if (friendUids.isEmpty) {
              return const _SheetEmptyState(
                icon: Icons.people_outline_rounded,
                title: 'No friends yet',
                subtitle: 'Add friends in People to share directly.',
              );
            }

            return StreamBuilder<List<Map<String, dynamic>>>(
              stream: _friendsDocsStreamFor(friendUids),
              builder: (context, usersSnap) {
                if (usersSnap.hasError) {
                  return const _SheetEmptyState(
                    icon: Icons.error_outline_rounded,
                    title: 'Could not load friend profiles',
                    subtitle: 'Please try again in a moment.',
                  );
                }
                if (!usersSnap.hasData) {
                  return const Center(
                    child: M3ExpressiveShapeLoader(
                      size: 48,
                      showContainer: false,
                    ),
                  );
                }

                final friends = _filterAndSortFriends(usersSnap.data!, ranks);
                return _buildFriendsListView(cs, scrollCtrl, friends);
              },
            );
          },
        );
      },
    );
  }

  Widget _buildFriendsListView(
    ColorScheme cs,
    ScrollController scrollCtrl,
    List<Map<String, dynamic>> friends,
  ) {
    if (friends.isEmpty) {
      if (_searchQuery.isNotEmpty) {
        return _SheetEmptyState(
          icon: Icons.person_search_rounded,
          title: 'No friends match "$_searchQuery"',
          subtitle: 'Try a different name or branch.',
          actionLabel: 'Clear search',
          onAction: () {
            _searchController.clear();
            setState(() => _searchQuery = '');
          },
        );
      }
      return const _SheetEmptyState(
        icon: Icons.people_outline_rounded,
        title: 'No friends yet',
        subtitle: 'Add friends in People to share directly.',
      );
    }

    return ListView.separated(
      controller: scrollCtrl,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 24),
      itemCount: friends.length,
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (_, i) {
        final user = friends[i];
        final uid = (user['uid'] ?? '').toString();
        final name = (user['_cleanName'] ?? 'Friend').toString();
        final branch = (user['branch'] ?? '').toString().trim();
        final photo = (user['photoUrl'] ?? '').toString().trim();
        final isSending = _sending[uid] == true;
        final isSent = _sent.contains(uid);

        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: isSent || isSending ? null : () => _sendToDm(uid, name),
            borderRadius: BorderRadius.circular(18),
            child: Ink(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: isSent
                    ? cs.primaryContainer.withValues(alpha: 0.36)
                    : cs.surfaceContainer,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: cs.primaryContainer,
                    backgroundImage: photo.isNotEmpty
                        ? CachedNetworkImageProvider(photo)
                        : null,
                    child: photo.isEmpty
                        ? Text(
                            name.isNotEmpty ? name[0].toUpperCase() : '?',
                            style: GoogleFonts.inter(
                              fontWeight: FontWeight.w700,
                              color: cs.onPrimaryContainer,
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                            color: cs.onSurface,
                          ),
                        ),
                        if (branch.isNotEmpty) ...[
                          const SizedBox(height: 1),
                          Text(
                            branch,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (isSent)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: cs.primaryContainer,
                        borderRadius: M3Shapes.fullRadius,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.check_rounded,
                            size: 15,
                            color: cs.onPrimaryContainer,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Sent',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: cs.onPrimaryContainer,
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (isSending)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: M3ExpressiveShapeLoader(
                        size: 20,
                        showContainer: false,
                      ),
                    )
                  else
                    FilledButton.tonal(
                      onPressed: () => _sendToDm(uid, name),
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        shape: const StadiumBorder(),
                      ),
                      child: Text(
                        'Send',
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final subtitle = widget.item.isFolder
        ? 'Folder · ${_shareableItems.length} ${_shareableItems.length == 1 ? 'item' : 'items'}'
        : [
            widget.item.resolvedExtension,
            if (widget.item.formattedSize.isNotEmpty) widget.item.formattedSize,
          ].join(' · ');

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: DraggableScrollableSheet(
            initialChildSize: 0.78,
            minChildSize: 0.45,
            maxChildSize: 0.94,
            expand: false,
            builder: (ctx, scrollCtrl) {
              return Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(28),
                  ),
                ),
                child: Column(
                  children: [
                    const SizedBox(height: 10),
                    Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: cs.outlineVariant.withValues(alpha: 0.7),
                        borderRadius: M3Shapes.fullRadius,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
                      child: Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: widget.item.isFolder
                                  ? cs.primaryContainer
                                  : cs.secondaryContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              widget.item.isFolder
                                  ? Icons.folder_rounded
                                  : (widget.item.isNote
                                      ? Icons.notes_rounded
                                      : iconForFileExtension(
                                          widget.item.fileExtension,
                                        )),
                              size: 20,
                              color: widget.item.isFolder
                                  ? cs.onPrimaryContainer
                                  : cs.onSecondaryContainer,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Share to friend',
                                  style: GoogleFonts.inter(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: cs.onSurface,
                                  ),
                                ),
                                Text(
                                  '${widget.item.name} · $subtitle',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        height: 44,
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHigh,
                          borderRadius: M3Shapes.fullRadius,
                          border: Border.all(
                            color: _isSearchFocused
                                ? cs.primary.withValues(alpha: 0.7)
                                : Colors.transparent,
                            width: 1.5,
                          ),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          children: [
                            Icon(
                              Icons.search_rounded,
                              size: 18,
                              color: cs.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _searchController,
                                focusNode: _searchFocusNode,
                                onChanged: (v) => setState(
                                  () => _searchQuery = v.trim().toLowerCase(),
                                ),
                                style: GoogleFonts.inter(
                                  fontSize: 13.5,
                                  color: cs.onSurface,
                                ),
                                decoration: InputDecoration(
                                  hintText: 'Search friends...',
                                  hintStyle: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    color: cs.onSurfaceVariant
                                        .withValues(alpha: 0.7),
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
                            if (_searchQuery.isNotEmpty)
                              GestureDetector(
                                onTap: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                },
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 16,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (_inlineError != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                        child: Text(
                          _inlineError!,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: cs.error,
                          ),
                        ),
                      ),
                    Expanded(child: _buildFriendsList(ctx, cs, scrollCtrl)),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Lets the user pick a file or note from Saved Files inside a DM chat.
Future<SavedFileItem?> showPickSavedFileSheet({
  required BuildContext context,
  Stream<List<SavedFileItem>>? itemsStreamOverride,
}) {
  return showModalBottomSheet<SavedFileItem>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _PickSavedFileSheet(
      itemsStreamOverride: itemsStreamOverride,
    ),
  );
}

class _PickSavedFileSheet extends StatefulWidget {
  const _PickSavedFileSheet({this.itemsStreamOverride});

  final Stream<List<SavedFileItem>>? itemsStreamOverride;

  @override
  State<_PickSavedFileSheet> createState() => _PickSavedFileSheetState();
}

class _PickSavedFileSheetState extends State<_PickSavedFileSheet> {
  final _searchController = TextEditingController();
  String? _currentFolderId;
  String _query = '';
  late final Stream<List<SavedFileItem>> _stream;

  @override
  void initState() {
    super.initState();
    _stream =
        widget.itemsStreamOverride ?? SavedFilesService.instance.streamSavedFiles();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: DraggableScrollableSheet(
            initialChildSize: 0.72,
            minChildSize: 0.45,
            maxChildSize: 0.92,
            expand: false,
            builder: (ctx, scrollCtrl) {
              return Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(28),
                  ),
                ),
                child: Column(
                  children: [
                    const SizedBox(height: 10),
                    Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: cs.outlineVariant.withValues(alpha: 0.7),
                        borderRadius: M3Shapes.fullRadius,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Send from Saved Files',
                              style: GoogleFonts.inter(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: cs.onSurface,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                      child: Container(
                        height: 42,
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHigh,
                          borderRadius: M3Shapes.fullRadius,
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          children: [
                            Icon(
                              Icons.search_rounded,
                              size: 18,
                              color: cs.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _searchController,
                                onChanged: (v) => setState(
                                  () => _query = v.trim().toLowerCase(),
                                ),
                                style: GoogleFonts.inter(
                                  fontSize: 13.5,
                                  color: cs.onSurface,
                                ),
                                decoration: InputDecoration(
                                  hintText: 'Search saved files...',
                                  hintStyle: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    color: cs.onSurfaceVariant
                                        .withValues(alpha: 0.7),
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
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: StreamBuilder<List<SavedFileItem>>(
                        stream: _stream,
                        builder: (context, snap) {
                          if (!snap.hasData) {
                            return const Center(
                              child: M3ExpressiveShapeLoader(
                                size: 48,
                                showContainer: false,
                              ),
                            );
                          }
                          final allItems = snap.data!;
                          final breadcrumbs = SavedFilesService.breadcrumbsFor(
                            _currentFolderId,
                            allItems,
                          );
                          final visible = _query.isEmpty
                              ? SavedFilesService.sortDriveItems(
                                  allItems
                                      .where(
                                        (e) => e.parentId == _currentFolderId,
                                      )
                                      .toList(),
                                )
                              : SavedFilesService.sortDriveItems(
                                  allItems
                                      .where(
                                        (e) =>
                                            e.name
                                                .toLowerCase()
                                                .contains(_query) ||
                                            e.textContent
                                                .toLowerCase()
                                                .contains(_query),
                                      )
                                      .toList(),
                                );

                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (_currentFolderId != null && _query.isEmpty)
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    0,
                                    20,
                                    10,
                                  ),
                                  child: Row(
                                    children: [
                                      _BreadcrumbChip(
                                        label: 'My Files',
                                        isCurrent: false,
                                        onTap: () => setState(
                                          () => _currentFolderId = null,
                                        ),
                                      ),
                                      for (var i = 0;
                                          i < breadcrumbs.length;
                                          i++) ...[
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 4,
                                          ),
                                          child: Icon(
                                            Icons.chevron_right_rounded,
                                            size: 16,
                                            color: cs.onSurfaceVariant,
                                          ),
                                        ),
                                        _BreadcrumbChip(
                                          label: breadcrumbs[i].name,
                                          isCurrent: i == breadcrumbs.length - 1,
                                          onTap: i == breadcrumbs.length - 1
                                              ? null
                                              : () => setState(
                                                    () => _currentFolderId =
                                                        breadcrumbs[i].id,
                                                  ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              Expanded(
                                child: visible.isEmpty
                                    ? const _SheetEmptyState(
                                        icon: Icons.folder_copy_outlined,
                                        title: 'Nothing here',
                                        subtitle:
                                            'Save files or notes in Saved Files to send them quickly.',
                                      )
                                    : ListView.separated(
                                        controller: scrollCtrl,
                                        padding: const EdgeInsets.fromLTRB(
                                          20,
                                          2,
                                          20,
                                          24,
                                        ),
                                        itemCount: visible.length,
                                        separatorBuilder: (_, _) =>
                                            const SizedBox(height: 8),
                                        itemBuilder: (_, idx) {
                                          final entry = visible[idx];
                                          return Material(
                                            color: Colors.transparent,
                                            child: InkWell(
                                              onTap: () {
                                                if (entry.isFolder) {
                                                  _searchController.clear();
                                                  setState(() {
                                                    _query = '';
                                                    _currentFolderId = entry.id;
                                                  });
                                                  return;
                                                }
                                                Navigator.pop(ctx, entry);
                                              },
                                              borderRadius:
                                                  BorderRadius.circular(16),
                                              child: Ink(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 14,
                                                  vertical: 11,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: cs.surfaceContainer,
                                                  borderRadius:
                                                      BorderRadius.circular(16),
                                                ),
                                                child: Row(
                                                  children: [
                                                    Icon(
                                                      entry.isFolder
                                                          ? Icons.folder_rounded
                                                          : (entry.isNote
                                                              ? Icons
                                                                  .notes_rounded
                                                              : iconForFileExtension(
                                                                  entry
                                                                      .fileExtension,
                                                                )),
                                                      color: entry.isFolder
                                                          ? cs.primary
                                                          : cs.onSurfaceVariant,
                                                      size: 22,
                                                    ),
                                                    const SizedBox(width: 12),
                                                    Expanded(
                                                      child: Column(
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .start,
                                                        children: [
                                                          Text(
                                                            entry.name,
                                                            style: GoogleFonts
                                                                .inter(
                                                              fontSize: 14,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w600,
                                                              color:
                                                                  cs.onSurface,
                                                            ),
                                                          ),
                                                          Text(
                                                            entry.isFolder
                                                                ? 'Folder'
                                                                : [
                                                                    entry
                                                                        .resolvedExtension,
                                                                    if (entry
                                                                        .formattedSize
                                                                        .isNotEmpty)
                                                                      entry
                                                                          .formattedSize,
                                                                  ].join(' · '),
                                                            style: GoogleFonts
                                                                .inter(
                                                              fontSize: 11.5,
                                                              color: cs
                                                                  .onSurfaceVariant,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                    Icon(
                                                      entry.isFolder
                                                          ? Icons
                                                              .chevron_right_rounded
                                                          : Icons.send_rounded,
                                                      size: 19,
                                                      color: entry.isFolder
                                                          ? cs.onSurfaceVariant
                                                          : cs.primary,
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SheetEmptyState extends StatelessWidget {
  const _SheetEmptyState({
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
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 36,
              color: cs.onSurfaceVariant.withValues(alpha: 0.7),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                color: cs.onSurfaceVariant,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 14),
              TextButton(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Displays detailed metadata for a saved file, note, or folder.
Future<void> showSavedItemMetadataSheet({
  required BuildContext context,
  required SavedFileItem item,
  required List<SavedFileItem> allItems,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _SavedItemMetadataSheet(
      item: item,
      allItems: allItems,
    ),
  );
}

class _SavedItemMetadataSheet extends StatefulWidget {
  const _SavedItemMetadataSheet({
    required this.item,
    required this.allItems,
  });

  final SavedFileItem item;
  final List<SavedFileItem> allItems;

  @override
  State<_SavedItemMetadataSheet> createState() =>
      _SavedItemMetadataSheetState();
}

class _SavedItemMetadataSheetState extends State<_SavedItemMetadataSheet> {
  String? _copiedKey;
  Timer? _copyResetTimer;

  @override
  void dispose() {
    _copyResetTimer?.cancel();
    super.dispose();
  }

  void _copyValue(String key, String value) {
    HapticFeedback.selectionClick();
    Clipboard.setData(ClipboardData(text: value));
    _copyResetTimer?.cancel();
    setState(() => _copiedKey = key);
    _copyResetTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) {
        setState(() => _copiedKey = null);
      }
    });
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  static String _formatWithCommas(int number) {
    final s = number.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) {
        buf.write(',');
      }
      buf.write(s[i]);
    }
    return buf.toString();
  }

  List<_MetadataField> _buildFields() {
    final item = widget.item;
    final allItems = widget.allItems;
    final breadcrumbs = SavedFilesService.breadcrumbsFor(
      item.parentId,
      allItems,
    );
    final locationPath = breadcrumbs.isEmpty
        ? 'My Files'
        : 'My Files / ${breadcrumbs.map((b) => b.name).join(' / ')}';

    final createdFormatted = DateFormat(
      'EEE, MMM d, yyyy · h:mm a',
    ).format(item.createdAt.toLocal());
    final createdRelative = formatRelativeTimeShort(item.createdAt);

    final fields = <_MetadataField>[
      _MetadataField(
        key: 'name',
        icon: Icons.badge_outlined,
        label: 'Full name',
        value: item.name,
        copyable: true,
      ),
    ];

    if (item.isFolder) {
      final directCount =
          allItems.where((e) => e.parentId == item.id).length;
      final descendantIds = SavedFilesService.collectDescendantIds(
        allItems,
        item.id,
      );
      final descendants =
          allItems.where((e) => descendantIds.contains(e.id)).toList();
      final fileCount = descendants.where((e) => !e.isFolder).length;
      final subfolderCount = descendants.where((e) => e.isFolder).length;
      final totalBytes = descendants.fold<int>(
        0,
        (acc, e) => acc + (e.sizeBytes ?? 0),
      );

      fields.add(
        const _MetadataField(
          key: 'type',
          icon: Icons.category_outlined,
          label: 'Type',
          value: 'Folder',
        ),
      );
      fields.add(
        _MetadataField(
          key: 'contents',
          icon: Icons.folder_copy_outlined,
          label: 'Contents',
          value: descendants.isEmpty
              ? 'Empty folder'
              : '$directCount direct · ${descendants.length} total ($fileCount ${fileCount == 1 ? 'file' : 'files'}, $subfolderCount ${subfolderCount == 1 ? 'folder' : 'folders'})',
        ),
      );
      if (totalBytes > 0) {
        fields.add(
          _MetadataField(
            key: 'size',
            icon: Icons.data_usage_rounded,
            label: 'Total size',
            value:
                '${_formatBytes(totalBytes)} (${_formatWithCommas(totalBytes)} bytes)',
          ),
        );
      }
    } else if (item.isNote) {
      final chars = item.textContent.length;
      final trimmed = item.textContent.trim();
      final words =
          trimmed.isEmpty ? 0 : trimmed.split(RegExp(r'\s+')).length;
      final lines =
          item.textContent.isEmpty ? 0 : '\n'.allMatches(item.textContent).length + 1;

      fields.add(
        const _MetadataField(
          key: 'type',
          icon: Icons.category_outlined,
          label: 'Type',
          value: 'Saved Note / Link',
        ),
      );
      fields.add(
        _MetadataField(
          key: 'length',
          icon: Icons.subject_rounded,
          label: 'Length',
          value:
              '$chars ${chars == 1 ? 'char' : 'chars'} · $words ${words == 1 ? 'word' : 'words'} · $lines ${lines == 1 ? 'line' : 'lines'}',
        ),
      );
    } else {
      final ext = item.resolvedExtension;
      final mimeLookupName = item.name.contains('.')
          ? item.name
          : (item.fileExtension != null && item.fileExtension!.trim().isNotEmpty
              ? 'file.${item.fileExtension!.trim()}'
              : item.name);
      final mimeType = DeviceDownloadService.inferMimeType(mimeLookupName);

      fields.add(
        _MetadataField(
          key: 'type',
          icon: Icons.category_outlined,
          label: 'Format',
          value: '$ext File',
        ),
      );
      fields.add(
        _MetadataField(
          key: 'mime',
          icon: Icons.code_rounded,
          label: 'MIME type',
          value: mimeType,
        ),
      );
      final sizeLabel = (item.sizeBytes != null && item.sizeBytes! > 0)
          ? '${item.formattedSize} (${_formatWithCommas(item.sizeBytes!)} bytes)'
          : 'Unknown';
      fields.add(
        _MetadataField(
          key: 'size',
          icon: Icons.data_usage_rounded,
          label: 'Size',
          value: sizeLabel,
        ),
      );
    }

    fields.add(
      _MetadataField(
        key: 'location',
        icon: Icons.folder_outlined,
        label: 'Location',
        value: locationPath,
        copyable: true,
      ),
    );

    if (item.sourceDevice.trim().isNotEmpty) {
      fields.add(
        _MetadataField(
          key: 'device',
          icon: Icons.devices_rounded,
          label: item.isFolder || item.isNote ? 'Created on' : 'Uploaded from',
          value: item.sourceDevice.trim(),
        ),
      );
    }

    fields.add(
      _MetadataField(
        key: 'created',
        icon: Icons.schedule_rounded,
        label: 'Created',
        value: '$createdFormatted ($createdRelative)',
      ),
    );

    if (item.hasFile && item.fileUrl != null && item.fileUrl!.trim().isNotEmpty) {
      fields.add(
        _MetadataField(
          key: 'url',
          icon: Icons.link_rounded,
          label: 'File URL',
          value: item.fileUrl!.trim(),
          copyable: true,
        ),
      );
    }

    fields.add(
      _MetadataField(
        key: 'id',
        icon: Icons.fingerprint_rounded,
        label: 'Item ID',
        value: item.id,
        copyable: true,
      ),
    );

    return fields;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final item = widget.item;
    final fields = _buildFields();
    final headerTitle = item.isFolder
        ? 'Folder metadata'
        : (item.isNote ? 'Note metadata' : 'File metadata');
    final allSummary = fields.map((f) => '${f.label}: ${f.value}').join('\n');

    return Center(
      heightFactor: 1.0,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 560,
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
        child: Material(
          color: cs.surfaceContainerLow,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewPaddingOf(context).bottom + 16,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 10),
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: cs.outlineVariant.withValues(alpha: 0.7),
                      borderRadius: M3Shapes.fullRadius,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (item.isImage && item.hasFile)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: CachedNetworkImage(
                              imageUrl: item.fileUrl!,
                              fit: BoxFit.cover,
                              placeholder: (_, _) =>
                                  Container(color: cs.surfaceContainerHigh),
                              errorWidget: (_, _, _) => Container(
                                color: cs.tertiaryContainer,
                                child: Icon(
                                  Icons.image_rounded,
                                  color: cs.onTertiaryContainer,
                                  size: 20,
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: item.isFolder || item.isNote
                                ? cs.primaryContainer
                                : cs.secondaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            item.isFolder
                                ? Icons.folder_rounded
                                : (item.isNote
                                    ? Icons.notes_rounded
                                    : iconForFileExtension(item.fileExtension)),
                            size: 21,
                            color: item.isFolder || item.isNote
                                ? cs.onPrimaryContainer
                                : cs.onSecondaryContainer,
                          ),
                        ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              headerTitle,
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: cs.primary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.name,
                              style: GoogleFonts.inter(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                color: cs.onSurface,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        tooltip: 'Close',
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                    child: Container(
                      decoration: BoxDecoration(
                        color: cs.surfaceContainer,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < fields.length; i++) ...[
                            if (i > 0)
                              Divider(
                                height: 1,
                                indent: 48,
                                endIndent: 16,
                                color: cs.outlineVariant.withValues(alpha: 0.35),
                              ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Icon(
                                      fields[i].icon,
                                      size: 18,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          fields[i].label,
                                          style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: cs.onSurfaceVariant,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        SelectableText(
                                          fields[i].value,
                                          style: GoogleFonts.inter(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w500,
                                            color: cs.onSurface,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (fields[i].copyable)
                                    IconButton(
                                      onPressed: () => _copyValue(
                                        fields[i].key,
                                        fields[i].value,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      constraints: const BoxConstraints(
                                        minWidth: 32,
                                        minHeight: 32,
                                      ),
                                      padding: EdgeInsets.zero,
                                      tooltip: 'Copy ${fields[i].label}',
                                      icon: Icon(
                                        _copiedKey == fields[i].key
                                            ? Icons.check_rounded
                                            : Icons.copy_rounded,
                                        size: 16,
                                        color: _copiedKey == fields[i].key
                                            ? cs.primary
                                            : cs.onSurfaceVariant,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                  child: FilledButton.tonalIcon(
                    onPressed: () => _copyValue('all', allSummary),
                    icon: Icon(
                      _copiedKey == 'all'
                          ? Icons.check_rounded
                          : Icons.copy_all_rounded,
                      size: 18,
                    ),
                    label: Text(
                      _copiedKey == 'all'
                          ? 'Copied all metadata'
                          : 'Copy all metadata',
                      style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                    ),
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MetadataField {
  const _MetadataField({
    required this.key,
    required this.icon,
    required this.label,
    required this.value,
    this.copyable = false,
  });

  final String key;
  final IconData icon;
  final String label;
  final String value;
  final bool copyable;
}

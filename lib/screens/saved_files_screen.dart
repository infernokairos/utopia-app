import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/saved_file_model.dart';
import '../services/device_download_service.dart';
import '../services/file_upload_service.dart';
import '../services/pdf_preview_service.dart';
import '../services/saved_files_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/academics_widgets.dart'
    show formatRelativeTimeShort, iconForFileExtension;
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/minimal_media_viewers.dart';
import '../widgets/saved_files_sheets.dart';
import '../widgets/utopia_snackbar.dart';

/// Simple, cross-device Saved Files vault (with Google Drive-style folders,
/// rename, move, and direct friend chat sharing).
class SavedFilesScreen extends StatefulWidget {
  const SavedFilesScreen({
    super.key,
    this.initialItemsOverride,
    this.onRefreshOverride,
    this.onRegisterBackHandler,
    this.onCreateFolderOverride,
    this.onRenameItemOverride,
    this.onMoveItemOverride,
    this.onDeleteItemOverride,
    this.friendsStreamOverride,
    this.onSendToFriendOverride,
    this.onPickFilesOverride,
    this.onUploadFileOverride,
  });

  /// Optional test override to render deterministically without Firebase.
  final List<SavedFileItem>? initialItemsOverride;

  /// Optional test override for manual/pull-to-refresh reload.
  final Future<List<SavedFileItem>> Function()? onRefreshOverride;

  /// Optional back-handler registration for desktop shell navigation.
  final void Function(bool Function()?)? onRegisterBackHandler;

  /// Optional test overrides for folder/item mutations & friend sharing.
  final Future<SavedFileItem> Function(String name, String? parentId)?
      onCreateFolderOverride;
  final Future<void> Function(SavedFileItem item, String newName)?
      onRenameItemOverride;
  final Future<void> Function(SavedFileItem item, String? targetFolderId)?
      onMoveItemOverride;
  final Future<void> Function(SavedFileItem item)? onDeleteItemOverride;
  final Stream<List<Map<String, dynamic>>>? friendsStreamOverride;
  final Future<void> Function(
    String otherUid,
    String otherName,
    List<SavedFileItem> items,
  )? onSendToFriendOverride;
  final Future<MultiPickResult> Function()? onPickFilesOverride;
  final Future<SavedFileItem> Function(
    PickedFileData picked, {
    String? parentId,
    void Function(double progress)? onProgress,
  })? onUploadFileOverride;

  @override
  State<SavedFilesScreen> createState() => _SavedFilesScreenState();
}

class _SavedFilesScreenState extends State<SavedFilesScreen>
    with WidgetsBindingObserver {
  final _service = SavedFilesService.instance;
  final _downloadService = DeviceDownloadService.instance;
  final _searchController = TextEditingController();

  List<SavedFileItem> _items = const [];
  StreamSubscription<List<SavedFileItem>>? _streamSub;
  bool _isInitialLoading = true;
  bool _isRefreshing = false;
  bool _hasReceivedData = false;
  String? _loadError;
  int _syncEpoch = 0;

  String? _currentFolderId;
  bool _isUploading = false;
  double _uploadProgress = 0.0;
  String _uploadingName = '';
  int _uploadIndex = 0;
  int _uploadTotal = 0;
  final Map<String, double> _downloadProgress = {};
  String _query = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.onRegisterBackHandler?.call(_handleBackStep);
    _searchController.addListener(() {
      if (mounted) {
        setState(() => _query = _searchController.text.trim().toLowerCase());
      }
    });

    if (widget.initialItemsOverride != null) {
      _items = SavedFilesService.sortDriveItems(widget.initialItemsOverride!);
      _isInitialLoading = false;
      _hasReceivedData = true;
    } else {
      _subscribeToFiles();
      unawaited(_syncFromServer(silent: true));
    }
  }

  @override
  void didUpdateWidget(covariant SavedFilesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onRegisterBackHandler != oldWidget.onRegisterBackHandler) {
      oldWidget.onRegisterBackHandler?.call(null);
      widget.onRegisterBackHandler?.call(_handleBackStep);
    }
    if (widget.initialItemsOverride != oldWidget.initialItemsOverride) {
      if (widget.initialItemsOverride != null) {
        _streamSub?.cancel();
        _streamSub = null;
        setState(() {
          _items = SavedFilesService.sortDriveItems(
            widget.initialItemsOverride!,
          );
          _isInitialLoading = false;
          _hasReceivedData = true;
          _loadError = null;
        });
      } else if (_streamSub == null) {
        setState(() {
          _isInitialLoading = true;
          _hasReceivedData = false;
          _loadError = null;
        });
        _subscribeToFiles();
        unawaited(_syncFromServer(silent: true));
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        widget.initialItemsOverride == null) {
      unawaited(_syncFromServer(silent: true));
    }
  }

  @override
  void dispose() {
    widget.onRegisterBackHandler?.call(null);
    WidgetsBinding.instance.removeObserver(this);
    _streamSub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  bool _handleBackStep() {
    if (_currentFolderId == null) return false;
    final crumbs = SavedFilesService.breadcrumbsFor(_currentFolderId, _items);
    setState(() {
      _currentFolderId =
          crumbs.length > 1 ? crumbs[crumbs.length - 2].id : null;
    });
    return true;
  }

  void _subscribeToFiles() {
    _streamSub?.cancel();
    _streamSub = _service.streamSavedFiles().listen(
      (items) {
        if (!mounted) return;
        setState(() {
          _items = items;
          _ensureValidCurrentFolder();
          _isInitialLoading = false;
          _hasReceivedData = true;
          _loadError = null;
        });
      },
      onError: (Object error, StackTrace _) {
        if (!mounted) return;
        setState(() {
          _isInitialLoading = false;
          if (!_hasReceivedData) {
            _loadError = _friendlyError(error);
          }
        });
      },
    );
  }

  void _ensureValidCurrentFolder() {
    if (_currentFolderId == null) return;
    final exists = _items.any(
      (e) => e.isFolder && e.id == _currentFolderId,
    );
    if (!exists) {
      _currentFolderId = null;
    }
  }

  Future<void> _syncFromServer({bool silent = false}) async {
    final epoch = ++_syncEpoch;
    if (!silent) {
      HapticFeedback.lightImpact();
      if (mounted) {
        setState(() {
          _isRefreshing = true;
          _loadError = null;
        });
      }
      if (widget.initialItemsOverride == null) {
        _subscribeToFiles();
      }
    }

    try {
      final freshItems = widget.onRefreshOverride != null
          ? await widget.onRefreshOverride!()
          : await _service.fetchSavedFiles(forceServer: true);
      if (!mounted || epoch != _syncEpoch) return;
      setState(() {
        _items = SavedFilesService.sortDriveItems(freshItems);
        _ensureValidCurrentFolder();
        _isInitialLoading = false;
        _hasReceivedData = true;
        _loadError = null;
      });
    } catch (e) {
      if (!mounted || epoch != _syncEpoch) return;
      final msg = _friendlyError(e);
      if (!silent) {
        setState(() {
          _isInitialLoading = false;
          if (_items.isEmpty) {
            _loadError = msg;
          }
        });
        showUtopiaSnackBar(
          context,
          message: 'Could not reload: $msg',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted && epoch == _syncEpoch && _isRefreshing) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  String _friendlyError(Object error) {
    if (error is TimeoutException) {
      return 'Connection timed out. Pull down to try again.';
    }
    if (error is FirebaseException) {
      if (error.code == 'unavailable') {
        return 'No internet connection. Pull down to retry.';
      }
      if (error.code == 'permission-denied' ||
          error.code == 'unauthenticated') {
        return 'Session expired. Pull down to retry or sign in again.';
      }
      return error.message?.trim().isNotEmpty == true
          ? error.message!.trim()
          : 'Sync failed (${error.code}).';
    }
    return error.toString().replaceFirst('Exception: ', '');
  }

  Future<void> _pickAndUpload() async {
    if (_isUploading) return;
    try {
      final pickResult = widget.onPickFilesOverride != null
          ? await widget.onPickFilesOverride!()
          : await _service.pickFiles();
      final files = pickResult.files;
      if (files.isEmpty || !mounted) return;

      final total = files.length;
      final errors = <String>[...pickResult.errors];
      var uploadedCount = 0;
      String? lastUploadedName;

      for (var i = 0; i < total; i++) {
        if (!mounted) return;
        final picked = files[i];
        setState(() {
          _isUploading = true;
          _uploadIndex = i + 1;
          _uploadTotal = total;
          _uploadingName = picked.fileName;
          _uploadProgress = (i + 0.02) / total;
        });

        try {
          void handleProgress(double p) {
            if (mounted) {
              setState(() {
                _uploadProgress =
                    ((i + p.clamp(0.0, 1.0)) / total).clamp(0.02, 1.0);
              });
            }
          }

          final uploaded = widget.onUploadFileOverride != null
              ? await widget.onUploadFileOverride!(
                  picked,
                  parentId: _currentFolderId,
                  onProgress: handleProgress,
                )
              : await _service.uploadPickedFile(
                  picked,
                  parentId: _currentFolderId,
                  onProgress: handleProgress,
                );

          if (!mounted) return;
          uploadedCount++;
          lastUploadedName = picked.fileName;
          setState(() {
            if (!_items.any((e) => e.id == uploaded.id)) {
              _items = SavedFilesService.sortDriveItems([uploaded, ..._items]);
            }
            _hasReceivedData = true;
            _loadError = null;
          });
        } catch (e) {
          final msg = e is FileUploadException
              ? e.message
              : e.toString().replaceFirst('Exception: ', '');
          errors.add('"${picked.fileName}": $msg');
        }
      }

      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _uploadingName = '';
        _uploadIndex = 0;
        _uploadTotal = 0;
      });

      if (uploadedCount == 0 && errors.isNotEmpty) {
        showUtopiaSnackBar(
          context,
          message: errors.first,
          tone: UtopiaSnackBarTone.error,
        );
      } else if (uploadedCount > 0 && errors.isNotEmpty) {
        showUtopiaSnackBar(
          context,
          message:
              'Uploaded $uploadedCount ${uploadedCount == 1 ? 'file' : 'files'} (${errors.length} skipped: ${errors.first})',
          tone: UtopiaSnackBarTone.info,
        );
      } else if (uploadedCount == 1 && lastUploadedName != null) {
        showUtopiaSnackBar(
          context,
          message: 'Uploaded "$lastUploadedName"',
          tone: UtopiaSnackBarTone.success,
        );
      } else if (uploadedCount > 1) {
        showUtopiaSnackBar(
          context,
          message: 'Uploaded $uploadedCount files',
          tone: UtopiaSnackBarTone.success,
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _uploadingName = '';
        _uploadIndex = 0;
        _uploadTotal = 0;
      });
      final msg = e is FileUploadException
          ? e.message
          : e.toString().replaceFirst('Exception: ', '');
      showUtopiaSnackBar(
        context,
        message: msg,
        tone: UtopiaSnackBarTone.error,
      );
    }
  }

  Future<void> _openAddNoteDialog() async {
    final textController = TextEditingController();
    final titleController = TextEditingController();
    final savedItem = await showDialog<SavedFileItem?>(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return AlertDialog(
          backgroundColor: cs.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: Text(
            'Send note or link',
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w700,
              fontSize: 18,
            ),
          ),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleController,
                  decoration: InputDecoration(
                    hintText: 'Title (optional)',
                    filled: true,
                    fillColor: cs.surfaceContainer,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: textController,
                  maxLines: 5,
                  minLines: 3,
                  autofocus: true,
                  decoration: InputDecoration(
                    hintText: 'Paste text, code, or a URL...',
                    filled: true,
                    fillColor: cs.surfaceContainer,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (textController.text.trim().isEmpty) return;
                final item = await _service.saveQuickNote(
                  text: textController.text,
                  title: titleController.text,
                  parentId: _currentFolderId,
                );
                if (ctx.mounted) Navigator.pop(ctx, item);
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
    textController.dispose();
    titleController.dispose();

    if (savedItem != null && mounted) {
      setState(() {
        if (!_items.any((e) => e.id == savedItem.id)) {
          _items = SavedFilesService.sortDriveItems([savedItem, ..._items]);
        }
        _hasReceivedData = true;
        _loadError = null;
      });
      showUtopiaSnackBar(
        context,
        message: 'Saved across your devices',
        tone: UtopiaSnackBarTone.success,
      );
    }
  }

  Future<SavedFileItem> _createFolderInternal(
    String name,
    String? parentId,
  ) async {
    final created = widget.onCreateFolderOverride != null
        ? await widget.onCreateFolderOverride!(name, parentId)
        : await _service.createFolder(name: name, parentId: parentId);
    if (mounted) {
      setState(() {
        if (!_items.any((e) => e.id == created.id)) {
          _items = SavedFilesService.sortDriveItems([created, ..._items]);
        }
        _hasReceivedData = true;
        _loadError = null;
      });
    }
    return created;
  }

  Future<void> _openCreateFolderDialog() async {
    final name = await showSavedItemNameDialog(
      context,
      title: 'New folder',
      confirmLabel: 'Create',
      hintText: 'Folder name',
    );
    if (name == null || name.isEmpty || !mounted) return;
    try {
      await _createFolderInternal(name, _currentFolderId);
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Created folder "$name"',
          tone: UtopiaSnackBarTone.success,
        );
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: _friendlyError(e),
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  Future<void> _openRenameDialog(SavedFileItem item) async {
    final newName = await showSavedItemNameDialog(
      context,
      title: item.isFolder ? 'Rename folder' : 'Rename',
      confirmLabel: 'Save',
      initialValue: item.name,
      hintText: 'Enter new name',
      selectBaseName: !item.isFolder && !item.isNote,
    );
    if (newName == null ||
        newName.isEmpty ||
        newName == item.name ||
        !mounted) {
      return;
    }

    try {
      if (widget.onRenameItemOverride != null) {
        await widget.onRenameItemOverride!(item, newName);
      } else {
        await _service.renameItem(id: item.id, newName: newName);
      }
      if (!mounted) return;
      setState(() {
        _items = SavedFilesService.sortDriveItems(
          _items
              .map((e) => e.id == item.id ? e.copyWith(name: newName) : e)
              .toList(),
        );
      });
      showUtopiaSnackBar(
        context,
        message: 'Renamed to "$newName"',
        tone: UtopiaSnackBarTone.success,
      );
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: _friendlyError(e),
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  Future<void> _openMoveSheet(SavedFileItem item) async {
    await showMoveSavedItemSheet(
      context: context,
      item: item,
      allItems: _items,
      onCreateFolder: _createFolderInternal,
      onMove: (targetFolderId) async {
        try {
          if (widget.onMoveItemOverride != null) {
            await widget.onMoveItemOverride!(item, targetFolderId);
          } else {
            await _service.moveItem(
              id: item.id,
              targetFolderId: targetFolderId,
              knownItems: _items,
            );
          }
          if (!mounted) return;
          setState(() {
            _items = SavedFilesService.sortDriveItems(
              _items.map((e) {
                if (e.id != item.id) return e;
                return targetFolderId == null
                    ? e.copyWith(clearParentId: true)
                    : e.copyWith(parentId: targetFolderId);
              }).toList(),
            );
          });
          final targetName = targetFolderId == null
              ? 'My Files'
              : (_items
                      .where((e) => e.id == targetFolderId)
                      .firstOrNull
                      ?.name ??
                  'folder');
          showUtopiaSnackBar(
            context,
            message: 'Moved "${item.name}" to $targetName',
            tone: UtopiaSnackBarTone.success,
          );
        } catch (e) {
          if (mounted) {
            showUtopiaSnackBar(
              context,
              message: _friendlyError(e),
              tone: UtopiaSnackBarTone.error,
            );
          }
          rethrow;
        }
      },
    );
  }

  Future<void> _openShareSheet(SavedFileItem item) async {
    HapticFeedback.selectionClick();
    await showShareSavedItemSheet(
      context: context,
      item: item,
      allItems: _items,
      friendsStreamOverride: widget.friendsStreamOverride,
      onSendToFriendOverride: widget.onSendToFriendOverride,
    );
  }

  Future<void> _openMetadataSheet(SavedFileItem item) async {
    HapticFeedback.selectionClick();
    await showSavedItemMetadataSheet(
      context: context,
      item: item,
      allItems: _items,
    );
  }

  Future<void> _openItemActionsSheet(SavedFileItem item) async {
    HapticFeedback.selectionClick();
    final cs = Theme.of(context).colorScheme;
    final folderChildCount = item.isFolder
        ? _items.where((e) => e.parentId == item.id).length
        : 0;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        Widget actionTile({
          required IconData icon,
          required String label,
          required VoidCallback onTap,
          Color? color,
        }) {
          final resolvedColor = color ?? cs.onSurface;
          return ListTile(
            dense: true,
            leading: Icon(icon, color: resolvedColor, size: 22),
            title: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: resolvedColor,
              ),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            onTap: () {
              Navigator.pop(ctx);
              onTap();
            },
          );
        }

        return Center(
          heightFactor: 1.0,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 520,
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
            ),
            child: Material(
              color: cs.surfaceContainerLow,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(28),
              ),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  12,
                  10,
                  12,
                  MediaQuery.viewPaddingOf(ctx).bottom + 14,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: cs.outlineVariant.withValues(alpha: 0.7),
                        borderRadius: M3Shapes.fullRadius,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
                      child: Row(
                        children: [
                          Icon(
                            item.isFolder
                                ? Icons.folder_rounded
                                : (item.isNote
                                    ? Icons.notes_rounded
                                    : iconForFileExtension(item.fileExtension)),
                            color: cs.primary,
                            size: 22,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.name,
                                  style: GoogleFonts.inter(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: cs.onSurface,
                                  ),
                                ),
                                Text(
                                  item.isFolder
                                      ? '$folderChildCount ${folderChildCount == 1 ? 'item' : 'items'}'
                                      : [
                                          item.resolvedExtension,
                                          if (item.formattedSize.isNotEmpty)
                                            item.formattedSize,
                                        ].join(' · '),
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 8),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            actionTile(
                              icon: item.isFolder
                                  ? Icons.folder_open_rounded
                                  : Icons.open_in_new_rounded,
                              label: item.isFolder ? 'Open folder' : 'Open',
                              onTap: () => _openItem(item),
                            ),
                            actionTile(
                              icon: Icons.send_rounded,
                              label: item.isFolder
                                  ? 'Share contents to friend'
                                  : 'Share to friend',
                              onTap: () => _openShareSheet(item),
                            ),
                            actionTile(
                              icon: Icons.drive_file_rename_outline_rounded,
                              label: 'Rename',
                              onTap: () => _openRenameDialog(item),
                            ),
                            actionTile(
                              icon: Icons.drive_file_move_outlined,
                              label: 'Move to folder',
                              onTap: () => _openMoveSheet(item),
                            ),
                            if (item.hasFile)
                              actionTile(
                                icon: Icons.download_rounded,
                                label: 'Download',
                                onTap: () => _downloadToDevice(item),
                              )
                            else if (item.isNote)
                              actionTile(
                                icon: Icons.copy_rounded,
                                label: 'Copy note',
                                onTap: () => _copyNote(item),
                              ),
                            actionTile(
                              icon: Icons.info_outline_rounded,
                              label: 'Metadata',
                              onTap: () => _openMetadataSheet(item),
                            ),
                            actionTile(
                              icon: Icons.delete_outline_rounded,
                              label: 'Delete',
                              color: cs.error,
                              onTap: () => _confirmDelete(item),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _copyNote(SavedFileItem item) {
    HapticFeedback.selectionClick();
    Clipboard.setData(ClipboardData(text: item.textContent));
    showUtopiaSnackBar(
      context,
      message: 'Copied to clipboard',
      tone: UtopiaSnackBarTone.info,
    );
  }

  Future<void> _downloadToDevice(
    SavedFileItem item, {
    bool openAfter = false,
  }) async {
    if (!item.hasFile || _downloadProgress.containsKey(item.id)) return;
    setState(() => _downloadProgress[item.id] = 0.05);

    try {
      final res = await _downloadService.downloadToUtopiaDownloads(
        url: item.fileUrl!,
        fileName: item.name,
        onProgress: (p) {
          if (mounted) setState(() => _downloadProgress[item.id] = p);
        },
      );

      if (!mounted) return;
      setState(() => _downloadProgress.remove(item.id));

      showUtopiaSnackBar(
        context,
        message: res.isWebDownload
            ? 'Downloading "${res.fileName}"...'
            : 'Saved to ${res.displayPath}',
        tone: UtopiaSnackBarTone.success,
      );

      if (openAfter && !kIsWeb && res.filePath != null) {
        await OpenFilex.open(res.filePath!);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _downloadProgress.remove(item.id));
      showUtopiaSnackBar(
        context,
        message: 'Download failed: $e',
        tone: UtopiaSnackBarTone.error,
      );
    }
  }

  Future<void> _openItem(SavedFileItem item) async {
    if (item.isFolder) {
      HapticFeedback.selectionClick();
      if (_query.isNotEmpty) {
        _searchController.clear();
      }
      setState(() {
        _query = '';
        _currentFolderId = item.id;
      });
      return;
    }

    if (item.isNote) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => MinimalMarkdownReaderScreen(
            title: item.name,
            subtitle: item.sourceDevice.isNotEmpty
                ? 'From ${item.sourceDevice}'
                : 'Saved note',
            markdown: item.textContent,
          ),
        ),
      );
      return;
    }

    if (!item.hasFile) return;

    if (item.isImage) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => MinimalImageViewerScreen(
            title: item.name,
            networkUrl: item.fileUrl,
          ),
        ),
      );
      return;
    }

    if (item.isPdf && PdfPreviewService.instance.isNativePdfSupported) {
      final localPath = await PdfPreviewService.instance.resolveLocalPdfPath(
        remoteUrl: item.fileUrl,
      );
      if (!mounted) return;
      if (localPath != null) {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => MinimalPdfViewerScreen(
              title: item.name,
              localPdfPath: localPath,
              remoteUrl: item.fileUrl,
              onOpenExternal: () => OpenFilex.open(localPath),
            ),
          ),
        );
        return;
      }
    }

    if (kIsWeb) {
      final uri = Uri.tryParse(item.fileUrl!);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      return;
    }

    await _downloadToDevice(item, openAfter: true);
  }

  Future<void> _confirmDelete(SavedFileItem item) async {
    final cs = Theme.of(context).colorScheme;
    final descendants = item.isFolder
        ? SavedFilesService.collectDescendantIds(_items, item.id)
        : const <String>{};
    final descCount = descendants.length;
    final prompt = item.isFolder
        ? (descCount > 0
            ? 'Delete folder "${item.name}" and its $descCount ${descCount == 1 ? 'item' : 'items'} inside?'
            : 'Delete empty folder "${item.name}"?')
        : 'Delete "${item.name}" from Saved Files?';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(item.isFolder ? 'Delete folder?' : 'Remove item?'),
        content: Text(prompt),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: cs.error,
              foregroundColor: cs.onError,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    if (widget.onDeleteItemOverride != null) {
      await widget.onDeleteItemOverride!(item);
    } else {
      await _service.deleteItem(item.id, knownItems: _items);
    }

    if (mounted) {
      final idsToRemove = <String>{item.id, ...descendants};
      setState(() {
        _items = _items.where((e) => !idsToRemove.contains(e.id)).toList();
        if (_currentFolderId != null && idsToRemove.contains(_currentFolderId)) {
          _currentFolderId = null;
        }
      });
      showUtopiaSnackBar(
        context,
        message: 'Removed "${item.name}"',
        tone: UtopiaSnackBarTone.info,
      );
    }
  }

  String? _folderNameFor(String? folderId, Map<String, SavedFileItem> folderById) {
    if (folderId == null || folderId.isEmpty) return null;
    return folderById[folderId]?.name;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final items = _items;
    final folderById = <String, SavedFileItem>{
      for (final entry in items)
        if (entry.isFolder) entry.id: entry,
    };
    final breadcrumbs =
        SavedFilesService.breadcrumbsFor(_currentFolderId, items);
    final activeFolder =
        _currentFolderId != null ? folderById[_currentFolderId] : null;

    final filtered = _query.isEmpty
        ? SavedFilesService.sortDriveItems(
            items.where((item) {
              if (_currentFolderId == null) {
                return item.parentId == null ||
                    !folderById.containsKey(item.parentId);
              }
              return item.parentId == _currentFolderId;
            }).toList(),
          )
        : SavedFilesService.sortDriveItems(
            items.where((item) {
              return item.name.toLowerCase().contains(_query) ||
                  item.textContent.toLowerCase().contains(_query) ||
                  item.resolvedExtension.toLowerCase().contains(_query);
            }).toList(),
          );

    final childCountsByFolder = <String, int>{};
    for (final entry in items) {
      final pid = entry.parentId;
      if (pid != null && pid.isNotEmpty) {
        childCountsByFolder[pid] = (childCountsByFolder[pid] ?? 0) + 1;
      }
    }

    final canPopRoute = _currentFolderId == null;
    final showHeaderBack =
        _currentFolderId != null || Navigator.canPop(context);

    final subtitleText = activeFolder != null
        ? '${filtered.length} ${filtered.length == 1 ? 'item' : 'items'} in ${activeFolder.name}'
        : (items.isEmpty
            ? 'Send files & notes across your devices'
            : '${items.length} ${items.length == 1 ? 'item' : 'items'} synced');

    return PopScope(
      canPop: canPopRoute,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleBackStep();
        }
      },
      child: Scaffold(
        backgroundColor: cs.surfaceContainerLowest,
        body: SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: RefreshIndicator(
                onRefresh: () => _syncFromServer(silent: false),
                color: cs.primary,
                backgroundColor: cs.surfaceContainerHigh,
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
                  slivers: [
                    // Header
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                if (showHeaderBack) ...[
                                  IconButton(
                                    onPressed: () {
                                      if (!_handleBackStep() &&
                                          Navigator.canPop(context)) {
                                        Navigator.pop(context);
                                      }
                                    },
                                    tooltip: _currentFolderId != null
                                        ? 'Up a folder'
                                        : 'Back',
                                    icon: const Icon(Icons.arrow_back_rounded),
                                    color: cs.onSurface,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                  ),
                                  const SizedBox(width: 12),
                                ],
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerLeft,
                                        child: Text.rich(
                                          TextSpan(
                                            text: 'saved files',
                                            style: GoogleFonts.inter(
                                              color: cs.onSurface,
                                              fontSize: 32,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: -1.2,
                                            ),
                                            children: [
                                              TextSpan(
                                                text: '.',
                                                style: TextStyle(
                                                  color: cs.primary,
                                                ),
                                              ),
                                            ],
                                          ),
                                          maxLines: 1,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        subtitleText,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.inter(
                                          color: cs.onSurfaceVariant,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  onPressed: _isRefreshing
                                      ? null
                                      : () => _syncFromServer(silent: false),
                                  tooltip: 'Reload',
                                  icon: _isRefreshing
                                      ? SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: cs.primary,
                                          ),
                                        )
                                      : Icon(
                                          Icons.refresh_rounded,
                                          color: cs.onSurfaceVariant,
                                        ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final showFolderLabel =
                                    constraints.maxWidth >= 420;
                                final horizontalBtnPad =
                                    constraints.maxWidth < 360 ? 10.0 : 14.0;
                                return Row(
                                  children: [
                                    Expanded(
                                      child: FilledButton.icon(
                                        onPressed: _isUploading
                                            ? null
                                            : _pickAndUpload,
                                        icon: const Icon(
                                          Icons.upload_file_rounded,
                                          size: 18,
                                        ),
                                        label: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            'Send Files',
                                            maxLines: 1,
                                            style: GoogleFonts.inter(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 13.5,
                                            ),
                                          ),
                                        ),
                                        style: FilledButton.styleFrom(
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              14,
                                            ),
                                          ),
                                          padding: EdgeInsets.symmetric(
                                            horizontal: horizontalBtnPad,
                                            vertical: 12,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: FilledButton.tonalIcon(
                                        onPressed: _isUploading
                                            ? null
                                            : _openAddNoteDialog,
                                        icon: const Icon(
                                          Icons.note_add_outlined,
                                          size: 18,
                                        ),
                                        label: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            'Note / Link',
                                            maxLines: 1,
                                            style: GoogleFonts.inter(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 13.5,
                                            ),
                                          ),
                                        ),
                                        style: FilledButton.styleFrom(
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              14,
                                            ),
                                          ),
                                          padding: EdgeInsets.symmetric(
                                            horizontal: horizontalBtnPad,
                                            vertical: 12,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    if (showFolderLabel)
                                      Tooltip(
                                        message: 'New folder',
                                        child: FilledButton.tonalIcon(
                                          onPressed: _isUploading
                                              ? null
                                              : _openCreateFolderDialog,
                                          icon: const Icon(
                                            Icons.create_new_folder_outlined,
                                            size: 18,
                                          ),
                                          label: Text(
                                            'Folder',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: GoogleFonts.inter(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 13.5,
                                            ),
                                          ),
                                          style: FilledButton.styleFrom(
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 14,
                                              vertical: 12,
                                            ),
                                          ),
                                        ),
                                      )
                                    else
                                      IconButton.filledTonal(
                                        onPressed: _isUploading
                                            ? null
                                            : _openCreateFolderDialog,
                                        tooltip: 'New folder',
                                        style: IconButton.styleFrom(
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              14,
                                            ),
                                          ),
                                          minimumSize: const Size(44, 44),
                                        ),
                                        icon: const Icon(
                                          Icons.create_new_folder_outlined,
                                          size: 20,
                                        ),
                                      ),
                                  ],
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Upload Progress Banner
                    if (_isUploading)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                          child: Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainer,
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _uploadTotal > 1
                                      ? 'Uploading $_uploadIndex/$_uploadTotal · $_uploadingName (${(_uploadProgress * 100).round()}%)'
                                      : 'Uploading $_uploadingName (${(_uploadProgress * 100).round()}%)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: cs.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                M3ExpressiveWavyProgress(
                                  progress: _uploadProgress,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),

                    // Search Pill (shown when there are items)
                    if (items.isNotEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                          child: Container(
                            height: 46,
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHigh,
                              borderRadius: M3Shapes.fullRadius,
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.search_rounded,
                                  size: 19,
                                  color: cs.onSurfaceVariant,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    controller: _searchController,
                                    style: GoogleFonts.inter(
                                      color: cs.onSurface,
                                      fontSize: 14,
                                    ),
                                    decoration: InputDecoration(
                                      hintText: 'Search saved files...',
                                      hintStyle: GoogleFonts.inter(
                                        color: cs.onSurfaceVariant.withValues(
                                          alpha: 0.7,
                                        ),
                                        fontSize: 13.5,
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
                                if (_query.isNotEmpty)
                                  GestureDetector(
                                    onTap: () => _searchController.clear(),
                                    child: Icon(
                                      Icons.close_rounded,
                                      size: 17,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),

                    // Drive-style folder breadcrumb trail
                    if (_currentFolderId != null && _query.isEmpty)
                      SliverToBoxAdapter(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                          child: Row(
                            children: [
                              _FolderCrumbChip(
                                label: 'My Files',
                                isCurrent: false,
                                onTap: () =>
                                    setState(() => _currentFolderId = null),
                              ),
                              for (var i = 0; i < breadcrumbs.length; i++) ...[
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
                                _FolderCrumbChip(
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
                      ),

                    if (_isInitialLoading &&
                        widget.initialItemsOverride == null &&
                        items.isEmpty)
                      const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: M3ExpressiveShapeLoader(size: 64),
                        ),
                      )
                    else if (_loadError != null && items.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(32),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 64,
                                  height: 64,
                                  decoration: BoxDecoration(
                                    color: cs.errorContainer,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Icon(
                                    Icons.cloud_off_rounded,
                                    size: 30,
                                    color: cs.onErrorContainer,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  'Could not sync saved files',
                                  style: GoogleFonts.inter(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    color: cs.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  _loadError!,
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    color: cs.onSurfaceVariant,
                                    height: 1.45,
                                  ),
                                ),
                                const SizedBox(height: 20),
                                FilledButton.icon(
                                  onPressed: _isRefreshing
                                      ? null
                                      : () => _syncFromServer(silent: false),
                                  icon: const Icon(Icons.refresh_rounded, size: 18),
                                  label: const Text('Retry'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    else if (filtered.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(32),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 64,
                                  height: 64,
                                  decoration: BoxDecoration(
                                    color: cs.surfaceContainer,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Icon(
                                    _currentFolderId != null && _query.isEmpty
                                        ? Icons.folder_open_rounded
                                        : Icons.folder_copy_outlined,
                                    size: 30,
                                    color: cs.primary,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  _query.isNotEmpty
                                      ? 'No matching files'
                                      : (_currentFolderId != null
                                          ? 'Empty folder'
                                          : 'No saved files yet'),
                                  style: GoogleFonts.inter(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    color: cs.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  _query.isNotEmpty
                                      ? 'Try a different search term.'
                                      : (_currentFolderId != null
                                          ? 'Upload a file, add a note, or create a subfolder here.'
                                          : 'Upload a file here and access or download it from any phone or browser.'),
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    color: cs.onSurfaceVariant,
                                    height: 1.45,
                                  ),
                                ),
                                if (_query.isEmpty) ...[
                                  const SizedBox(height: 20),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 10,
                                    alignment: WrapAlignment.center,
                                    children: [
                                      FilledButton.icon(
                                        onPressed: _pickAndUpload,
                                        icon: const Icon(
                                          Icons.upload_file_rounded,
                                          size: 18,
                                        ),
                                        label: Text(
                                          _currentFolderId != null
                                              ? 'Upload here'
                                              : 'Send first file',
                                        ),
                                      ),
                                      FilledButton.tonalIcon(
                                        onPressed: _openCreateFolderDialog,
                                        icon: const Icon(
                                          Icons.create_new_folder_outlined,
                                          size: 18,
                                        ),
                                        label: const Text('New folder'),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      )
                    else
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 36),
                        sliver: SliverList.separated(
                          itemCount: filtered.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            final item = filtered[index];
                            final dlProgress = _downloadProgress[item.id];
                            final locationLabel = _query.isNotEmpty
                                ? _folderNameFor(item.parentId, folderById)
                                : null;
                            return _SavedFileTile(
                              item: item,
                              folderItemCount: childCountsByFolder[item.id] ?? 0,
                              locationLabel: locationLabel,
                              downloadProgress: dlProgress,
                              onTap: () => _openItem(item),
                              onLongPress: () => _openItemActionsSheet(item),
                              onMore: () => _openItemActionsSheet(item),
                              onShare: () => _openShareSheet(item),
                              onDownload: item.hasFile
                                  ? () => _downloadToDevice(item)
                                  : null,
                              onCopyNote:
                                  item.isNote ? () => _copyNote(item) : null,
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FolderCrumbChip extends StatelessWidget {
  const _FolderCrumbChip({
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

class _SavedFileTile extends StatelessWidget {
  const _SavedFileTile({
    required this.item,
    required this.folderItemCount,
    this.locationLabel,
    required this.downloadProgress,
    required this.onTap,
    required this.onLongPress,
    required this.onMore,
    required this.onShare,
    required this.onDownload,
    required this.onCopyNote,
  });

  final SavedFileItem item;
  final int folderItemCount;
  final String? locationLabel;
  final double? downloadProgress;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onMore;
  final VoidCallback onShare;
  final VoidCallback? onDownload;
  final VoidCallback? onCopyNote;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final metaParts = item.isFolder
        ? <String>[
            folderItemCount == 0
                ? 'Empty folder'
                : '$folderItemCount ${folderItemCount == 1 ? 'item' : 'items'}',
            if (locationLabel != null) 'in $locationLabel',
            formatRelativeTimeShort(item.createdAt),
          ]
        : <String>[
            item.resolvedExtension,
            if (item.formattedSize.isNotEmpty) item.formattedSize,
            if (locationLabel != null) 'in $locationLabel',
            if (item.sourceDevice.isNotEmpty) item.sourceDevice,
            formatRelativeTimeShort(item.createdAt),
          ];

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(18),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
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
                      item.name,
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.isNote && item.textContent.isNotEmpty
                          ? '${item.textContent.replaceAll('\n', ' ')}${locationLabel != null ? ' · in $locationLabel' : ''} · ${formatRelativeTimeShort(item.createdAt)}'
                          : metaParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              if (downloadProgress != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      value: downloadProgress! > 0.05 ? downloadProgress : null,
                      strokeWidth: 2.4,
                      color: cs.primary,
                    ),
                  ),
                )
              else if (onDownload != null)
                IconButton(
                  onPressed: onDownload,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  padding: EdgeInsets.zero,
                  tooltip: kIsWeb ? 'Download' : 'Download to /Downloads/Utopia',
                  icon: Icon(
                    Icons.download_rounded,
                    size: 20,
                    color: cs.primary,
                  ),
                )
              else if (onCopyNote != null)
                IconButton(
                  onPressed: onCopyNote,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  padding: EdgeInsets.zero,
                  tooltip: 'Copy note',
                  icon: Icon(
                    Icons.copy_rounded,
                    size: 19,
                    color: cs.primary,
                  ),
                ),
              IconButton(
                onPressed: onShare,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                padding: EdgeInsets.zero,
                tooltip: 'Share to friend',
                icon: Icon(
                  Icons.send_rounded,
                  size: 18,
                  color: cs.onSurfaceVariant,
                ),
              ),
              IconButton(
                onPressed: onMore,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                padding: EdgeInsets.zero,
                tooltip: 'More actions',
                icon: Icon(
                  Icons.more_vert_rounded,
                  size: 20,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

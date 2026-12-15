import 'package:cached_network_image/cached_network_image.dart';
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
import '../widgets/utopia_snackbar.dart';

/// Simple, cross-device Saved Files vault for sending files and quick notes
/// between phones and college lab PCs / web browsers.
class SavedFilesScreen extends StatefulWidget {
  const SavedFilesScreen({
    super.key,
    this.initialItemsOverride,
  });

  /// Optional test override to render deterministically without Firebase.
  final List<SavedFileItem>? initialItemsOverride;

  @override
  State<SavedFilesScreen> createState() => _SavedFilesScreenState();
}

class _SavedFilesScreenState extends State<SavedFilesScreen> {
  final _service = SavedFilesService.instance;
  final _downloadService = DeviceDownloadService.instance;
  final _searchController = TextEditingController();

  bool _isUploading = false;
  double _uploadProgress = 0.0;
  String _uploadingName = '';
  final Map<String, double> _downloadProgress = {};
  String _query = '';

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      if (mounted) {
        setState(() => _query = _searchController.text.trim().toLowerCase());
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _pickAndUpload() async {
    if (_isUploading) return;
    try {
      final picked = await _service.pickFile();
      if (picked == null || !mounted) return;

      setState(() {
        _isUploading = true;
        _uploadProgress = 0.02;
        _uploadingName = picked.fileName;
      });

      await _service.uploadPickedFile(
        picked,
        onProgress: (p) {
          if (mounted) setState(() => _uploadProgress = p);
        },
      );

      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _uploadingName = '';
      });
      showUtopiaSnackBar(
        context,
        message: 'Uploaded "${picked.fileName}"',
        tone: UtopiaSnackBarTone.success,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _uploadingName = '';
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
    final saved = await showDialog<bool>(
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
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (textController.text.trim().isEmpty) return;
                await _service.saveQuickNote(
                  text: textController.text,
                  title: titleController.text,
                );
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
    textController.dispose();
    titleController.dispose();

    if (saved == true && mounted) {
      showUtopiaSnackBar(
        context,
        message: 'Saved across your devices',
        tone: UtopiaSnackBarTone.success,
      );
    }
  }

  Future<void> _downloadToDevice(SavedFileItem item, {bool openAfter = false}) async {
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove item?'),
        content: Text('Delete "${item.name}" from Saved Files?'),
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
    await _service.deleteItem(item.id);
    if (mounted) {
      showUtopiaSnackBar(
        context,
        message: 'Removed "${item.name}"',
        tone: UtopiaSnackBarTone.info,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final stream = widget.initialItemsOverride != null
        ? Stream<List<SavedFileItem>>.value(widget.initialItemsOverride!)
        : _service.streamSavedFiles();

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: StreamBuilder<List<SavedFileItem>>(
              stream: stream,
              builder: (context, snapshot) {
                final items = snapshot.data ?? const <SavedFileItem>[];
                final filtered = _query.isEmpty
                    ? items
                    : items.where((item) {
                        return item.name.toLowerCase().contains(_query) ||
                            item.textContent.toLowerCase().contains(_query) ||
                            item.resolvedExtension.toLowerCase().contains(_query);
                      }).toList();

                return CustomScrollView(
                  physics: const BouncingScrollPhysics(),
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
                                if (Navigator.canPop(context)) ...[
                                  IconButton(
                                    onPressed: () => Navigator.pop(context),
                                    icon: const Icon(Icons.arrow_back_rounded),
                                    color: cs.onSurface,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                  ),
                                  const SizedBox(width: 12),
                                ],
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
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
                                                style: TextStyle(color: cs.primary),
                                              ),
                                            ],
                                          ),
                                          maxLines: 1,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        items.isEmpty
                                            ? 'Send files & notes across your devices'
                                            : '${items.length} ${items.length == 1 ? 'item' : 'items'} synced',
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
                              ],
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  child: FilledButton.icon(
                                    onPressed: _isUploading ? null : _pickAndUpload,
                                    icon: const Icon(Icons.upload_file_rounded, size: 18),
                                    label: Text(
                                      'Send File',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    style: FilledButton.styleFrom(
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 12,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                FilledButton.tonalIcon(
                                  onPressed: _isUploading ? null : _openAddNoteDialog,
                                  icon: const Icon(Icons.note_add_outlined, size: 18),
                                  label: Text(
                                    'Note / Link',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.inter(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                  style: FilledButton.styleFrom(
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 12,
                                    ),
                                  ),
                                ),
                              ],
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
                                  'Uploading $_uploadingName (${(_uploadProgress * 100).round()}%)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: cs.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                M3ExpressiveWavyProgress(progress: _uploadProgress),
                              ],
                            ),
                          ),
                        ),
                      ),

                    // Search Pill (shown when there are items)
                    if (items.isNotEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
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
                                        color: cs.onSurfaceVariant.withValues(alpha: 0.7),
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

                    if (snapshot.connectionState == ConnectionState.waiting &&
                        widget.initialItemsOverride == null &&
                        items.isEmpty)
                      const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: M3ExpressiveShapeLoader(size: 64),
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
                                    Icons.folder_copy_outlined,
                                    size: 30,
                                    color: cs.primary,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  items.isEmpty
                                      ? 'No saved files yet'
                                      : 'No matching files',
                                  style: GoogleFonts.inter(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    color: cs.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  items.isEmpty
                                      ? 'Upload a file here and access or download it from any phone or browser.'
                                      : 'Try a different search term.',
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    color: cs.onSurfaceVariant,
                                    height: 1.45,
                                  ),
                                ),
                                if (items.isEmpty) ...[
                                  const SizedBox(height: 20),
                                  FilledButton.icon(
                                    onPressed: _pickAndUpload,
                                    icon: const Icon(Icons.upload_file_rounded, size: 18),
                                    label: const Text('Send first file'),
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
                            return _SavedFileTile(
                              item: item,
                              downloadProgress: dlProgress,
                              onTap: () => _openItem(item),
                              onDownload: item.hasFile
                                  ? () => _downloadToDevice(item)
                                  : null,
                              onCopyNote: item.isNote
                                  ? () {
                                      HapticFeedback.selectionClick();
                                      Clipboard.setData(
                                        ClipboardData(text: item.textContent),
                                      );
                                      showUtopiaSnackBar(
                                        context,
                                        message: 'Copied to clipboard',
                                        tone: UtopiaSnackBarTone.info,
                                      );
                                    }
                                  : null,
                              onDelete: () => _confirmDelete(item),
                            );
                          },
                        ),
                      ),
                  ],
                );
              },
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
    required this.downloadProgress,
    required this.onTap,
    required this.onDownload,
    required this.onCopyNote,
    required this.onDelete,
  });

  final SavedFileItem item;
  final double? downloadProgress;
  final VoidCallback onTap;
  final VoidCallback? onDownload;
  final VoidCallback? onCopyNote;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final metaParts = <String>[
      item.resolvedExtension,
      if (item.formattedSize.isNotEmpty) item.formattedSize,
      if (item.sourceDevice.isNotEmpty) item.sourceDevice,
      formatRelativeTimeShort(item.createdAt),
    ];

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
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
                      placeholder: (_, _) => Container(color: cs.surfaceContainerHigh),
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
                    color: item.isNote
                        ? cs.primaryContainer
                        : cs.secondaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    item.isNote
                        ? Icons.notes_rounded
                        : iconForFileExtension(item.fileExtension),
                    size: 21,
                    color: item.isNote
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
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.isNote && item.textContent.isNotEmpty
                          ? '${item.textContent.replaceAll('\n', ' ')} · ${formatRelativeTimeShort(item.createdAt)}'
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
              const SizedBox(width: 6),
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
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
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
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                  padding: EdgeInsets.zero,
                  tooltip: 'Copy note',
                  icon: Icon(
                    Icons.copy_rounded,
                    size: 19,
                    color: cs.primary,
                  ),
                ),
              IconButton(
                onPressed: onDelete,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                padding: EdgeInsets.zero,
                tooltip: 'Delete',
                icon: Icon(
                  Icons.delete_outline_rounded,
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

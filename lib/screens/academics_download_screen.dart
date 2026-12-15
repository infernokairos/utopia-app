import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:open_filex/open_filex.dart';

import '../models/academic_resource_model.dart';
import '../services/academics_offline_service.dart';
import '../services/academics_service.dart';
import '../services/device_download_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/academics_widgets.dart';
import '../widgets/app_motion.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/utopia_snackbar.dart';
import 'academic_resource_detail_screen.dart';

enum _DownloadScope { thisSemester, allSemesters }

/// Dedicated Download Center for saving all Academic files locally for offline use.
class AcademicsDownloadScreen extends StatefulWidget {
  final String universityId;
  final String branch;
  final int activeSemester;
  final bool isOfflineMode;
  final bool autoStartDownload;

  const AcademicsDownloadScreen({
    super.key,
    required this.universityId,
    required this.branch,
    required this.activeSemester,
    required this.isOfflineMode,
    this.autoStartDownload = false,
  });

  @override
  State<AcademicsDownloadScreen> createState() =>
      _AcademicsDownloadScreenState();
}

class _AcademicsDownloadScreenState extends State<AcademicsDownloadScreen> {
  final _offline = AcademicsOfflineService.instance;
  final _service = AcademicsService.instance;

  _DownloadScope _scope = _DownloadScope.thisSemester;
  bool _loading = true;
  bool _isBatchDownloading = false;
  bool _cancelled = false;
  CancelToken? _activeCancelToken;

  List<AcademicResource> _items = [];
  final Map<String, double> _itemProgress = {};
  final Set<String> _failedIds = {};
  String _statusMessage = '';
  int _completedInBatch = 0;
  int _totalInBatch = 0;
  int _totalBytesCached = 0;

  @override
  void initState() {
    super.initState();
    _loadResources();
  }

  @override
  void dispose() {
    _cancelled = true;
    _activeCancelToken?.cancel('Screen closed');
    super.dispose();
  }

  Future<void> _loadResources() async {
    setState(() => _loading = true);
    try {
      final semFilter =
          _scope == _DownloadScope.thisSemester ? widget.activeSemester : null;

      List<AcademicResource> list;
      if (widget.isOfflineMode) {
        list = await _offline.getDownloadedResources(
          universityId: widget.universityId,
          branch: widget.branch,
          semester: semFilter,
        );
      } else {
        list = await _service.fetchVisibleResources(
          universityId: widget.universityId,
          branch: widget.branch,
          semester: semFilter,
        );
      }

      final bytes = await _offline.getTotalDownloadedBytes();
      if (!mounted) return;
      setState(() {
        _items = list;
        _totalBytesCached = bytes;
        _loading = false;
      });

      if (widget.autoStartDownload &&
          !widget.isOfflineMode &&
          !_isBatchDownloading &&
          _items.any((e) => !e.isDownloadedLocally)) {
        await _downloadAll();
      } else if (widget.autoStartDownload &&
          !widget.isOfflineMode &&
          _items.isNotEmpty &&
          _items.every((e) => e.isDownloadedLocally)) {
        await _offline.setPairOfflineEnabled(
          widget.universityId,
          widget.branch,
          widget.activeSemester,
          true,
        );
      }
    } catch (e) {
      if (!mounted) return;
      final fallback = await _offline.getDownloadedResources(
        universityId: widget.universityId,
        branch: widget.branch,
        semester: _scope == _DownloadScope.thisSemester
            ? widget.activeSemester
            : null,
      );
      final bytes = await _offline.getTotalDownloadedBytes();
      if (!mounted) return;
      setState(() {
        _items = fallback;
        _totalBytesCached = bytes;
        _loading = false;
      });
    }
  }

  Future<void> _downloadAll() async {
    if (widget.isOfflineMode || _isBatchDownloading) return;
    final pending = _items.where((r) => !r.isDownloadedLocally).toList();
    if (pending.isEmpty) {
      await _offline.setPairOfflineEnabled(
        widget.universityId,
        widget.branch,
        widget.activeSemester,
        true,
      );
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'All resources are already saved locally.',
          tone: UtopiaSnackBarTone.success,
        );
      }
      return;
    }

    setState(() {
      _isBatchDownloading = true;
      _cancelled = false;
      _failedIds.clear();
      _completedInBatch = 0;
      _totalInBatch = pending.length;
      _statusMessage = 'Starting offline sync...';
    });

    for (int i = 0; i < pending.length; i++) {
      if (_cancelled || !mounted) break;
      final item = pending[i];
      _activeCancelToken = CancelToken();

      setState(() {
        _statusMessage = 'Downloading "${item.title}"...';
        _itemProgress[item.id] = 0.05;
      });

      try {
        final local = await _offline.downloadResourceLocally(
          item,
          cancelToken: _activeCancelToken,
          onProgress: (p) {
            if (mounted) {
              setState(() => _itemProgress[item.id] = p);
            }
          },
        );
        if (!mounted) break;
        final idx = _items.indexWhere((e) => e.id == item.id);
        setState(() {
          if (idx >= 0) _items[idx] = local;
          _itemProgress.remove(item.id);
          _completedInBatch = i + 1;
        });
      } catch (e) {
        if (_cancelled) break;
        if (mounted) {
          setState(() {
            _itemProgress.remove(item.id);
            _failedIds.add(item.id);
            _completedInBatch = i + 1;
          });
        }
      }
    }

    if (!_cancelled && _scope == _DownloadScope.thisSemester) {
      await _offline.setPairOfflineEnabled(
        widget.universityId,
        widget.branch,
        widget.activeSemester,
        true,
      );
    } else if (!_cancelled && _scope == _DownloadScope.allSemesters) {
      for (int s = 1; s <= 8; s++) {
        await _offline.setPairOfflineEnabled(
          widget.universityId,
          widget.branch,
          s,
          true,
        );
      }
    }

    final bytes = await _offline.getTotalDownloadedBytes();
    if (!mounted) return;
    setState(() {
      _isBatchDownloading = false;
      _activeCancelToken = null;
      _totalBytesCached = bytes;
      _statusMessage = _cancelled ? 'Download paused' : 'All synced locally';
    });

    if (!_cancelled) {
      showUtopiaSnackBar(
        context,
        message: _failedIds.isEmpty
            ? 'All files downloaded for offline access!'
            : 'Completed with ${_failedIds.length} failed item(s).',
        tone: _failedIds.isEmpty
            ? UtopiaSnackBarTone.success
            : UtopiaSnackBarTone.info,
      );
    }
  }

  void _cancelDownload() {
    setState(() {
      _cancelled = true;
      _statusMessage = 'Cancelling...';
    });
    _activeCancelToken?.cancel('Cancelled by user');
  }

  Future<void> _saveItemToDeviceDownloads(AcademicResource item) async {
    if (!item.hasAttachmentFile) return;
    final targetName = item.fileName?.trim().isNotEmpty == true
        ? item.fileName!.trim()
        : '${item.title.trim()}.${item.resolvedExtension.toLowerCase()}';
    final hasLocal = !kIsWeb &&
        item.localFilePath != null &&
        item.localFilePath!.isNotEmpty &&
        File(item.localFilePath!).existsSync();

    setState(() {
      _failedIds.remove(item.id);
      _itemProgress[item.id] = 0.05;
    });
    try {
      final res = await DeviceDownloadService.instance.downloadToUtopiaDownloads(
        url: item.fileUrl!,
        fileName: targetName,
        localCachedPath: hasLocal ? item.localFilePath : null,
        onProgress: (p) {
          if (mounted) setState(() => _itemProgress[item.id] = p);
        },
      );
      if (!mounted) return;
      setState(() => _itemProgress.remove(item.id));
      showUtopiaSnackBar(
        context,
        message: res.isWebDownload
            ? 'Downloading "${res.fileName}"...'
            : 'Saved to ${res.displayPath}',
        tone: UtopiaSnackBarTone.success,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _itemProgress.remove(item.id);
        _failedIds.add(item.id);
      });
      showUtopiaSnackBar(
        context,
        message: 'Download failed: $e',
        tone: UtopiaSnackBarTone.error,
      );
    }
  }

  Future<void> _downloadSingle(AcademicResource item) async {
    if (widget.isOfflineMode) return;
    setState(() {
      _failedIds.remove(item.id);
      _itemProgress[item.id] = 0.05;
    });
    try {
      final local = await _offline.downloadResourceLocally(
        item,
        onProgress: (p) {
          if (mounted) setState(() => _itemProgress[item.id] = p);
        },
      );
      final bytes = await _offline.getTotalDownloadedBytes();
      if (!mounted) return;
      final idx = _items.indexWhere((e) => e.id == item.id);
      setState(() {
        if (idx >= 0) _items[idx] = local;
        _itemProgress.remove(item.id);
        _totalBytesCached = bytes;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _itemProgress.remove(item.id);
          _failedIds.add(item.id);
        });
      }
    }
  }

  Future<void> _removeSingle(AcademicResource item) async {
    await _offline.removeDownloadedResource(item.id);
    final bytes = await _offline.getTotalDownloadedBytes();
    if (!mounted) return;
    setState(() {
      if (widget.isOfflineMode) {
        _items.removeWhere((e) => e.id == item.id);
      } else {
        final idx = _items.indexWhere((e) => e.id == item.id);
        if (idx >= 0) {
          _items[idx] = AcademicResource.fromMap({
            ...item.toJsonMap(),
            'localFilePath': null,
            'isDownloadedLocally': false,
            'downloadedAt': null,
          });
        }
      }
      _totalBytesCached = bytes;
    });
  }

  Future<void> _clearScopeCache() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear offline downloads?'),
        content: Text(
          _scope == _DownloadScope.thisSemester
              ? 'Remove locally downloaded files for ${widget.branch} Sem ${widget.activeSemester}?'
              : 'Remove all locally downloaded Academic files from this device?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    if (_scope == _DownloadScope.thisSemester) {
      await _offline.clearForBranchSemester(
        widget.universityId,
        widget.branch,
        widget.activeSemester,
      );
    } else {
      await _offline.clearAllDownloads();
    }
    await _loadResources();
  }

  Future<void> _openItem(AcademicResource item) async {
    if (!kIsWeb &&
        item.hasAttachmentFile &&
        !item.isImageAttachment &&
        !item.isPdfAttachment &&
        item.localFilePath != null &&
        File(item.localFilePath!).existsSync()) {
      await OpenFilex.open(item.localFilePath!);
      return;
    }

    await Navigator.push(
      context,
      buildForwardRoute(
        AcademicResourceDetailScreen(
          resource: item,
          isOfflineMode: widget.isOfflineMode,
        ),
      ),
    );
    if (mounted) _loadResources();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final downloadedCount = _items.where((r) => r.isDownloadedLocally).length;
    final totalCount = _items.length;
    final allDownloaded = totalCount > 0 && downloadedCount == totalCount;
    final batchFraction =
        _totalInBatch == 0 ? 0.0 : (_completedInBatch / _totalInBatch);

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: cs.surfaceContainerLowest,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(
          'Offline Downloads',
          style: GoogleFonts.inter(
            fontSize: 19,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
            color: cs.onSurface,
          ),
        ),
        actions: [
          if (downloadedCount > 0 && !_isBatchDownloading)
            IconButton(
              onPressed: _clearScopeCache,
              tooltip: 'Clear local files',
              icon: Icon(Icons.delete_sweep_outlined, color: cs.onSurfaceVariant),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width >= 820 ? 920 : 720,
            ),
            child: Column(
              children: [
                // ── Scope Toggle & Hero Summary ──
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: Column(
                    children: [
                      // Scope Switcher (This Sem vs All 8 Sems)
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainer,
                          borderRadius: M3Shapes.fullRadius,
                        ),
                        child: Row(
                          children: [
                            _ScopeTab(
                              label: 'Sem ${widget.activeSemester}',
                              selected: _scope == _DownloadScope.thisSemester,
                              onTap: _isBatchDownloading
                                  ? null
                                  : () {
                                      HapticFeedback.selectionClick();
                                      setState(
                                        () => _scope =
                                            _DownloadScope.thisSemester,
                                      );
                                      _loadResources();
                                    },
                            ),
                            _ScopeTab(
                              label: 'All 8 Semesters',
                              selected: _scope == _DownloadScope.allSemesters,
                              onTap: _isBatchDownloading
                                  ? null
                                  : () {
                                      HapticFeedback.selectionClick();
                                      setState(
                                        () => _scope =
                                            _DownloadScope.allSemesters,
                                      );
                                      _loadResources();
                                    },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Hero Tonal Status Card
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: allDownloaded
                              ? cs.primaryContainer
                              : cs.surfaceContainer,
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                if (_isBatchDownloading)
                                  const M3ExpressiveShapeLoader(size: 46)
                                else
                                  Container(
                                    width: 46,
                                    height: 46,
                                    decoration: BoxDecoration(
                                      color: allDownloaded
                                          ? cs.primary
                                          : cs.primaryContainer,
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Icon(
                                      allDownloaded
                                          ? Icons.offline_pin_rounded
                                          : Icons.download_for_offline_rounded,
                                      color: allDownloaded
                                          ? cs.onPrimary
                                          : cs.onPrimaryContainer,
                                      size: 24,
                                    ),
                                  ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        widget.branch,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: allDownloaded
                                              ? cs.onPrimaryContainer
                                                  .withValues(alpha: 0.8)
                                              : cs.onSurfaceVariant,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        widget.isOfflineMode
                                            ? '$downloadedCount files saved locally'
                                            : '$downloadedCount of $totalCount available locally',
                                        style: GoogleFonts.inter(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: -0.3,
                                          color: allDownloaded
                                              ? cs.onPrimaryContainer
                                              : cs.onSurface,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: allDownloaded
                                        ? cs.onPrimaryContainer
                                            .withValues(alpha: 0.12)
                                        : cs.surfaceContainerHigh,
                                    borderRadius: M3Shapes.fullRadius,
                                  ),
                                  child: Text(
                                    AcademicsOfflineService.formatBytes(
                                      _totalBytesCached,
                                    ),
                                    style: GoogleFonts.inter(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: allDownloaded
                                          ? cs.onPrimaryContainer
                                          : cs.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),

                            if (_isBatchDownloading) ...[
                              const SizedBox(height: 16),
                              M3ExpressiveWavyProgress(
                                progress: batchFraction,
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      _statusMessage,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '$_completedInBatch/$_totalInBatch',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: cs.primary,
                                    ),
                                  ),
                                ],
                              ),
                            ],

                            if (!widget.isOfflineMode) ...[
                              const SizedBox(height: 16),
                              SizedBox(
                                width: double.infinity,
                                height: 48,
                                child: _isBatchDownloading
                                    ? OutlinedButton.icon(
                                        onPressed: _cancelDownload,
                                        icon: const Icon(Icons.stop_rounded,
                                            size: 18),
                                        label: const Text('Stop Downloading'),
                                        style: OutlinedButton.styleFrom(
                                          shape: const StadiumBorder(),
                                        ),
                                      )
                                    : FilledButton.icon(
                                        onPressed:
                                            totalCount == 0 || allDownloaded
                                                ? null
                                                : _downloadAll,
                                        icon: Icon(
                                          allDownloaded
                                              ? Icons.check_circle_rounded
                                              : Icons.download_rounded,
                                          size: 19,
                                        ),
                                        label: Text(
                                          allDownloaded
                                              ? 'All Files Available Offline'
                                              : 'Download All for Local Access',
                                          style: GoogleFonts.inter(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        style: FilledButton.styleFrom(
                                          shape: const StadiumBorder(),
                                        ),
                                      ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // ── Resource Queue List ──
                Expanded(
                  child: _loading
                      ? const Center(
                          child: M3ExpressiveShapeLoader(
                            size: 64,
                            label: 'Checking local files...',
                          ),
                        )
                      : _items.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(32),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      widget.isOfflineMode
                                          ? Icons.offline_bolt_outlined
                                          : Icons.folder_open_rounded,
                                      size: 48,
                                      color: cs.onSurfaceVariant
                                          .withValues(alpha: 0.5),
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      widget.isOfflineMode
                                          ? 'No downloaded files in this scope'
                                          : 'No resources found to download',
                                      style: GoogleFonts.inter(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                        color: cs.onSurface,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      widget.isOfflineMode
                                          ? 'Download resources while online to access them here without internet.'
                                          : 'Upload notes or files first, then download them for offline study.',
                                      textAlign: TextAlign.center,
                                      style: GoogleFonts.inter(
                                        fontSize: 13,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                              itemCount: _items.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 10),
                              itemBuilder: (context, index) {
                                final item = _items[index];
                                final progress = _itemProgress[item.id];
                                final isDownloadingItem = progress != null;
                                final isFailed = _failedIds.contains(item.id);
                                final (bg, fg) =
                                    colorsForAcademicType(cs, item.type);

                                return M3Pressable(
                                  onTap: () => _openItem(item),
                                  child: Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: cs.surfaceContainer,
                                      borderRadius: BorderRadius.circular(18),
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 42,
                                          height: 42,
                                          decoration: BoxDecoration(
                                            color: bg,
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                          child: Icon(
                                            iconForAcademicResource(item),
                                            color: fg,
                                            size: 21,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                item.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: GoogleFonts.inter(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w700,
                                                  color: cs.onSurface,
                                                ),
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                [
                                                  'Sem ${item.semester}',
                                                  item.resolvedExtension,
                                                  if (item.formattedSize
                                                      .isNotEmpty)
                                                    item.formattedSize,
                                                  if (item.isDownloadedLocally)
                                                    'Available offline'
                                                  else if (isFailed)
                                                    'Failed — tap retry'
                                                  else if (isDownloadingItem)
                                                    '${(progress * 100).round()}%'
                                                  else
                                                    'Not downloaded',
                                                ].join(' • '),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: GoogleFonts.inter(
                                                  fontSize: 12,
                                                  color: isFailed
                                                      ? cs.error
                                                      : item.isDownloadedLocally
                                                          ? cs.primary
                                                          : cs.onSurfaceVariant,
                                                ),
                                              ),
                                              if (isDownloadingItem) ...[
                                                const SizedBox(height: 6),
                                                M3ExpressiveWavyProgress(
                                                  progress: progress,
                                                  height: 8,
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        if (isDownloadingItem)
                                          const M3ExpressiveShapeLoader(
                                            size: 28,
                                            showContainer: false,
                                          )
                                        else if (item.isDownloadedLocally)
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              if (item.hasAttachmentFile)
                                                IconButton(
                                                  onPressed: () =>
                                                      _saveItemToDeviceDownloads(
                                                          item),
                                                  tooltip: kIsWeb
                                                      ? 'Download file'
                                                      : 'Save to /Downloads/Utopia',
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  constraints:
                                                      const BoxConstraints(
                                                    minWidth: 32,
                                                    minHeight: 32,
                                                  ),
                                                  padding: EdgeInsets.zero,
                                                  icon: Icon(
                                                    Icons.save_alt_rounded,
                                                    size: 18,
                                                    color: cs.primary,
                                                  ),
                                                ),
                                              Icon(
                                                Icons.check_circle_rounded,
                                                color: cs.primary,
                                                size: 19,
                                              ),
                                              IconButton(
                                                onPressed: () =>
                                                    _removeSingle(item),
                                                tooltip: 'Remove local copy',
                                                visualDensity:
                                                    VisualDensity.compact,
                                                constraints:
                                                    const BoxConstraints(
                                                  minWidth: 32,
                                                  minHeight: 32,
                                                ),
                                                padding: EdgeInsets.zero,
                                                icon: Icon(
                                                  Icons.close_rounded,
                                                  size: 18,
                                                  color: cs.onSurfaceVariant,
                                                ),
                                              ),
                                            ],
                                          )
                                        else if (!widget.isOfflineMode)
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              if (item.hasAttachmentFile)
                                                IconButton(
                                                  onPressed: () =>
                                                      _saveItemToDeviceDownloads(
                                                          item),
                                                  tooltip: kIsWeb
                                                      ? 'Download file'
                                                      : 'Save to /Downloads/Utopia',
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  constraints:
                                                      const BoxConstraints(
                                                    minWidth: 32,
                                                    minHeight: 32,
                                                  ),
                                                  padding: EdgeInsets.zero,
                                                  icon: Icon(
                                                    Icons.save_alt_rounded,
                                                    size: 18,
                                                    color: cs.onSurfaceVariant,
                                                  ),
                                                ),
                                              IconButton(
                                                onPressed: () =>
                                                    _downloadSingle(item),
                                                visualDensity:
                                                    VisualDensity.compact,
                                                constraints:
                                                    const BoxConstraints(
                                                  minWidth: 32,
                                                  minHeight: 32,
                                                ),
                                                padding: EdgeInsets.zero,
                                                tooltip: isFailed
                                                    ? 'Retry download'
                                                    : 'Save offline',
                                                icon: Icon(
                                                  isFailed
                                                      ? Icons.refresh_rounded
                                                      : Icons.download_rounded,
                                                  color: isFailed
                                                      ? cs.error
                                                      : cs.primary,
                                                ),
                                              ),
                                            ],
                                          ),
                                      ],
                                    ),
                                  ),
                                );
                              },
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

class _ScopeTab extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  const _ScopeTab({
    required this.label,
    required this.selected,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected ? cs.primaryContainer : Colors.transparent,
            borderRadius: M3Shapes.fullRadius,
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
              color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

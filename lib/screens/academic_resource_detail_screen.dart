import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';

import '../main.dart';
import '../models/academic_resource_model.dart';
import '../services/academics_offline_service.dart';
import '../services/academics_service.dart';
import '../services/chat_service.dart';
import '../services/follow_service.dart';
import '../services/pdf_preview_service.dart';
import '../services/role_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/academics_widgets.dart';
import '../widgets/app_motion.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/minimal_media_viewers.dart';
import '../widgets/utopia_snackbar.dart';
import 'academics_screen.dart';
import 'academics_upload_screen.dart';
import 'profile_screen.dart' show kBTechBranches;
import 'user_profile_screen.dart';

/// Distraction-free M3 Expressive viewer for any academic resource.
/// Works seamlessly offline for downloaded files, images, and text notes.
class AcademicResourceDetailScreen extends StatefulWidget {
  final AcademicResource resource;
  final bool isOfflineMode;

  const AcademicResourceDetailScreen({
    super.key,
    required this.resource,
    required this.isOfflineMode,
  });

  @override
  State<AcademicResourceDetailScreen> createState() =>
      _AcademicResourceDetailScreenState();
}

class _AcademicResourceDetailScreenState
    extends State<AcademicResourceDetailScreen> {
  late AcademicResource _resource;
  bool _isDownloading = false;
  double _downloadProgress = 0.0;
  bool _isSuperUser = false;
  bool _didUpdate = false;
  bool _idCopied = false;
  Timer? _idCopiedTimer;

  @override
  void initState() {
    super.initState();
    _resource = widget.resource;
    if (!widget.isOfflineMode) {
      RoleService().isSuperUser().then((v) {
        if (mounted) setState(() => _isSuperUser = v);
      });
    }
  }

  @override
  void dispose() {
    _idCopiedTimer?.cancel();
    super.dispose();
  }

  Future<void> _copyResourceId() async {
    await Clipboard.setData(ClipboardData(text: _resource.id));
    HapticFeedback.selectionClick();
    _idCopiedTimer?.cancel();
    if (mounted) {
      setState(() => _idCopied = true);
      showUtopiaSnackBar(
        context,
        message: 'File ID copied — search it in Academics to open.',
        tone: UtopiaSnackBarTone.info,
      );
    }
    _idCopiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _idCopied = false);
    });
  }

  bool get _hasLocalFileOnDisk {
    if (kIsWeb) return false;
    final path = _resource.localFilePath;
    if (path == null || path.isEmpty) return false;
    return File(path).existsSync();
  }

  Future<void> _downloadForOffline() async {
    if (_isDownloading || widget.isOfflineMode) return;
    setState(() {
      _isDownloading = true;
      _downloadProgress = 0.05;
    });

    try {
      final updated = await AcademicsOfflineService.instance
          .downloadResourceLocally(
        _resource,
        onProgress: (p) {
          if (mounted) setState(() => _downloadProgress = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _resource = updated;
        _isDownloading = false;
      });
      showUtopiaSnackBar(
        context,
        message: 'Saved for offline access',
        tone: UtopiaSnackBarTone.success,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _isDownloading = false);
        showUtopiaSnackBar(
          context,
          message: 'Download failed: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  Future<void> _removeOffline() async {
    await AcademicsOfflineService.instance.removeDownloadedResource(_resource.id);
    if (!mounted) return;
    setState(() {
      _resource = AcademicResource.fromMap({
        ..._resource.toJsonMap(),
        'localFilePath': null,
        'isDownloadedLocally': false,
        'downloadedAt': null,
      });
    });
    showUtopiaSnackBar(
      context,
      message: 'Removed from device storage',
      tone: UtopiaSnackBarTone.info,
    );
  }

  Future<void> _openAttachment() async {
    if (_resource.isImageAttachment) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => MinimalImageViewerScreen(
            title: _resource.title,
            localFilePath: _resource.localFilePath,
            networkUrl: widget.isOfflineMode ? null : _resource.fileUrl,
          ),
        ),
      );
      return;
    }

    if (_resource.isPdfAttachment &&
        (PdfPreviewService.instance.isNativePdfSupported ||
            (!kIsWeb &&
                (Platform.isIOS || Platform.isMacOS) &&
                !widget.isOfflineMode &&
                _resource.hasAttachmentFile))) {
      final path = await PdfPreviewService.instance.resolveLocalPdfPath(
        localPath: _resource.localFilePath,
        remoteUrl: widget.isOfflineMode ? null : _resource.fileUrl,
      );
      if (!mounted) return;
      final remoteUrl = widget.isOfflineMode ? null : _resource.fileUrl;
      if (path != null || (remoteUrl != null && remoteUrl.trim().isNotEmpty)) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => MinimalPdfViewerScreen(
              title: _resource.title,
              localPdfPath: path ?? '',
              remoteUrl: remoteUrl,
              onOpenExternal: path != null ? () => OpenFilex.open(path) : null,
            ),
          ),
        );
        return;
      }
    }

    if (_hasLocalFileOnDisk) {
      await OpenFilex.open(_resource.localFilePath!);
      return;
    }

    if (kIsWeb && _resource.hasAttachmentFile) {
      final uri = Uri.tryParse(_resource.fileUrl!);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      return;
    }

    if (widget.isOfflineMode) {
      showUtopiaSnackBar(
        context,
        message: 'File is not saved locally.',
        tone: UtopiaSnackBarTone.error,
      );
      return;
    }

    // Download locally first so subsequent opens work offline too!
    await _downloadForOffline();
    if (!mounted) return;
    if (_hasLocalFileOnDisk) {
      await AcademicsService.instance.incrementDownloadCount(_resource.id);
      if (!mounted) return;
      if (_resource.isPdfAttachment &&
          PdfPreviewService.instance.isNativePdfSupported) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => MinimalPdfViewerScreen(
              title: _resource.title,
              localPdfPath: _resource.localFilePath!,
              remoteUrl: widget.isOfflineMode ? null : _resource.fileUrl,
              onOpenExternal: () => OpenFilex.open(_resource.localFilePath!),
            ),
          ),
        );
      } else {
        await OpenFilex.open(_resource.localFilePath!);
      }
    }
  }

  void _openUploaderProfile() {
    if (_resource.uploaderUid.trim().isEmpty) return;
    HapticFeedback.selectionClick();
    Navigator.push(
      context,
      buildForwardRoute(
        UserProfileScreen(
          uid: _resource.uploaderUid,
          displayName: _resource.uploaderName,
          photoUrl: _resource.uploaderPhotoUrl,
        ),
      ),
    );
  }

  void _openTagResources(String tag) {
    HapticFeedback.selectionClick();
    Navigator.push(
      context,
      buildForwardRoute(
        AcademicsScreen(
          universityId: _resource.universityId,
          initialBranchOverride: _resource.branch,
          initialSemesterOverride: _resource.semester,
          initialTagOverride: tag,
          initialOfflineOverride: widget.isOfflineMode ? true : null,
        ),
      ),
    );
  }

  Future<void> _openShareSheet() async {
    if (widget.isOfflineMode) return;
    HapticFeedback.selectionClick();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AcademicShareSheet(resource: _resource),
    );
  }

  Future<void> _openReportSheet() async {
    if (widget.isOfflineMode) return;
    final result = await showModalBottomSheet<AcademicReportResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AcademicReportSheet(resource: _resource),
    );
    if (!mounted || result == null) return;

    if (result.alreadyReported) {
      showUtopiaSnackBar(
        context,
        message: 'You already reported this resource.',
        tone: UtopiaSnackBarTone.info,
      );
      return;
    }

    if (result.autoHidden) {
      showUtopiaSnackBar(
        context,
        message:
            'Report submitted. This item reached 5 reports and was auto-hidden for review.',
        tone: UtopiaSnackBarTone.success,
      );
      Navigator.pop(context, true);
    } else {
      showUtopiaSnackBar(
        context,
        message: 'Report submitted (${result.newReportCount}/5).',
        tone: UtopiaSnackBarTone.success,
      );
    }
  }

  Future<void> _openEditScreen() async {
    if (widget.isOfflineMode) return;
    HapticFeedback.selectionClick();
    final updated = await Navigator.push<AcademicResource>(
      context,
      buildForwardRoute(
        AcademicsUploadScreen(
          initialBranch: _resource.branch,
          initialSemester: _resource.semester,
          branches: kBTechBranches,
          universityId: _resource.universityId,
          initialSubject: _resource.subject,
          editingResource: _resource,
        ),
      ),
    );
    if (!mounted || updated == null) return;
    setState(() {
      _resource = updated;
      _didUpdate = true;
    });
    showUtopiaSnackBar(
      context,
      message: 'Changes saved',
      tone: UtopiaSnackBarTone.success,
    );
  }

  Future<void> _confirmDelete() async {
    final cs = Theme.of(context).colorScheme;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete resource?'),
        content: Text(
          'This removes "${_resource.title}" permanently.',
        ),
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

    if (confirm != true) return;
    await AcademicsService.instance.deleteResource(_resource.id);
    if (mounted) {
      showUtopiaSnackBar(
        context,
        message: 'Resource deleted',
        tone: UtopiaSnackBarTone.info,
      );
      Navigator.pop(context, true);
    }
  }

  String get _safeCurrentUid {
    if (widget.isOfflineMode) return '';
    try {
      return FirebaseAuth.instance.currentUser?.uid ?? '';
    } catch (_) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (badgeBg, badgeFg) = colorsForAcademicType(cs, _resource.type);
    final currentUid = _safeCurrentUid;
    final canEdit = !widget.isOfflineMode &&
        currentUid.isNotEmpty &&
        currentUid == _resource.uploaderUid;
    final canDelete = !widget.isOfflineMode &&
        (currentUid == _resource.uploaderUid || _isSuperUser);

    return PopScope(
      canPop: !_didUpdate,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.pop(context, true);
        }
      },
      child: Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: cs.surfaceContainerLowest,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(
          'Sem ${_resource.semester} • ${_resource.branch}',
          style: GoogleFonts.inter(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: cs.onSurfaceVariant,
          ),
        ),
        actions: [
          if (!widget.isOfflineMode) ...[
            if (_isDownloading)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 14),
                child: Center(
                  child: M3ExpressiveShapeLoader(size: 24, showContainer: false),
                ),
              )
            else
              IconButton(
                onPressed: _resource.isDownloadedLocally
                    ? _removeOffline
                    : _downloadForOffline,
                tooltip: _resource.isDownloadedLocally
                    ? 'Saved offline (tap to remove)'
                    : 'Save offline',
                icon: Icon(
                  _resource.isDownloadedLocally
                      ? Icons.offline_pin_rounded
                      : Icons.download_for_offline_outlined,
                  color: _resource.isDownloadedLocally
                      ? cs.primary
                      : cs.onSurfaceVariant,
                ),
              ),
            IconButton(
              onPressed: _openShareSheet,
              tooltip: 'Share via UTOPIA',
              icon: Icon(
                Icons.share_outlined,
                color: cs.onSurfaceVariant,
              ),
            ),
            IconButton(
              onPressed: _openReportSheet,
              tooltip: 'Report resource',
              icon: Icon(
                Icons.flag_outlined,
                color: cs.onSurfaceVariant,
              ),
            ),
            if (canEdit)
              IconButton(
                onPressed: _openEditScreen,
                tooltip: 'Edit resource',
                icon: Icon(
                  Icons.edit_outlined,
                  color: cs.onSurfaceVariant,
                ),
              ),
            if (canDelete)
              IconButton(
                onPressed: _confirmDelete,
                tooltip: 'Delete resource',
                icon: Icon(Icons.delete_outline_rounded, color: cs.error),
              ),
          ],
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 900;
            final hasImagePreview = _resource.isImageAttachment &&
                (_hasLocalFileOnDisk ||
                    (!widget.isOfflineMode && _resource.hasAttachmentFile));
            final hasPdfPreview = _resource.isPdfAttachment &&
                (_hasLocalFileOnDisk ||
                    (!widget.isOfflineMode && _resource.hasAttachmentFile));
            final hasFileCard = _resource.hasAttachmentFile;
            final hasLinkCard = !widget.isOfflineMode &&
                _resource.externalUrl != null &&
                _resource.externalUrl!.isNotEmpty;
            final hasNotes = _resource.description.isNotEmpty;
            final hasMediaOrAttachment =
                hasImagePreview || hasPdfPreview || hasFileCard || hasLinkCard;
            final useSplit = isWide && hasMediaOrAttachment && hasNotes;

            final heroCard = Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          iconForAcademicResource(_resource),
                          color: badgeFg,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                _Badge(
                                  label: _resource.type.label,
                                  bg: badgeBg,
                                  fg: badgeFg,
                                ),
                                if (_resource.subject.isNotEmpty)
                                  _Badge(
                                    label: _resource.subject,
                                    bg: cs.surfaceContainerHigh,
                                    fg: cs.onSurface,
                                  ),
                                if (_resource.isDownloadedLocally)
                                  _Badge(
                                    label: 'Available Offline',
                                    bg: cs.primary.withValues(alpha: 0.14),
                                    fg: cs.primary,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Text(
                                  'By ',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                                Flexible(
                                  child: GestureDetector(
                                    onTap: _resource.uploaderUid.trim().isNotEmpty
                                        ? _openUploaderProfile
                                        : null,
                                    behavior: HitTestBehavior.opaque,
                                    child: Text(
                                      _resource.uploaderName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: _resource.uploaderUid
                                                .trim()
                                                .isNotEmpty
                                            ? cs.primary
                                            : cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ),
                                Text(
                                  ' • ${formatRelativeTimeShort(_resource.createdAt)}',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    _resource.title,
                    style: GoogleFonts.inter(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                      height: 1.24,
                      color: cs.onSurface,
                    ),
                  ),
                  if (_resource.tags.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _resource.tags
                          .map(
                            (tag) => Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () => _openTagResources(tag),
                                borderRadius: M3Shapes.fullRadius,
                                child: Ink(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: cs.surfaceContainerLow,
                                    borderRadius: M3Shapes.fullRadius,
                                  ),
                                  child: Text(
                                    '#$tag',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: cs.primary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: _copyResourceId,
                      borderRadius: BorderRadius.circular(14),
                      child: Ink(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: _idCopied
                              ? cs.primaryContainer.withValues(alpha: 0.72)
                              : cs.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              _idCopied
                                  ? Icons.check_circle_rounded
                                  : Icons.tag_rounded,
                              size: 16,
                              color: _idCopied
                                  ? cs.onPrimaryContainer
                                  : cs.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'File ID: ${_resource.id}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.robotoMono(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: _idCopied
                                      ? cs.onPrimaryContainer
                                      : cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _idCopied
                                      ? Icons.check_rounded
                                      : Icons.copy_rounded,
                                  size: 14,
                                  color: _idCopied
                                      ? cs.onPrimaryContainer
                                      : cs.primary,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  _idCopied ? 'Copied' : 'Copy ID',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: _idCopied
                                        ? cs.onPrimaryContainer
                                        : cs.primary,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );

            final downloadBanner = !_isDownloading
                ? null
                : Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainer,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Downloading for offline access (${(_downloadProgress * 100).round()}%)',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface,
                          ),
                        ),
                        const SizedBox(height: 10),
                        M3ExpressiveWavyProgress(progress: _downloadProgress),
                      ],
                    ),
                  );

            final attachmentWidgets = <Widget>[
              if (hasImagePreview) ...[
                const SizedBox(height: 16),
                ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: Container(
                    color: cs.surfaceContainer,
                    constraints: const BoxConstraints(maxHeight: 420),
                    child: Stack(
                      children: [
                        Center(
                          child: ZoomableImageView(
                            localFilePath: _resource.localFilePath,
                            networkUrl: widget.isOfflineMode
                                ? null
                                : _resource.fileUrl,
                            fit: BoxFit.contain,
                            onSingleTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => MinimalImageViewerScreen(
                                  title: _resource.title,
                                  localFilePath: _resource.localFilePath,
                                  networkUrl: widget.isOfflineMode
                                      ? null
                                      : _resource.fileUrl,
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 10,
                          right: 10,
                          child: IconButton.filledTonal(
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => MinimalImageViewerScreen(
                                  title: _resource.title,
                                  localFilePath: _resource.localFilePath,
                                  networkUrl: widget.isOfflineMode
                                      ? null
                                      : _resource.fileUrl,
                                ),
                              ),
                            ),
                            tooltip: 'Expand image',
                            icon: const Icon(
                              Icons.open_in_full_rounded,
                              size: 17,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (hasPdfPreview) ...[
                const SizedBox(height: 16),
                MinimalPdfPreviewCard(
                  title: _resource.title,
                  localFilePath: _resource.localFilePath,
                  remoteUrl: widget.isOfflineMode ? null : _resource.fileUrl,
                  isOfflineMode: widget.isOfflineMode,
                  onOpenExternal: _hasLocalFileOnDisk
                      ? () => OpenFilex.open(_resource.localFilePath!)
                      : null,
                ),
              ],
              if (hasFileCard) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainer,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: cs.secondaryContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          iconForAcademicResource(_resource),
                          color: cs.onSecondaryContainer,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _resource.fileName ??
                                  '${_resource.title}.${_resource.resolvedExtension.toLowerCase()}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: cs.onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              [
                                _resource.resolvedExtension,
                                if (_resource.formattedSize.isNotEmpty)
                                  _resource.formattedSize,
                                _hasLocalFileOnDisk
                                    ? 'Stored on device'
                                    : 'Cloud attachment',
                              ].join(' • '),
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      FilledButton.icon(
                        onPressed: _isDownloading ? null : _openAttachment,
                        icon: const Icon(Icons.open_in_new_rounded, size: 17),
                        label: const Text('Open'),
                        style: FilledButton.styleFrom(
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (hasLinkCard) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainer,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.link_rounded, color: cs.primary),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _resource.externalUrl!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 13.5,
                            color: cs.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: () async {
                          final uri = Uri.tryParse(_resource.externalUrl!);
                          if (uri != null) {
                            await launchUrl(
                              uri,
                              mode: LaunchMode.externalApplication,
                            );
                          }
                        },
                        style: FilledButton.styleFrom(
                          shape: const StadiumBorder(),
                        ),
                        child: const Text('Visit'),
                      ),
                    ],
                  ),
                ),
              ],
            ];

            final notesCard = !hasNotes
                ? null
                : Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainer,
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Study Notes & Info',
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const Spacer(),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Copy text',
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(text: _resource.description),
                                );
                                showUtopiaSnackBar(
                                  context,
                                  message: 'Copied notes to clipboard',
                                  tone: UtopiaSnackBarTone.info,
                                );
                              },
                              icon: Icon(
                                Icons.copy_rounded,
                                size: 17,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Reader view',
                              onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => MinimalMarkdownReaderScreen(
                                    title: _resource.title,
                                    subtitle:
                                        'Sem ${_resource.semester} • ${_resource.branch}',
                                    markdown: _resource.description,
                                  ),
                                ),
                              ),
                              icon: Icon(
                                Icons.open_in_full_rounded,
                                size: 17,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        MinimalMarkdownView(data: _resource.description),
                      ],
                    ),
                  );

            if (useSplit) {
              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(28, 12, 28, 48),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 5,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              heroCard,
                              if (downloadBanner != null) ...[
                                const SizedBox(height: 14),
                                downloadBanner,
                              ],
                              ...attachmentWidgets,
                            ],
                          ),
                        ),
                        const SizedBox(width: 24),
                        Expanded(flex: 6, child: notesCard!),
                      ],
                    ),
                  ),
                ),
              );
            }

            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth >= 820 && hasNotes ? 800 : 720,
                ),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                  children: [
                    heroCard,
                    if (downloadBanner != null) ...[
                      const SizedBox(height: 14),
                      downloadBanner,
                    ],
                    ...attachmentWidgets,
                    if (notesCard != null) ...[
                      const SizedBox(height: 16),
                      notesCard,
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ),
    );
  }
}

class AcademicShareSheet extends StatefulWidget {
  final AcademicResource resource;
  final String? currentUidOverride;
  final Stream<List<Map<String, dynamic>>>? friendsStreamOverride;
  final Future<void> Function(String otherUid, String otherName)?
      onSendToFriendOverride;
  final Future<void> Function()? onShareToCampusChatOverride;

  const AcademicShareSheet({
    super.key,
    required this.resource,
    this.currentUidOverride,
    this.friendsStreamOverride,
    this.onSendToFriendOverride,
    this.onShareToCampusChatOverride,
  });

  @override
  State<AcademicShareSheet> createState() => _AcademicShareSheetState();
}

class _AcademicShareSheetState extends State<AcademicShareSheet> {
  ChatService get _chatService => ChatService();
  FollowService get _followService => FollowService();
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();

  String _searchQuery = '';
  bool _isSearchFocused = false;
  final Map<String, bool> _sending = {};
  final Set<String> _sent = {};
  bool _sharingToCampus = false;
  bool _sharedToCampus = false;
  bool _idCopied = false;
  String? _inlineError;
  Timer? _idCopiedTimer;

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

  @override
  void initState() {
    super.initState();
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

  @override
  void dispose() {
    _idCopiedTimer?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  Stream<List<Map<String, dynamic>>> _friendsDocsStreamFor(List<String> rawUids) {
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
    if (_sending[otherUid] == true || _sent.contains(otherUid)) return;
    HapticFeedback.selectionClick();
    setState(() {
      _sending[otherUid] = true;
      _inlineError = null;
    });
    try {
      if (widget.onSendToFriendOverride != null) {
        await widget.onSendToFriendOverride!(otherUid, otherName);
      } else {
        await _chatService.sendAcademicResourceShare(
          otherUserId: otherUid,
          resourceId: widget.resource.id,
          title: widget.resource.title,
          resourceType: widget.resource.type.name,
          branch: widget.resource.branch,
          semester: widget.resource.semester,
          subject: widget.resource.subject,
          uploaderName: widget.resource.uploaderName,
          thumbnailUrl: widget.resource.isImageAttachment
              ? widget.resource.fileUrl
              : null,
        );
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

  Future<void> _shareToCampusChat() async {
    if (_sharingToCampus || _sharedToCampus) return;
    HapticFeedback.selectionClick();
    setState(() {
      _sharingToCampus = true;
      _inlineError = null;
    });
    try {
      if (widget.onShareToCampusChatOverride != null) {
        await widget.onShareToCampusChatOverride!();
      } else {
        await AcademicsService.instance.shareToCampusChat(widget.resource);
      }
      if (mounted) {
        setState(() {
          _sharingToCampus = false;
          _sharedToCampus = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _sharingToCampus = false;
          _inlineError = 'Campus Chat share failed: $e';
        });
      }
    }
  }

  Future<void> _copyId() async {
    await Clipboard.setData(ClipboardData(text: widget.resource.id));
    HapticFeedback.selectionClick();
    _idCopiedTimer?.cancel();
    if (mounted) {
      setState(() {
        _idCopied = true;
        _inlineError = null;
      });
    }
    _idCopiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _idCopied = false);
    });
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
    if (widget.friendsStreamOverride != null) {
      return StreamBuilder<List<Map<String, dynamic>>>(
        stream: widget.friendsStreamOverride,
        builder: (context, snap) {
          if (snap.hasError) {
            return _ShareEmptyState(
              icon: Icons.error_outline_rounded,
              title: 'Could not load friends',
              subtitle: 'Please check your connection and try again.',
            );
          }
          if (!snap.hasData) {
            return const Center(
              child: M3ExpressiveShapeLoader(size: 38, showContainer: false),
            );
          }
          final friends = _filterAndSortFriends(snap.data!, const {});
          return _buildFriendsListView(cs, scrollCtrl, friends);
        },
      );
    }

    if (_currentUid.isEmpty) {
      return const _ShareEmptyState(
        icon: Icons.lock_outline_rounded,
        title: 'Sign in to share with friends',
        subtitle: 'You can still copy the File ID above.',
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
              return const _ShareEmptyState(
                icon: Icons.error_outline_rounded,
                title: 'Could not load friends',
                subtitle: 'Please try again in a moment.',
              );
            }
            if (uidsSnap.connectionState == ConnectionState.waiting &&
                !uidsSnap.hasData) {
              return const Center(
                child: M3ExpressiveShapeLoader(size: 38, showContainer: false),
              );
            }

            final friendUids = uidsSnap.data ?? const <String>[];
            if (friendUids.isEmpty) {
              return const _ShareEmptyState(
                icon: Icons.people_outline_rounded,
                title: 'No friends linked yet',
                subtitle: 'Link up with classmates in People to share directly.',
              );
            }

            return StreamBuilder<List<Map<String, dynamic>>>(
              stream: _friendsDocsStreamFor(friendUids),
              builder: (context, usersSnap) {
                if (usersSnap.hasError) {
                  return const _ShareEmptyState(
                    icon: Icons.error_outline_rounded,
                    title: 'Could not load friend profiles',
                    subtitle: 'Please try again in a moment.',
                  );
                }
                if (!usersSnap.hasData) {
                  return const Center(
                    child: M3ExpressiveShapeLoader(
                      size: 38,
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
        return _ShareEmptyState(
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
      return const _ShareEmptyState(
        icon: Icons.people_outline_rounded,
        title: 'No friends linked yet',
        subtitle: 'Link up with classmates in People to share directly.',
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
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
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
    final (badgeBg, badgeFg) = colorsForAcademicType(cs, widget.resource.type);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final metaParts = [
      'Sem ${widget.resource.semester}',
      widget.resource.branch,
      if (widget.resource.subject.trim().isNotEmpty)
        widget.resource.subject.trim(),
    ].join(' • ');

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: DraggableScrollableSheet(
            initialChildSize: 0.80,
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
                          // Drag handle
                          Padding(
                            padding: const EdgeInsets.only(top: 10, bottom: 2),
                            child: Center(
                              child: Container(
                                width: 38,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: cs.outlineVariant,
                                  borderRadius: M3Shapes.fullRadius,
                                ),
                              ),
                            ),
                          ),
                          // Header
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Share resource',
                                    style: GoogleFonts.inter(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.5,
                                      color: cs.onSurface,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  onPressed: () => Navigator.pop(context),
                                  tooltip: 'Close',
                                  icon: Icon(
                                    Icons.close_rounded,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // Resource mini-card + Copy File ID bar
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainer,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        width: 40,
                                        height: 40,
                                        decoration: BoxDecoration(
                                          color: badgeBg,
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                        child: Icon(
                                          iconForAcademicResource(
                                            widget.resource,
                                          ),
                                          color: badgeFg,
                                          size: 20,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              widget.resource.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: GoogleFonts.inter(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w700,
                                                color: cs.onSurface,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              metaParts,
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
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      onTap: _copyId,
                                      borderRadius: BorderRadius.circular(14),
                                      child: Ink(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 9,
                                        ),
                                        decoration: BoxDecoration(
                                          color: _idCopied
                                              ? cs.primaryContainer.withValues(
                                                  alpha: 0.72,
                                                )
                                              : cs.surfaceContainerHigh,
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              _idCopied
                                                  ? Icons.check_circle_rounded
                                                  : Icons.tag_rounded,
                                              size: 16,
                                              color: _idCopied
                                                  ? cs.onPrimaryContainer
                                                  : cs.primary,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                _idCopied
                                                    ? 'Copied! Search ID in Academics'
                                                    : 'ID: ${widget.resource.id}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: GoogleFonts.robotoMono(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  color: _idCopied
                                                      ? cs.onPrimaryContainer
                                                      : cs.onSurfaceVariant,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 10,
                                                vertical: 4,
                                              ),
                                              decoration: BoxDecoration(
                                                color: _idCopied
                                                    ? cs.primary
                                                    : cs.surfaceContainerLowest,
                                                borderRadius:
                                                    M3Shapes.fullRadius,
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    _idCopied
                                                        ? Icons.check_rounded
                                                        : Icons.copy_rounded,
                                                    size: 13,
                                                    color: _idCopied
                                                        ? cs.onPrimary
                                                        : cs.primary,
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Text(
                                                    _idCopied
                                                        ? 'Copied'
                                                        : 'Copy ID',
                                                    style: GoogleFonts.inter(
                                                      fontSize: 11.5,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: _idCopied
                                                          ? cs.onPrimary
                                                          : cs.primary,
                                                    ),
                                                  ),
                                                ],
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
                          // Campus chat card
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: _sharingToCampus || _sharedToCampus
                                    ? null
                                    : _shareToCampusChat,
                                borderRadius: BorderRadius.circular(18),
                                child: Ink(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _sharedToCampus
                                        ? cs.primaryContainer
                                        : cs.surfaceContainerHigh,
                                    borderRadius: BorderRadius.circular(18),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 38,
                                        height: 38,
                                        decoration: BoxDecoration(
                                          color: _sharedToCampus
                                              ? cs.onPrimaryContainer
                                                  .withValues(alpha: 0.14)
                                              : cs.primaryContainer,
                                          borderRadius: BorderRadius.circular(
                                            11,
                                          ),
                                        ),
                                        child: Icon(
                                          _sharedToCampus
                                              ? Icons.check_circle_rounded
                                              : Icons.forum_outlined,
                                          size: 19,
                                          color: cs.onPrimaryContainer,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              _sharedToCampus
                                                  ? 'Shared to Campus Chat'
                                                  : 'Share to Campus Chat',
                                              style: GoogleFonts.inter(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w700,
                                                color: _sharedToCampus
                                                    ? cs.onPrimaryContainer
                                                    : cs.onSurface,
                                              ),
                                            ),
                                            Text(
                                              _sharedToCampus
                                                  ? 'Posted for your college'
                                                  : 'Post in your college chat',
                                              style: GoogleFonts.inter(
                                                fontSize: 12,
                                                color: _sharedToCampus
                                                    ? cs.onPrimaryContainer
                                                        .withValues(alpha: 0.8)
                                                    : cs.onSurfaceVariant,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (_sharingToCampus)
                                        const SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      else if (!_sharedToCampus)
                                        Icon(
                                          Icons.arrow_forward_rounded,
                                          size: 18,
                                          color: cs.primary,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          // Friends section header
                          Padding(
                            padding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
                            child: Row(
                              children: [
                                Text(
                                  'Send to friends',
                                  style: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: cs.onSurface,
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  'Friends only',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // Friend search pill
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              height: 44,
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
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.search_rounded,
                                    size: 19,
                                    color: _isSearchFocused
                                        ? cs.primary
                                        : cs.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: TextField(
                                      controller: _searchController,
                                      focusNode: _searchFocusNode,
                                      onChanged: (v) => setState(
                                        () => _searchQuery =
                                            v.trim().toLowerCase(),
                                      ),
                                      style: GoogleFonts.inter(
                                        fontSize: 14,
                                        color: cs.onSurface,
                                      ),
                                      decoration: InputDecoration(
                                        hintText: 'Search friends...',
                                        hintStyle: GoogleFonts.inter(
                                          color: cs.onSurfaceVariant
                                              .withValues(alpha: 0.7),
                                          fontSize: 14,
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
                                      child: Padding(
                                        padding: const EdgeInsets.all(4),
                                        child: Icon(
                                          Icons.close_rounded,
                                          size: 17,
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          if (_inlineError != null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: cs.errorContainer,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.error_outline_rounded,
                                      size: 17,
                                      color: cs.onErrorContainer,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _inlineError!,
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                          color: cs.onErrorContainer,
                                        ),
                                      ),
                                    ),
                                    GestureDetector(
                                      onTap: () =>
                                          setState(() => _inlineError = null),
                                      child: Icon(
                                        Icons.close_rounded,
                                        size: 16,
                                        color: cs.onErrorContainer,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          // Friend list
                          Expanded(
                            child: _buildFriendsList(ctx, cs, scrollCtrl),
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

class _ShareEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _ShareEmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 36,
              color: cs.onSurfaceVariant.withValues(alpha: 0.55),
            ),
            const SizedBox(height: 10),
            Text(
              title,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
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
              const SizedBox(height: 10),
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

class _Badge extends StatelessWidget {
  final String label;
  final Color bg;
  final Color fg;

  const _Badge({
    required this.label,
    required this.bg,
    required this.fg,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: M3Shapes.fullRadius,
      ),
      child: Text(
        label,
        style: GoogleFonts.inter(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

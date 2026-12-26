import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/academic_resource_model.dart';
import '../services/academics_offline_service.dart';
import '../services/academics_service.dart';
import '../services/file_upload_service.dart';
import '../services/google_icon_service.dart';
import '../services/link_metadata_service.dart';
import '../theme/m3_expressive_theme.dart';
import 'google_icon_picker.dart';
import 'm3_expressive_shape_loader.dart';
import 'minimal_media_viewers.dart';
import 'utopia_snackbar.dart';

// ── Shared Visual Tokens for Resource Types ──────────────────────────────────

IconData iconForFileExtension(String? extension) {
  final ext = (extension ?? '').trim().toLowerCase();
  if (ext == 'pdf') return Icons.picture_as_pdf_rounded;
  if (const ['doc', 'docx', 'odt', 'rtf'].contains(ext)) {
    return Icons.description_rounded;
  }
  if (const ['ppt', 'pptx', 'key'].contains(ext)) {
    return Icons.slideshow_rounded;
  }
  if (const ['xls', 'xlsx', 'csv'].contains(ext)) {
    return Icons.table_chart_rounded;
  }
  if (const ['zip', 'rar', '7z', 'tar', 'gz'].contains(ext)) {
    return Icons.folder_zip_rounded;
  }
  if (const ['dart', 'py', 'java', 'c', 'cpp', 'js', 'ts', 'html', 'css']
      .contains(ext)) {
    return Icons.code_rounded;
  }
  if (const ['mp3', 'wav', 'm4a', 'ogg'].contains(ext)) {
    return Icons.audio_file_rounded;
  }
  if (const ['mp4', 'mov', 'mkv', 'webm'].contains(ext)) {
    return Icons.video_file_rounded;
  }
  return Icons.insert_drive_file_rounded;
}

IconData iconForAcademicResource(AcademicResource resource) {
  switch (resource.type) {
    case AcademicResourceType.text:
      return Icons.article_rounded;
    case AcademicResourceType.image:
      return Icons.image_rounded;
    case AcademicResourceType.link:
      return Icons.link_rounded;
    case AcademicResourceType.file:
      return iconForFileExtension(resource.fileExtension);
  }
}

(Color container, Color onContainer) colorsForAcademicType(
  ColorScheme cs,
  AcademicResourceType type,
) {
  return switch (type) {
    AcademicResourceType.text => (cs.primaryContainer, cs.onPrimaryContainer),
    AcademicResourceType.image => (cs.tertiaryContainer, cs.onTertiaryContainer),
    AcademicResourceType.file => (
        cs.secondaryContainer,
        cs.onSecondaryContainer,
      ),
    AcademicResourceType.link => (
        cs.surfaceContainerHighest,
        cs.onSurface,
      ),
  };
}

String formatRelativeTimeShort(DateTime dt) {
  final diff = DateTime.now().difference(dt);
  if (diff.isNegative || diff.inMinutes < 1) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays == 1) return 'Yesterday';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  if (diff.inDays < 30) return '${diff.inDays ~/ 7}w ago';
  return '${dt.day}/${dt.month}/${dt.year}';
}

// ── Minimal Interceptor-Style Resource Row Card ──────────────────────────────

class AcademicResourceCard extends StatelessWidget {
  final AcademicResource resource;
  final bool isOfflineMode;
  final bool showSemesterBadge;
  final bool showBranchBadge;
  final bool isDownloading;
  final bool isGridCard;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const AcademicResourceCard({
    super.key,
    required this.resource,
    required this.isOfflineMode,
    this.showSemesterBadge = false,
    this.showBranchBadge = false,
    this.isDownloading = false,
    this.isGridCard = false,
    required this.onTap,
    this.onLongPress,
  });

  Widget _buildLeadingVisual(
    ColorScheme cs,
    Color badgeBg,
    Color badgeFg,
    bool hasLocalFile,
    String? customIconId,
  ) {
    if (customIconId != null && customIconId.isNotEmpty) {
      return Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: badgeBg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Center(
          child: OnlineGoogleIcon(
            iconId: customIconId,
            fallbackIcon: iconForAcademicResource(resource),
            color: badgeFg,
            size: 22,
          ),
        ),
      );
    }

    if (resource.isImageAttachment &&
        (hasLocalFile || (!isOfflineMode && resource.hasAttachmentFile))) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: 44,
          height: 44,
          child: hasLocalFile
              ? Image.file(
                  File(resource.localFilePath!),
                  fit: BoxFit.cover,
                )
              : CachedNetworkImage(
                  imageUrl: resource.fileUrl!,
                  fit: BoxFit.cover,
                  placeholder: (_, _) => Container(color: badgeBg),
                  errorWidget: (_, _, _) => Container(
                    color: badgeBg,
                    child: Icon(
                      iconForAcademicResource(resource),
                      color: badgeFg,
                      size: 20,
                    ),
                  ),
                ),
        ),
      );
    }

    if (resource.type == AcademicResourceType.link &&
        !isOfflineMode &&
        resource.externalUrl != null &&
        resource.externalUrl!.trim().isNotEmpty) {
      final normalized =
          LinkMetadataService.normalizeUrl(resource.externalUrl!) ??
              resource.externalUrl!.trim();
      final site = _resolveAcademicSiteMeta(normalized);
      final cachedImg = LinkMetadataService.instance.getCached(normalized)?.imageUrl ??
          LinkMetadataService.youtubeThumbnailFallback(normalized);
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 44,
          height: 44,
          color: badgeBg,
          child: cachedImg != null && cachedImg.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: cachedImg,
                  fit: BoxFit.cover,
                  placeholder: (_, _) => Center(
                    child: Icon(site.icon, color: badgeFg, size: 20),
                  ),
                  errorWidget: (_, _, _) => _FaviconOrIcon(
                    url: normalized,
                    fallbackIcon: site.icon,
                    fallbackColor: badgeFg,
                    size: 20,
                  ),
                )
              : Center(
                  child: _FaviconOrIcon(
                    url: normalized,
                    fallbackIcon: site.icon,
                    fallbackColor: badgeFg,
                    size: 20,
                  ),
                ),
        ),
      );
    }

    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: badgeBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Center(
        child: Icon(
          iconForAcademicResource(resource),
          color: badgeFg,
          size: 21,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (badgeBg, badgeFg) = colorsForAcademicType(cs, resource.type);
    final hasLocalFile = !kIsWeb &&
        resource.localFilePath != null &&
        resource.localFilePath!.isNotEmpty &&
        File(resource.localFilePath!).existsSync();
    final hasExternalLink = resource.type == AcademicResourceType.link &&
        resource.externalUrl != null &&
        resource.externalUrl!.trim().isNotEmpty;
    final normalizedLink = hasExternalLink
        ? (LinkMetadataService.normalizeUrl(resource.externalUrl!) ??
            resource.externalUrl!.trim())
        : null;

    final subtitleParts = <String>[
      if (showSemesterBadge) 'Sem ${resource.semester}',
      if (showBranchBadge) resource.branch,
      if (resource.subject.isNotEmpty) resource.subject,
      if (resource.tags.isNotEmpty)
        resource.tags.take(2).map((t) => '#$t').join(' '),
      if (normalizedLink != null)
        LinkMetadataService.displayHost(normalizedLink)
      else if (resource.formattedSize.isNotEmpty)
        resource.formattedSize
      else
        resource.resolvedExtension,
    ];

    return ValueListenableBuilder<Map<String, String>>(
      valueListenable: GoogleIconService.instance.customIconsNotifier,
      builder: (context, customIcons, _) {
        final effectiveIconId =
            customIcons[GoogleIconService.resourceKey(resource.id)] ??
                resource.customIconId;

        if (isGridCard) {
          return Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap,
              onLongPress: onLongPress,
              borderRadius: BorderRadius.circular(22),
              child: Ink(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: cs.surfaceContainer,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.18),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _buildLeadingVisual(
                          cs,
                          badgeBg,
                          badgeFg,
                          hasLocalFile,
                          effectiveIconId,
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: badgeBg.withValues(alpha: 0.72),
                            borderRadius: M3Shapes.fullRadius,
                          ),
                          child: Text(
                            resource.type.label,
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: badgeFg,
                            ),
                          ),
                        ),
                        if (isDownloading) ...[
                          const SizedBox(width: 6),
                          const M3ExpressiveShapeLoader(
                            size: 18,
                            showContainer: false,
                          ),
                        ] else if (resource.isDownloadedLocally) ...[
                          const SizedBox(width: 6),
                          Icon(
                            Icons.offline_pin_rounded,
                            size: 17,
                            color: cs.primary,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      resource.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.25,
                        height: 1.28,
                        color: cs.onSurface,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      subtitleParts.join(' • '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            borderRadius: BorderRadius.circular(20),
            child: Ink(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      // ── Leading Icon or Compact Thumbnail ──
                      _buildLeadingVisual(
                        cs,
                        badgeBg,
                        badgeFg,
                        hasLocalFile,
                        effectiveIconId,
                      ),
                      const SizedBox(width: 14),

                      // ── Clean 2-Line Typographic Hierarchy ──
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              resource.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.25,
                                color: cs.onSurface,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              subtitleParts.join(' • '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                color: cs.onSurfaceVariant.withValues(alpha: 0.78),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),

                      // ── Subtle Status & Affordance ──
                      if (isDownloading)
                        const M3ExpressiveShapeLoader(
                          size: 20,
                          showContainer: false,
                        )
                      else if (resource.isDownloadedLocally)
                        Icon(
                          Icons.offline_pin_rounded,
                          size: 18,
                          color: cs.primary,
                        ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.55),
                      ),
                    ],
                  ),
                  if (normalizedLink != null && !isOfflineMode)
                    _AcademicLinkCompactStrip(url: normalizedLink),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ── Neat URL Preview Helpers & Card ──────────────────────────────────────────

({String label, IconData icon}) _resolveAcademicSiteMeta(String url) {
  final host = LinkMetadataService.displayHost(url).toLowerCase();
  if (host.contains('youtube.com') || host.contains('youtu.be')) {
    return (label: 'YouTube', icon: Icons.play_circle_fill_rounded);
  }
  if (host.contains('drive.google.com')) {
    return (label: 'Google Drive', icon: Icons.add_to_drive_rounded);
  }
  if (host.contains('docs.google.com')) {
    return (label: 'Google Docs', icon: Icons.description_rounded);
  }
  if (host.contains('github.com')) {
    return (label: 'GitHub', icon: Icons.code_rounded);
  }
  if (host.contains('notion.so') || host.contains('notion.site')) {
    return (label: 'Notion', icon: Icons.article_rounded);
  }
  if (host.contains('nptel.ac.in')) {
    return (label: 'NPTEL', icon: Icons.school_rounded);
  }
  return (label: host.isNotEmpty ? host : 'Link', icon: Icons.public_rounded);
}

class _FaviconOrIcon extends StatelessWidget {
  final String url;
  final IconData fallbackIcon;
  final Color fallbackColor;
  final double size;

  const _FaviconOrIcon({
    required this.url,
    required this.fallbackIcon,
    required this.fallbackColor,
    this.size = 16,
  });

  @override
  Widget build(BuildContext context) {
    final favicon = LinkMetadataService.faviconUrl(url, size: 64);
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: CachedNetworkImage(
        imageUrl: favicon,
        width: size,
        height: size,
        fit: BoxFit.cover,
        placeholder: (_, _) => Icon(fallbackIcon, size: size, color: fallbackColor),
        errorWidget: (_, _, _) =>
            Icon(fallbackIcon, size: size, color: fallbackColor),
      ),
    );
  }
}

class _AcademicLinkCompactStrip extends StatefulWidget {
  final String url;

  const _AcademicLinkCompactStrip({required this.url});

  @override
  State<_AcademicLinkCompactStrip> createState() =>
      _AcademicLinkCompactStripState();
}

class _AcademicLinkCompactStripState extends State<_AcademicLinkCompactStrip> {
  LinkPreviewData? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _AcademicLinkCompactStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _load();
  }

  void _load() {
    final cached = LinkMetadataService.instance.getCached(widget.url);
    if (cached != null) {
      _data = cached;
      return;
    }
    _data = LinkPreviewData(
      url: widget.url,
      host: LinkMetadataService.displayHost(widget.url),
      imageUrl: LinkMetadataService.youtubeThumbnailFallback(widget.url),
    );
    LinkMetadataService.instance.fetchMetadata(widget.url).then((fetched) {
      if (!mounted) return;
      setState(() => _data = fetched);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final data = _data;
    if (data == null) return const SizedBox.shrink();

    final site = _resolveAcademicSiteMeta(widget.url);
    final hasImage = data.imageUrl != null && data.imageUrl!.isNotEmpty;
    final title = (data.title != null && data.title!.trim().isNotEmpty)
        ? data.title!.trim()
        : null;
    final pathSummary = LinkMetadataService.displayPathSummary(widget.url);
    final secondaryLine =
        (data.description != null && data.description!.trim().isNotEmpty)
            ? data.description!.trim()
            : '${data.host}$pathSummary';

    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      child: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: cs.outlineVariant.withValues(alpha: 0.16),
            ),
          ),
          child: Row(
            children: [
              if (hasImage) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 60,
                    height: 44,
                    child: CachedNetworkImage(
                      imageUrl: data.imageUrl!,
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => Container(
                        color: cs.surfaceContainerHigh,
                        alignment: Alignment.center,
                        child: _FaviconOrIcon(
                          url: widget.url,
                          fallbackIcon: site.icon,
                          fallbackColor: cs.primary,
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        if (!hasImage) ...[
                          _FaviconOrIcon(
                            url: widget.url,
                            fallbackIcon: site.icon,
                            fallbackColor: cs.primary,
                            size: 13,
                          ),
                          const SizedBox(width: 5),
                        ],
                        Flexible(
                          child: Text(
                            (data.siteName != null &&
                                    data.siteName!.trim().isNotEmpty)
                                ? data.siteName!.trim()
                                : site.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: cs.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (title != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                    ],
                    if (secondaryLine.isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        secondaryLine,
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
              const SizedBox(width: 6),
              Icon(
                Icons.arrow_outward_rounded,
                size: 15,
                color: cs.onSurfaceVariant.withValues(alpha: 0.7),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rich, neat OpenGraph link preview card for Academics detail & composer screens.
class AcademicLinkPreviewCard extends StatefulWidget {
  final String url;
  final bool compact;
  final VoidCallback? onTap;
  final VoidCallback? onCopy;
  final bool showCopyAction;

  const AcademicLinkPreviewCard({
    super.key,
    required this.url,
    this.compact = false,
    this.onTap,
    this.onCopy,
    this.showCopyAction = true,
  });

  @override
  State<AcademicLinkPreviewCard> createState() =>
      _AcademicLinkPreviewCardState();
}

class _AcademicLinkPreviewCardState extends State<AcademicLinkPreviewCard> {
  String? _normalizedUrl;
  LinkPreviewData? _data;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant AcademicLinkPreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _resolve();
  }

  void _resolve() {
    final normalized =
        LinkMetadataService.normalizeUrl(widget.url) ?? widget.url.trim();
    _normalizedUrl = normalized;
    if (normalized.isEmpty) {
      _data = null;
      return;
    }

    final cached = LinkMetadataService.instance.getCached(normalized);
    if (cached != null) {
      _data = cached;
      return;
    }

    _data = LinkPreviewData(
      url: normalized,
      host: LinkMetadataService.displayHost(normalized),
      imageUrl: LinkMetadataService.youtubeThumbnailFallback(normalized),
    );
    LinkMetadataService.instance.fetchMetadata(normalized).then((fetched) {
      if (!mounted || _normalizedUrl != normalized) return;
      setState(() => _data = fetched);
    });
  }

  Future<void> _defaultLaunch() async {
    final target = _normalizedUrl;
    if (target == null || target.isEmpty) return;
    final uri = Uri.tryParse(target);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = _normalizedUrl;
    if (url == null || url.isEmpty) return const SizedBox.shrink();

    if (widget.compact) {
      return Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap ?? _defaultLaunch,
          borderRadius: BorderRadius.circular(14),
          child: _AcademicLinkCompactStrip(url: url),
        ),
      );
    }

    final cs = Theme.of(context).colorScheme;
    final data = _data ??
        LinkPreviewData(
          url: url,
          host: LinkMetadataService.displayHost(url),
          imageUrl: LinkMetadataService.youtubeThumbnailFallback(url),
        );
    final site = _resolveAcademicSiteMeta(url);
    final siteLabel = (data.siteName != null && data.siteName!.trim().isNotEmpty)
        ? data.siteName!.trim()
        : site.label;
    final hasImage = data.imageUrl != null && data.imageUrl!.trim().isNotEmpty;
    final hasTitle = data.title != null && data.title!.trim().isNotEmpty;
    final hasDescription =
        data.description != null && data.description!.trim().isNotEmpty;
    final pathSummary = LinkMetadataService.displayPathSummary(url);

    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.16),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap ?? _defaultLaunch,
          child: AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasImage)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 210),
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: CachedNetworkImage(
                        imageUrl: data.imageUrl!,
                        fit: BoxFit.cover,
                        placeholder: (_, _) => Container(
                          color: cs.surfaceContainerLow,
                        ),
                        errorWidget: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            alignment: Alignment.center,
                            child: _FaviconOrIcon(
                              url: url,
                              fallbackIcon: site.icon,
                              fallbackColor: cs.primary,
                              size: 16,
                            ),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              siteLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: cs.primary,
                              ),
                            ),
                          ),
                          if (widget.showCopyAction)
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Copy link',
                              onPressed: widget.onCopy ??
                                  () {
                                    Clipboard.setData(ClipboardData(text: url));
                                    showUtopiaSnackBar(
                                      context,
                                      message: 'Link copied to clipboard',
                                      tone: UtopiaSnackBarTone.info,
                                    );
                                  },
                              icon: Icon(
                                Icons.copy_rounded,
                                size: 17,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          Icon(
                            Icons.arrow_outward_rounded,
                            size: 18,
                            color: cs.onSurfaceVariant,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        hasTitle ? data.title!.trim() : '${data.host}$pathSummary',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          height: 1.3,
                          letterSpacing: -0.25,
                          color: cs.onSurface,
                        ),
                      ),
                      if (hasDescription) ...[
                        const SizedBox(height: 5),
                        Text(
                          data.description!.trim(),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            height: 1.42,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerLow,
                          borderRadius: M3Shapes.fullRadius,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.link_rounded,
                              size: 13.5,
                              color: cs.onSurfaceVariant,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                '${data.host}$pathSummary',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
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
    );
  }
}

// ── Academic Context Sheet (Semester 1–8, Branch Switch, Local Offline) ──────

class AcademicContextSheet extends StatelessWidget {
  final int activeSemester;
  final String selectedBranch;
  final String? universityName;
  final bool isOfflineMode;
  final bool isLocalSemesterEnabled;
  final bool isDeviceOffline;
  final ValueChanged<int> onSelectSemester;
  final VoidCallback onSwitchBranch;
  final VoidCallback? onSwitchUniversity;
  final ValueChanged<bool> onToggleLocalSemester;
  final ValueChanged<bool> onToggleOfflineMode;
  final VoidCallback onOpenDownloads;

  const AcademicContextSheet({
    super.key,
    required this.activeSemester,
    required this.selectedBranch,
    this.universityName,
    required this.isOfflineMode,
    required this.isLocalSemesterEnabled,
    required this.isDeviceOffline,
    required this.onSelectSemester,
    required this.onSwitchBranch,
    this.onSwitchUniversity,
    required this.onToggleLocalSemester,
    required this.onToggleOfflineMode,
    required this.onOpenDownloads,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Center(
      heightFactor: 1.0,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.88,
          ),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: cs.outlineVariant,
                borderRadius: M3Shapes.fullRadius,
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Semester & Branch',
            style: GoogleFonts.inter(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 16),

          // ── College / University Row (when online) ──
          if (!isOfflineMode && onSwitchUniversity != null) ...[
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () {
                  Navigator.pop(context);
                  onSwitchUniversity!();
                },
                borderRadius: BorderRadius.circular(18),
                child: Ink(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainer,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.account_balance_outlined,
                        size: 20,
                        color: cs.primary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'College',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            Text(
                              (universityName != null &&
                                      universityName!.trim().isNotEmpty)
                                  ? universityName!.trim()
                                  : 'Select college',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurface,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        'Change',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: cs.primary,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: cs.primary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],

          // ── Branch Selector Row ──
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () {
                Navigator.pop(context);
                onSwitchBranch();
              },
              borderRadius: BorderRadius.circular(18),
              child: Ink(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  color: cs.surfaceContainer,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  children: [
                    Icon(Icons.school_outlined, size: 20, color: cs.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Branch',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          Text(
                            selectedBranch,
                            style: GoogleFonts.inter(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: cs.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      'Switch',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: cs.primary,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: cs.primary,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),

          // ── 8 Semesters Grid (4x2) ──
          Text(
            'Active Semester',
            style: GoogleFonts.inter(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 4,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 2.1,
            children: List.generate(8, (index) {
              final sem = index + 1;
              final active = sem == activeSemester;
              return Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onSelectSemester(sem);
                    Navigator.pop(context);
                  },
                  borderRadius: BorderRadius.circular(14),
                  child: Ink(
                    decoration: BoxDecoration(
                      color: active ? cs.primary : cs.surfaceContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Center(
                      child: Text(
                        'Sem $sem',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                          color: active ? cs.onPrimary : cs.onSurface,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),

          const SizedBox(height: 18),

          // ── Offline Controls ──
          Material(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Column(
                children: [
                  if (!isOfflineMode)
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        'Keep Sem $activeSemester offline',
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                      subtitle: Text(
                        'Downloads all files in this semester locally',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      value: isLocalSemesterEnabled,
                      activeTrackColor: cs.primary,
                      onChanged: (val) {
                        Navigator.pop(context);
                        onToggleLocalSemester(val);
                      },
                    ),
                  if (!isDeviceOffline) ...[
                    if (!isOfflineMode)
                      Divider(
                        height: 1,
                        color: cs.outlineVariant.withValues(alpha: 0.3),
                      ),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        'Offline Mode',
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                      subtitle: Text(
                        'Show only downloaded files & hide upload',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      value: isOfflineMode,
                      activeTrackColor: cs.primary,
                      onChanged: (val) {
                        Navigator.pop(context);
                        onToggleOfflineMode(val);
                      },
                    ),
                  ],
                  Divider(
                    height: 1,
                    color: cs.outlineVariant.withValues(alpha: 0.3),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.download_for_offline_outlined,
                      color: cs.primary,
                    ),
                    title: Text(
                      'Downloads',
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    subtitle: Text(
                      'Download all files for local access',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      color: cs.onSurfaceVariant,
                    ),
                    onTap: () {
                      Navigator.pop(context);
                      onOpenDownloads();
                    },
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
  }
}

// ── Compact Tag Filter Sheet ─────────────────────────────────────────────────

class AcademicTagPickerSheet extends StatelessWidget {
  final List<String> tags;
  final String? selectedTag;
  final ValueChanged<String?> onSelect;

  const AcademicTagPickerSheet({
    super.key,
    required this.tags,
    required this.selectedTag,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final all = {...kAcademicPresetTags, ...tags}.toList();

    return Center(
      heightFactor: 1.0,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.88,
          ),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: cs.outlineVariant,
                borderRadius: M3Shapes.fullRadius,
              ),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Filter by Tag',
                style: GoogleFonts.inter(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                ),
              ),
              if (selectedTag != null)
                TextButton(
                  onPressed: () {
                    onSelect(null);
                    Navigator.pop(context);
                  },
                  child: const Text('Clear'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: all.map((tag) {
              final active =
                  selectedTag?.toLowerCase() == tag.toLowerCase();
              return ChoiceChip(
                selected: active,
                showCheckmark: false,
                label: Text('#$tag'),
                labelStyle: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                ),
                backgroundColor: cs.surfaceContainer,
                selectedColor: cs.primaryContainer,
                side: BorderSide.none,
                shape: const StadiumBorder(),
                onSelected: (_) {
                  onSelect(active ? null : tag);
                  Navigator.pop(context);
                },
              );
            }).toList(),
          ),
        ],
        ),
      ),
        ),
      ),
    );
  }
}

/// Summary of resources grouped under a single course/subject.
class AcademicCourseSummary {
  final String name;
  final int count;

  const AcademicCourseSummary({
    required this.name,
    required this.count,
  });
}

/// Clean M3 Expressive course folder card for drilling into a semester's courses.
class AcademicCourseCard extends StatelessWidget {
  final AcademicCourseSummary course;
  final VoidCallback onTap;
  final bool isGridTile;

  const AcademicCourseCard({
    super.key,
    required this.course,
    required this.onTap,
    this.isGridTile = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isGeneral =
        course.name.toLowerCase() == AcademicResource.generalSubjectLabel.toLowerCase();
    final iconKey = GoogleIconService.courseKey(course.name);

    void openIconPicker() {
      showGoogleIconPicker(
        context,
        itemKey: iconKey,
        itemLabel: course.name,
      );
    }

    return ValueListenableBuilder<Map<String, String>>(
      valueListenable: GoogleIconService.instance.customIconsNotifier,
      builder: (context, customIcons, _) {
        final customIconId = customIcons[iconKey];

        if (isGridTile) {
          return Material(
            color: cs.surfaceContainer,
            borderRadius: M3Shapes.cardRadius,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              onLongPress: openIconPicker,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  borderRadius: M3Shapes.cardRadius,
                  border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.22),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: isGeneral
                                ? cs.surfaceContainerHighest
                                : cs.primaryContainer.withValues(alpha: 0.8),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Center(
                            child: OnlineGoogleIcon(
                              iconId: customIconId,
                              fallbackIcon: isGeneral
                                  ? Icons.dashboard_customize_rounded
                                  : Icons.folder_rounded,
                              size: 22,
                              color: isGeneral
                                  ? cs.onSurfaceVariant
                                  : cs.onPrimaryContainer,
                            ),
                          ),
                        ),
                        const Spacer(),
                        Icon(
                          Icons.arrow_forward_rounded,
                          size: 18,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.65),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Text(
                      course.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                        letterSpacing: -0.2,
                        height: 1.22,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${course.count} ${course.count == 1 ? 'resource' : 'resources'}',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        return Material(
          color: cs.surfaceContainerLow,
          borderRadius: M3Shapes.largeRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            onLongPress: openIconPicker,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              decoration: BoxDecoration(
                borderRadius: M3Shapes.largeRadius,
                border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.28),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: isGeneral
                          ? cs.surfaceContainerHighest
                          : cs.primaryContainer.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Center(
                      child: OnlineGoogleIcon(
                        iconId: customIconId,
                        fallbackIcon: isGeneral
                            ? Icons.dashboard_customize_rounded
                            : Icons.menu_book_rounded,
                        size: 20,
                        color: isGeneral
                            ? cs.onSurfaceVariant
                            : cs.onPrimaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          course.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface,
                            letterSpacing: -0.15,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${course.count} ${course.count == 1 ? 'resource' : 'resources'}',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Bottom sheet for filtering or jumping between courses in the current scope.
class AcademicCoursePickerSheet extends StatelessWidget {
  final List<AcademicCourseSummary> courses;
  final String? selectedCourse;
  final ValueChanged<String?> onSelect;

  const AcademicCoursePickerSheet({
    super.key,
    required this.courses,
    required this.selectedCourse,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Center(
      heightFactor: 1.0,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.78,
          ),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: cs.outlineVariant,
                      borderRadius: M3Shapes.fullRadius,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Filter by Course',
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                      ),
                    ),
                    if (selectedCourse != null)
                      TextButton(
                        onPressed: () {
                          onSelect(null);
                          Navigator.pop(context);
                        },
                        child: const Text('All courses'),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (courses.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 32),
              child: Text(
                'No courses in this semester yet.',
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  color: cs.onSurfaceVariant,
                ),
              ),
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                itemCount: courses.length,
                separatorBuilder: (_, _) => const SizedBox(height: 6),
                itemBuilder: (context, index) {
                  final course = courses[index];
                  final active = selectedCourse?.toLowerCase() ==
                      course.name.toLowerCase();
                  return ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: M3Shapes.mediumRadius,
                    ),
                    tileColor: active
                        ? cs.primaryContainer.withValues(alpha: 0.72)
                        : cs.surfaceContainer,
                    title: Text(
                      course.name,
                      style: GoogleFonts.inter(
                        fontSize: 14.5,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        color:
                            active ? cs.onPrimaryContainer : cs.onSurface,
                      ),
                    ),
                    trailing: Text(
                      '${course.count}',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: active
                            ? cs.onPrimaryContainer
                            : cs.onSurfaceVariant,
                      ),
                    ),
                    onTap: () {
                      onSelect(active ? null : course.name);
                      Navigator.pop(context);
                    },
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

// ── Branch Switcher Bottom Sheet ─────────────────────────────────────────────

class AcademicBranchPickerSheet extends StatefulWidget {
  final String selectedBranch;
  final String? profileBranch;
  final List<String> branches;
  final ValueChanged<String> onSelect;

  const AcademicBranchPickerSheet({
    super.key,
    required this.selectedBranch,
    this.profileBranch,
    required this.branches,
    required this.onSelect,
  });

  @override
  State<AcademicBranchPickerSheet> createState() =>
      _AcademicBranchPickerSheetState();
}

class _AcademicBranchPickerSheetState extends State<AcademicBranchPickerSheet> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final allOptions = [
      AcademicResource.allBranchesValue,
      ...widget.branches,
    ];
    final filtered = allOptions.where((b) {
      if (_query.isEmpty) return true;
      return b.toLowerCase().contains(_query.toLowerCase());
    }).toList();

    return Center(
      heightFactor: 1.0,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: DraggableScrollableSheet(
      initialChildSize: 0.72,
      minChildSize: 0.48,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 12),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.outlineVariant,
                  borderRadius: M3Shapes.fullRadius,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 18, 22, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Switch Branch',
                      style: GoogleFonts.inter(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Explore 8 semesters of notes & files for any engineering branch.',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _searchController,
                      onChanged: (v) => setState(() => _query = v.trim()),
                      style: GoogleFonts.inter(
                        fontSize: 14.5,
                        color: cs.onSurface,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Filter branches...',
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          color: cs.onSurfaceVariant,
                          size: 20,
                        ),
                        filled: true,
                        fillColor: cs.surfaceContainerHigh,
                        border: OutlineInputBorder(
                          borderRadius: M3Shapes.fullRadius,
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: M3Shapes.fullRadius,
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: M3Shapes.fullRadius,
                          borderSide: BorderSide(
                            color: cs.primary,
                            width: 1.5,
                          ),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.separated(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final branch = filtered[index];
                    final isSelected =
                        branch.toLowerCase() == widget.selectedBranch.toLowerCase();
                    final isProfile = widget.profileBranch != null &&
                        branch.toLowerCase() ==
                            widget.profileBranch!.toLowerCase();

                    return Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          widget.onSelect(branch);
                          Navigator.pop(context);
                        },
                        borderRadius: BorderRadius.circular(18),
                        child: Ink(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? cs.primaryContainer
                                : cs.surfaceContainer,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                branch == AcademicResource.allBranchesValue
                                    ? Icons.hub_outlined
                                    : Icons.school_outlined,
                                size: 20,
                                color: isSelected
                                    ? cs.onPrimaryContainer
                                    : cs.onSurfaceVariant,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  branch,
                                  style: GoogleFonts.inter(
                                    fontSize: 14.5,
                                    fontWeight: isSelected
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: isSelected
                                        ? cs.onPrimaryContainer
                                        : cs.onSurface,
                                  ),
                                ),
                              ),
                              if (isProfile) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? cs.onPrimaryContainer
                                            .withValues(alpha: 0.14)
                                        : cs.secondaryContainer,
                                    borderRadius: M3Shapes.fullRadius,
                                  ),
                                  child: Text(
                                    'My Branch',
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: isSelected
                                          ? cs.onPrimaryContainer
                                          : cs.onSecondaryContainer,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              if (isSelected)
                                Icon(
                                  Icons.check_circle_rounded,
                                  size: 20,
                                  color: cs.onPrimaryContainer,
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
          ),
        );
      },
        ),
      ),
    );
  }
}

// ── Upload Resource Composer & Sheet ─────────────────────────────────────────

class _PickedAttachment {
  final File? file;
  final Uint8List? bytes;
  final String fileName;
  final int sizeBytes;

  const _PickedAttachment({
    this.file,
    this.bytes,
    required this.fileName,
    required this.sizeBytes,
  });

  String get extension => fileName.contains('.')
      ? fileName.split('.').last.trim().toLowerCase()
      : '';
}

/// Modal bottom sheet wrapper around [AcademicUploadComposer].
class AcademicUploadSheet extends StatelessWidget {
  final String initialBranch;
  final int initialSemester;
  final List<String> branches;
  final String universityId;

  const AcademicUploadSheet({
    super.key,
    required this.initialBranch,
    required this.initialSemester,
    required this.branches,
    required this.universityId,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final maxWidth = size.width >= 760 ? 920.0 : 620.0;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Center(
        heightFactor: 1.0,
        child: Container(
          constraints: BoxConstraints(
            maxWidth: maxWidth,
            maxHeight: size.height * 0.9,
          ),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: AcademicUploadComposer(
            initialBranch: initialBranch,
            initialSemester: initialSemester,
            branches: branches,
            universityId: universityId,
            isSheet: true,
            onPublished: (created) => Navigator.pop(context, created),
            onCancel: () => Navigator.pop(context),
          ),
        ),
      ),
    );
  }
}

/// Minimal, single-flow Interceptor upload composer shared by the full page
/// and sheet entry points.
class AcademicUploadComposer extends StatefulWidget {
  final String initialBranch;
  final int initialSemester;
  final List<String> branches;
  final String universityId;
  final List<String> existingSubjects;
  final String? initialSubject;
  final AcademicResource? editingResource;
  final bool isSheet;
  final ValueChanged<AcademicResource> onPublished;
  final VoidCallback onCancel;
  final ValueChanged<bool>? onUploadingChanged;

  const AcademicUploadComposer({
    super.key,
    required this.initialBranch,
    required this.initialSemester,
    required this.branches,
    required this.universityId,
    this.existingSubjects = const [],
    this.initialSubject,
    this.editingResource,
    this.isSheet = false,
    required this.onPublished,
    required this.onCancel,
    this.onUploadingChanged,
  });

  @override
  State<AcademicUploadComposer> createState() => _AcademicUploadComposerState();
}

class _AcademicUploadComposerState extends State<AcademicUploadComposer> {
  final _titleController = TextEditingController();
  final _subjectController = TextEditingController();
  final _descController = TextEditingController();
  final _linkController = TextEditingController();
  final _tagController = TextEditingController();

  final _subjectFocusNode = FocusNode();
  final _noteFocusNode = FocusNode();
  final _tagFocusNode = FocusNode();
  final _imagePicker = ImagePicker();

  late String _branch;
  late int _semester;
  AcademicResourceType _type = AcademicResourceType.file;
  final List<String> _tags = ['Notes'];

  _PickedAttachment? _docAttachment;
  _PickedAttachment? _imageAttachment;
  bool _removedExistingAttachment = false;
  String? _customIconId;

  bool _showOptionalNote = false;
  bool _markdownPreviewMode = false;
  bool _showTagInput = false;
  bool _isUploading = false;
  String _uploadStatus = '';
  double _uploadProgress = 0.0;
  String? _errorText;

  bool get _isEditing => widget.editingResource != null;

  bool get _hasExistingRemoteFile =>
      _isEditing &&
      !_removedExistingAttachment &&
      widget.editingResource!.hasAttachmentFile &&
      !widget.editingResource!.isImageAttachment;

  bool get _hasExistingRemoteImage =>
      _isEditing &&
      !_removedExistingAttachment &&
      widget.editingResource!.hasAttachmentFile &&
      widget.editingResource!.isImageAttachment;

  static const List<AcademicResourceType> _typeOrder = [
    AcademicResourceType.file,
    AcademicResourceType.image,
    AcademicResourceType.text,
    AcademicResourceType.link,
  ];

  @override
  void initState() {
    super.initState();
    final editing = widget.editingResource;
    if (editing != null) {
      _branch = editing.branch;
      _semester = editing.semester.clamp(1, 8);
      _type = editing.type;
      _titleController.text = editing.title;
      _subjectController.text = editing.subject;
      _descController.text = editing.description;
      _linkController.text = editing.externalUrl ?? '';
      _tags
        ..clear()
        ..addAll(editing.tags.isNotEmpty ? editing.tags : const ['Notes']);
      _showOptionalNote = editing.description.trim().isNotEmpty;
      _customIconId = editing.customIconId;
    } else {
      _branch = widget.initialBranch;
      _semester = widget.initialSemester.clamp(1, 8);
      if (widget.initialSubject != null &&
          widget.initialSubject!.trim().isNotEmpty &&
          widget.initialSubject!.trim().toLowerCase() !=
              AcademicResource.generalSubjectLabel.toLowerCase()) {
        _subjectController.text = widget.initialSubject!.trim();
      }
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _subjectController.dispose();
    _descController.dispose();
    _linkController.dispose();
    _tagController.dispose();
    _subjectFocusNode.dispose();
    _noteFocusNode.dispose();
    _tagFocusNode.dispose();
    super.dispose();
  }

  _PickedAttachment? get _activeAttachment => switch (_type) {
        AcademicResourceType.file => _docAttachment,
        AcademicResourceType.image => _imageAttachment,
        _ => null,
      };

  void _clearError() {
    if (_errorText != null) {
      setState(() => _errorText = null);
    }
  }

  void _setError(String message) {
    setState(() => _errorText = message);
  }

  void _setUploading(bool value, {String? status, double? progress}) {
    setState(() {
      _isUploading = value;
      if (value) _errorText = null;
      if (status != null) _uploadStatus = status;
      if (progress != null) _uploadProgress = progress;
    });
    widget.onUploadingChanged?.call(value);
  }

  void _addCustomTag() {
    final raw = _tagController.text.trim();
    if (raw.isEmpty) return;
    if (!_tags.any((t) => t.toLowerCase() == raw.toLowerCase())) {
      setState(() {
        _errorText = null;
        _tags.add(raw);
      });
    }
    _tagController.clear();
  }

  void _togglePresetTag(String tag) {
    HapticFeedback.selectionClick();
    setState(() {
      _errorText = null;
      final existingIdx =
          _tags.indexWhere((t) => t.toLowerCase() == tag.toLowerCase());
      if (existingIdx >= 0) {
        _tags.removeAt(existingIdx);
      } else {
        _tags.add(tag);
      }
    });
  }

  Future<void> _pickAnyFile() async {
    try {
      final picked = await FileUploadService().pickFileData();
      if (picked == null) return;
      if (!mounted) return;
      setState(() {
        _errorText = null;
        _docAttachment = _PickedAttachment(
          file: picked.file,
          bytes: picked.bytes,
          fileName: picked.fileName,
          sizeBytes: picked.sizeBytes,
        );
        if (_titleController.text.trim().isEmpty) {
          final base = picked.fileName.contains('.')
              ? picked.fileName.substring(0, picked.fileName.lastIndexOf('.'))
              : picked.fileName;
          _titleController.text = base.replaceAll('_', ' ');
        }
      });
    } catch (e) {
      if (mounted) _setError(e.toString());
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final xFile = await _imagePicker.pickImage(
        source: source,
        imageQuality: 88,
      );
      if (xFile == null) return;

      File? file;
      Uint8List? bytes;
      int size;

      if (kIsWeb) {
        bytes = await xFile.readAsBytes();
        size = bytes.length;
      } else {
        file = File(xFile.path);
        size = await file.length();
      }

      if (size > kHardLimitBytes) {
        if (mounted) _setError('Image exceeds 15 MB limit.');
        return;
      }
      if (!mounted) return;
      setState(() {
        _errorText = null;
        _imageAttachment = _PickedAttachment(
          file: file,
          bytes: bytes,
          fileName: xFile.name,
          sizeBytes: size,
        );
      });
    } catch (e) {
      if (mounted) _setError('Could not pick image: $e');
    }
  }

  Future<void> _pasteLink() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      showUtopiaSnackBar(
        context,
        message: 'Clipboard is empty.',
        tone: UtopiaSnackBarTone.info,
      );
      return;
    }
    HapticFeedback.selectionClick();
    _clearError();
    _linkController.text = text;
  }

  Future<void> _pickResourceIcon() async {
    if (_isUploading) return;
    FocusScope.of(context).unfocus();
    final label = _titleController.text.trim().isNotEmpty
        ? _titleController.text.trim()
        : switch (_type) {
            AcademicResourceType.file => 'this file',
            AcademicResourceType.image => 'this image',
            AcademicResourceType.text => 'this note',
            AcademicResourceType.link => 'this link',
          };
    final picked = await showGoogleIconPicker(
      context,
      itemKey: widget.editingResource != null
          ? GoogleIconService.resourceKey(widget.editingResource!.id)
          : 'draft',
      itemLabel: label,
      initialIconId: _customIconId,
      persistSelection: false,
    );
    if (!mounted || picked == null) return;
    setState(() {
      _customIconId = picked.isEmpty ? null : picked;
    });
  }

  Future<void> _openDestinationSheet() async {
    if (_isUploading) return;
    FocusScope.of(context).unfocus();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _UploadDestinationSheet(
        selectedBranch: _branch,
        selectedSemester: _semester,
        branches: widget.branches,
        onSelectSemester: (sem) => setState(() => _semester = sem),
        onSelectBranch: (branch) => setState(() => _branch = branch),
      ),
    );
  }

  Future<void> _submit() async {
    if (_isUploading) return;
    final title = _titleController.text.trim();
    final desc = _descController.text.trim();
    final link = _linkController.text.trim();
    final attachment = _activeAttachment;

    if (title.isEmpty) {
      _setError('Please add a clear title.');
      return;
    }

    if (_type == AcademicResourceType.text && desc.isEmpty) {
      _setError('Please enter the study notes content.');
      return;
    }

    final hasRetainedAttachment = (_type == AcademicResourceType.file &&
            _hasExistingRemoteFile) ||
        (_type == AcademicResourceType.image && _hasExistingRemoteImage);

    if ((_type == AcademicResourceType.file ||
            _type == AcademicResourceType.image) &&
        attachment == null &&
        !hasRetainedAttachment) {
      _setError(
        _type == AcademicResourceType.image
            ? 'Please select an image to upload.'
            : 'Please choose a file to upload.',
      );
      return;
    }

    if (_type == AcademicResourceType.link &&
        (link.isEmpty || Uri.tryParse(link)?.hasScheme != true)) {
      _setError('Please enter a valid URL starting with http:// or https://.');
      return;
    }

    if (_tags.isEmpty) {
      _setError(
        'Select or add at least one tag so classmates can find this.',
      );
      return;
    }

    _setUploading(
      true,
      status: _isEditing ? 'Saving changes...' : 'Preparing upload...',
      progress: 0.08,
    );

    try {
      final rawSubject = _subjectController.text.trim();
      final matchedExisting = widget.existingSubjects.firstWhere(
        (s) => s.toLowerCase() == rawSubject.toLowerCase(),
        orElse: () => rawSubject,
      );
      void progressCb(String status, double progress) {
        if (mounted) {
          setState(() {
            _uploadStatus = status;
            _uploadProgress = progress;
          });
        }
      }

      final AcademicResource result;
      if (_isEditing) {
        result = await AcademicsService.instance.updateResource(
          existing: widget.editingResource!,
          title: title,
          branch: _branch,
          semester: _semester,
          type: _type,
          tags: _tags,
          description: desc,
          subject: matchedExisting,
          newAttachmentFile: attachment?.file,
          newAttachmentBytes: attachment?.bytes,
          newAttachmentFileName: attachment?.fileName,
          newAttachmentSizeBytes: attachment?.sizeBytes,
          removeExistingAttachment: _removedExistingAttachment,
          externalUrl: _type == AcademicResourceType.link ? link : null,
          customIconId: _customIconId,
          clearCustomIcon: _customIconId == null,
          onProgress: progressCb,
        );
      } else {
        result = await AcademicsService.instance.uploadResource(
          title: title,
          branch: _branch,
          semester: _semester,
          type: _type,
          tags: _tags,
          description: desc,
          subject: matchedExisting,
          attachmentFile: attachment?.file,
          attachmentBytes: attachment?.bytes,
          attachmentFileName: attachment?.fileName,
          attachmentSizeBytes: attachment?.sizeBytes,
          externalUrl: _type == AcademicResourceType.link ? link : null,
          universityId: widget.universityId,
          customIconId: _customIconId,
          onProgress: progressCb,
        );
      }

      if (mounted) {
        _setUploading(false);
        widget.onPublished(result);
      }
    } catch (e) {
      if (mounted) {
        _setUploading(false);
        _setError('${_isEditing ? 'Save' : 'Upload'} failed: $e');
      }
    }
  }

  InputDecoration _flatFieldDecoration({
    required ColorScheme cs,
    required String hint,
    Widget? prefixIcon,
    Widget? suffixIcon,
    EdgeInsetsGeometry contentPadding = const EdgeInsets.symmetric(
      horizontal: 18,
      vertical: 15,
    ),
  }) {
    return InputDecoration(
      hintText: hint,
      hintStyle: GoogleFonts.inter(
        color: cs.onSurfaceVariant.withValues(alpha: 0.55),
        fontSize: 14,
        fontWeight: FontWeight.w400,
      ),
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      filled: false,
      isDense: true,
      contentPadding: contentPadding,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
    );
  }

  Future<void> _openFullMarkdownEditor() async {
    if (_isUploading) return;
    FocusScope.of(context).unfocus();
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => MinimalMarkdownEditorScreen(
          controller: _descController,
          title: _titleController.text.trim().isNotEmpty
              ? _titleController.text.trim()
              : 'Study Notes',
        ),
      ),
    );
    if (mounted) _clearError();
  }

  Widget _buildMarkdownNotesSection(ColorScheme cs) {
    final isTextPrimary = _type == AcademicResourceType.text;
    final noteHint = isTextPrimary
        ? 'Write formulas, important questions, or study notes (Markdown supported)...'
        : 'Optional context or instructions...';

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 680;

        Widget buildEditor({required bool expands}) {
          return TextField(
            controller: _descController,
            focusNode: _noteFocusNode,
            enabled: !_isUploading,
            onChanged: (_) => _clearError(),
            textCapitalization: TextCapitalization.sentences,
            expands: expands,
            minLines: expands ? null : (isTextPrimary ? 5 : 2),
            maxLines: expands ? null : 10,
            textAlignVertical:
                expands ? TextAlignVertical.top : TextAlignVertical.center,
            style: GoogleFonts.inter(
              color: cs.onSurface,
              fontSize: 14,
              height: 1.5,
            ),
            decoration: _flatFieldDecoration(
              cs: cs,
              hint: noteHint,
              contentPadding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
            ),
          );
        }

        Widget buildLivePreview({required EdgeInsets padding}) {
          return ValueListenableBuilder<TextEditingValue>(
            valueListenable: _descController,
            builder: (context, val, _) {
              return SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: padding,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: MinimalMarkdownView(
                    data: val.text,
                    baseFontSize: 14,
                    emptyHint: isWide
                        ? 'Live Markdown preview updates as you type...'
                        : 'Switch to Write to add Markdown notes.',
                  ),
                ),
              );
            },
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Divider(
              height: 1,
              thickness: 0.8,
              indent: 18,
              endIndent: 18,
              color: cs.outlineVariant.withValues(alpha: 0.22),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 10, 2),
              child: Row(
                children: [
                  Text(
                    'Markdown',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.8),
                    ),
                  ),
                  const Spacer(),
                  if (isWide)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: cs.primaryContainer.withValues(alpha: 0.65),
                        borderRadius: M3Shapes.fullRadius,
                      ),
                      child: Text(
                        'Live Preview',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: cs.onPrimaryContainer,
                        ),
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHigh,
                        borderRadius: M3Shapes.fullRadius,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _ComposerNotePill(
                            label: 'Write',
                            selected: !_markdownPreviewMode,
                            onTap: _isUploading
                                ? null
                                : () => setState(
                                    () => _markdownPreviewMode = false,
                                  ),
                          ),
                          _ComposerNotePill(
                            label: 'Live',
                            selected: _markdownPreviewMode,
                            onTap: _isUploading
                                ? null
                                : () => setState(
                                    () => _markdownPreviewMode = true,
                                  ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(width: 4),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: _isUploading ? null : _openFullMarkdownEditor,
                    tooltip: 'Expand editor',
                    icon: Icon(
                      Icons.open_in_full_rounded,
                      size: 16,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (isWide)
              SizedBox(
                height: isTextPrimary ? 220 : 145,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: buildEditor(expands: true)),
                    VerticalDivider(
                      width: 1,
                      thickness: 0.8,
                      indent: 6,
                      endIndent: 12,
                      color: cs.outlineVariant.withValues(alpha: 0.25),
                    ),
                    Expanded(
                      child: buildLivePreview(
                        padding: const EdgeInsets.fromLTRB(16, 10, 18, 14),
                      ),
                    ),
                  ],
                ),
              )
            else if (_markdownPreviewMode)
              ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: isTextPrimary ? 120 : 72,
                  maxHeight: 260,
                ),
                child: buildLivePreview(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
                ),
              )
            else
              buildEditor(expands: false),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final customTags = _tags
        .where(
          (t) => !kAcademicPresetTags.any(
            (p) => p.toLowerCase() == t.toLowerCase(),
          ),
        )
        .toList();
    final showNoteField =
        _type == AcademicResourceType.text || _showOptionalNote;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusScope.of(context).unfocus(),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isDesktop = !widget.isSheet && constraints.maxWidth >= 860;

          if (isDesktop) {
            return Column(
              children: [
                _buildComposerHeader(cs, isDesktop: true),
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(28, 6, 28, 36),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 7,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildTypeSwitcher(cs),
                              AnimatedSize(
                                duration: const Duration(milliseconds: 200),
                                curve: Curves.easeOutCubic,
                                alignment: Alignment.topCenter,
                                child: _buildPrimaryZone(cs, isDesktop: true),
                              ),
                              const SizedBox(height: 14),
                              _buildDetailsCard(
                                cs,
                                isDesktop: true,
                                showNoteField: showNoteField,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 24),
                        SizedBox(
                          width: 340,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildDestinationCard(cs),
                              const SizedBox(height: 14),
                              _buildDesktopTagsCard(cs, customTags),
                              const SizedBox(height: 14),
                              _buildSubmitFooter(cs, isDesktop: true),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          }

          return Column(
            mainAxisSize: widget.isSheet ? MainAxisSize.min : MainAxisSize.max,
            children: [
              if (widget.isSheet) ...[
                const SizedBox(height: 12),
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant,
                    borderRadius: M3Shapes.fullRadius,
                  ),
                ),
              ],
              _buildComposerHeader(cs, isDesktop: false),
              Flexible(
                fit: widget.isSheet ? FlexFit.loose : FlexFit.tight,
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.only(top: 2, bottom: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: _buildTypeSwitcher(cs),
                      ),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topCenter,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: _buildPrimaryZone(cs, isDesktop: false),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: _buildDetailsCard(
                          cs,
                          isDesktop: false,
                          showNoteField: showNoteField,
                        ),
                      ),
                      const SizedBox(height: 16),
                      _buildMobileTagsSection(cs, customTags),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: _buildSubmitFooter(cs, isDesktop: false),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildComposerHeader(ColorScheme cs, {required bool isDesktop}) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        isDesktop ? 28 : 20,
        widget.isSheet ? 14 : 18,
        isDesktop ? 28 : 14,
        12,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (!widget.isSheet) ...[
            IconButton(
              onPressed: _isUploading ? null : widget.onCancel,
              icon: const Icon(Icons.arrow_back_rounded),
              color: cs.onSurface,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              tooltip: 'Back',
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    text: _isEditing ? 'edit' : 'share',
                    style: GoogleFonts.inter(
                      color: cs.onSurface,
                      fontSize: widget.isSheet ? 24 : 32,
                      fontWeight: FontWeight.w700,
                      letterSpacing: widget.isSheet ? -0.8 : -1.2,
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
                GestureDetector(
                  onTap: _isUploading ? null : _openDestinationSheet,
                  behavior: HitTestBehavior.opaque,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          'Sem $_semester • $_branch',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            color: cs.onSurfaceVariant,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: cs.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (widget.isSheet)
            IconButton(
              onPressed: _isUploading ? null : widget.onCancel,
              icon: const Icon(Icons.close_rounded),
            )
          else if (!isDesktop)
            IconButton(
              onPressed: _isUploading ? null : _openDestinationSheet,
              tooltip: 'Change semester or branch',
              icon: Icon(
                Icons.tune_rounded,
                color: cs.onSurfaceVariant,
                size: 22,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTypeSwitcher(ColorScheme cs) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: M3Shapes.fullRadius,
      ),
      child: Row(
        children: _typeOrder.map((t) {
          final active = _type == t;
          final shortLabel = switch (t) {
            AcademicResourceType.file => 'File',
            AcademicResourceType.image => 'Image',
            AcademicResourceType.text => 'Note',
            AcademicResourceType.link => 'Link',
          };
          final icon = switch (t) {
            AcademicResourceType.file => Icons.attach_file_rounded,
            AcademicResourceType.image => Icons.image_outlined,
            AcademicResourceType.text => Icons.article_outlined,
            AcademicResourceType.link => Icons.link_rounded,
          };

          return Expanded(
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _isUploading
                    ? null
                    : () {
                        if (_type == t) return;
                        HapticFeedback.selectionClick();
                        setState(() {
                          _errorText = null;
                          _type = t;
                        });
                      },
                borderRadius: M3Shapes.fullRadius,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    vertical: 10,
                    horizontal: 6,
                  ),
                  decoration: BoxDecoration(
                    color: active ? cs.primaryContainer : Colors.transparent,
                    borderRadius: M3Shapes.fullRadius,
                  ),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            icon,
                            size: 16,
                            color: active
                                ? cs.onPrimaryContainer
                                : cs.onSurfaceVariant,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            shortLabel,
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight:
                                  active ? FontWeight.w700 : FontWeight.w500,
                              color: active
                                  ? cs.onPrimaryContainer
                                  : cs.onSurfaceVariant,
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
        }).toList(),
      ),
    );
  }

  Widget _buildDetailsCard(
    ColorScheme cs, {
    required bool isDesktop,
    required bool showNoteField,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _titleController,
            enabled: !_isUploading,
            onChanged: (_) => _clearError(),
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.next,
            style: GoogleFonts.inter(
              color: cs.onSurface,
              fontSize: 15.5,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.2,
            ),
            decoration: _flatFieldDecoration(
              cs: cs,
              hint: switch (_type) {
                AcademicResourceType.file => 'Title (e.g. Unit 3 OS Deadlocks)',
                AcademicResourceType.image => 'Title (e.g. Lab Circuit Diagram)',
                AcademicResourceType.text =>
                  'Title (e.g. Important Exam Formulas)',
                AcademicResourceType.link => 'Title (e.g. NPTEL DBMS Playlist)',
              },
            ),
          ),
          Divider(
            height: 1,
            thickness: 0.8,
            indent: 18,
            endIndent: 18,
            color: cs.outlineVariant.withValues(alpha: 0.22),
          ),
          if (widget.existingSubjects.isNotEmpty)
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _subjectController,
              builder: (context, subjectVal, _) {
                final current = subjectVal.text.trim().toLowerCase();
                final chips = <Widget>[
                  ...widget.existingSubjects.map((course) {
                    final selected = current == course.toLowerCase();
                    return ChoiceChip(
                      selected: selected,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      label: Text(course),
                      labelStyle: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        color: selected
                            ? cs.onPrimaryContainer
                            : cs.onSurfaceVariant,
                      ),
                      backgroundColor:
                          cs.surfaceContainerHighest.withValues(alpha: 0.65),
                      selectedColor: cs.primaryContainer,
                      side: BorderSide.none,
                      shape: const StadiumBorder(),
                      onSelected: _isUploading
                          ? null
                          : (_) {
                              HapticFeedback.selectionClick();
                              _subjectController.text = selected ? '' : course;
                            },
                    );
                  }),
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    avatar: Icon(
                      Icons.add_rounded,
                      size: 15,
                      color: cs.primary,
                    ),
                    label: Text(
                      'New course',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: cs.primary,
                      ),
                    ),
                    backgroundColor:
                        cs.surfaceContainerHighest.withValues(alpha: 0.45),
                    side: BorderSide.none,
                    shape: const StadiumBorder(),
                    onPressed: _isUploading
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            _subjectController.clear();
                            _subjectFocusNode.requestFocus();
                          },
                  ),
                ];

                if (isDesktop) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 2),
                    child: Wrap(spacing: 6, runSpacing: 6, children: chips),
                  );
                }

                return SizedBox(
                  height: 44,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 2),
                    children: chips
                        .map(
                          (chip) => Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: chip,
                          ),
                        )
                        .toList(),
                  ),
                );
              },
            ),
          TextField(
            controller: _subjectController,
            focusNode: _subjectFocusNode,
            enabled: !_isUploading,
            textCapitalization: TextCapitalization.words,
            textInputAction:
                showNoteField ? TextInputAction.next : TextInputAction.done,
            style: GoogleFonts.inter(
              color: cs.onSurface,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
            decoration: _flatFieldDecoration(
              cs: cs,
              hint: widget.existingSubjects.isEmpty
                  ? 'Course name (e.g. Operating Systems)'
                  : 'Course / Subject (pick above or type new)',
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 14,
              ),
            ),
          ),
          Divider(
            height: 1,
            thickness: 0.8,
            indent: 18,
            endIndent: 18,
            color: cs.outlineVariant.withValues(alpha: 0.22),
          ),
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: _isUploading ? null : _pickResourceIcon,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 11,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: _customIconId != null
                            ? cs.primaryContainer
                            : cs.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Center(
                        child: OnlineGoogleIcon(
                          iconId: _customIconId,
                          fallbackIcon: switch (_type) {
                            AcademicResourceType.text => Icons.article_rounded,
                            AcademicResourceType.image => Icons.image_rounded,
                            AcademicResourceType.link => Icons.link_rounded,
                            AcademicResourceType.file =>
                              iconForFileExtension(_docAttachment?.extension),
                          },
                          size: 18,
                          color: _customIconId != null
                              ? cs.onPrimaryContainer
                              : cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _customIconId != null
                            ? 'Icon: ${GoogleIconService.formatDisplayName(_customIconId!)}'
                            : 'Choose file icon (Google Icons)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: _customIconId != null
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: _customIconId != null
                              ? cs.onSurface
                              : cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (_customIconId != null)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Reset icon',
                        onPressed: _isUploading
                            ? null
                            : () => setState(() => _customIconId = null),
                        icon: Icon(
                          Icons.close_rounded,
                          size: 17,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    Text(
                      _customIconId != null ? 'Change' : 'Pick icon',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: cs.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (isDesktop &&
              _type != AcademicResourceType.text &&
              !_showOptionalNote) ...[
            Divider(
              height: 1,
              thickness: 0.8,
              indent: 18,
              endIndent: 18,
              color: cs.outlineVariant.withValues(alpha: 0.22),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: GestureDetector(
                  onTap: _isUploading
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          setState(() => _showOptionalNote = true);
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) _noteFocusNode.requestFocus();
                          });
                        },
                  behavior: HitTestBehavior.opaque,
                  child: Text(
                    '+ Add note',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: cs.primary,
                    ),
                  ),
                ),
              ),
            ),
          ],
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: showNoteField
                ? _buildMarkdownNotesSection(cs)
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildDestinationCard(ColorScheme cs) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              Icons.school_outlined,
              size: 19,
              color: cs.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Destination',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  'Sem $_semester • $_branch',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.tonal(
            onPressed: _isUploading ? null : _openDestinationSheet,
            style: FilledButton.styleFrom(
              shape: const StadiumBorder(),
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            child: const Text('Change'),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopTagsCard(ColorScheme cs, List<String> customTags) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Tags (${_tags.length})',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                ),
              ),
              const Spacer(),
              SizedBox(
                height: 30,
                child: _TagActionPill(
                  label: _showTagInput ? 'Done' : '+ Tag',
                  active: _showTagInput,
                  onTap: _isUploading
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          setState(() => _showTagInput = !_showTagInput);
                          if (_showTagInput) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) _tagFocusNode.requestFocus();
                            });
                          }
                        },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              ...customTags.map(
                (custom) => SizedBox(
                  height: 32,
                  child: _TagPill(
                    label: '#$custom',
                    selected: true,
                    isCustom: true,
                    onTap: _isUploading
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            setState(() => _tags.remove(custom));
                          },
                  ),
                ),
              ),
              ...kAcademicPresetTags.map((tag) {
                final selected = _tags.any(
                  (t) => t.toLowerCase() == tag.toLowerCase(),
                );
                return SizedBox(
                  height: 32,
                  child: _TagPill(
                    label: '#$tag',
                    selected: selected,
                    onTap: _isUploading ? null : () => _togglePresetTag(tag),
                  ),
                );
              }),
            ],
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: _showTagInput
                ? Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: _buildCustomTagInput(
                      cs,
                      bgColor: cs.surfaceContainerHigh,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileTagsSection(ColorScheme cs, List<String> customTags) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Tags (${_tags.length})',
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurfaceVariant,
                ),
              ),
              if (_type != AcademicResourceType.text && !_showOptionalNote)
                GestureDetector(
                  onTap: _isUploading
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          setState(() => _showOptionalNote = true);
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) _noteFocusNode.requestFocus();
                          });
                        },
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      '+ Add note',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: cs.primary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 20),
            children: [
              _TagActionPill(
                label: _showTagInput ? 'Done' : '+ Tag',
                active: _showTagInput,
                onTap: _isUploading
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        setState(() => _showTagInput = !_showTagInput);
                        if (_showTagInput) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) _tagFocusNode.requestFocus();
                          });
                        }
                      },
              ),
              const SizedBox(width: 8),
              ...customTags.map(
                (custom) => Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _TagPill(
                    label: '#$custom',
                    selected: true,
                    isCustom: true,
                    onTap: _isUploading
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            setState(() => _tags.remove(custom));
                          },
                  ),
                ),
              ),
              ...kAcademicPresetTags.map((tag) {
                final selected = _tags.any(
                  (t) => t.toLowerCase() == tag.toLowerCase(),
                );
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _TagPill(
                    label: '#$tag',
                    selected: selected,
                    onTap: _isUploading ? null : () => _togglePresetTag(tag),
                  ),
                );
              }),
            ],
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          child: _showTagInput
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                  child: _buildCustomTagInput(cs, bgColor: cs.surfaceContainer),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  Widget _buildCustomTagInput(ColorScheme cs, {required Color bgColor}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: M3Shapes.fullRadius,
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _tagController,
              focusNode: _tagFocusNode,
              enabled: !_isUploading,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _addCustomTag(),
              style: GoogleFonts.inter(fontSize: 13.5, color: cs.onSurface),
              decoration: _flatFieldDecoration(
                cs: cs,
                hint: 'Custom tag (e.g. Unit-4, R23)',
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
          const SizedBox(width: 6),
          FilledButton.tonal(
            onPressed: _isUploading ? null : _addCustomTag,
            style: FilledButton.styleFrom(
              shape: const StadiumBorder(),
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            ),
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }

  Widget _buildSubmitFooter(ColorScheme cs, {required bool isDesktop}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          child: _errorText != null
              ? Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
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
                            _errorText!,
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: cs.onErrorContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        if (_isUploading)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const M3ExpressiveShapeLoader(size: 44),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        _uploadStatus,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                M3ExpressiveWavyProgress(progress: _uploadProgress),
              ],
            ),
          )
        else
          SizedBox(
            width: double.infinity,
            height: isDesktop ? 50 : 52,
            child: FilledButton.icon(
              onPressed: _submit,
              icon: Icon(
                _isEditing ? Icons.check_rounded : Icons.cloud_upload_rounded,
                size: 20,
              ),
              label: Text(
                _isEditing ? 'Save changes' : 'Publish to Sem $_semester',
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: FilledButton.styleFrom(
                shape: const StadiumBorder(),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPrimaryZone(ColorScheme cs, {required bool isDesktop}) {
    if (_type == AcademicResourceType.text) {
      return const SizedBox.shrink();
    }

    if (_type == AcademicResourceType.file) {
      final editing = widget.editingResource;
      final existingName = _docAttachment == null && _hasExistingRemoteFile
          ? ((editing?.fileName?.trim().isNotEmpty == true)
              ? editing!.fileName!
              : 'Uploaded file')
          : null;
      return Padding(
        padding: const EdgeInsets.only(top: 14),
        child: _FileAttachmentCard(
          attachment: _docAttachment,
          existingFileName: existingName,
          existingExtension: editing?.resolvedExtension,
          existingSizeLabel: editing?.formattedSize,
          isDesktop: isDesktop,
          onPick: _isUploading ? null : _pickAnyFile,
          onClear: _isUploading
              ? null
              : () => setState(() {
                    _docAttachment = null;
                    _removedExistingAttachment = true;
                  }),
        ),
      );
    }

    if (_type == AcademicResourceType.image) {
      final editing = widget.editingResource;
      final showExistingImage =
          _imageAttachment == null && _hasExistingRemoteImage;
      final previewHeight = isDesktop ? 220.0 : 164.0;
      return Padding(
        padding: const EdgeInsets.only(top: 14),
        child: _imageAttachment != null || showExistingImage
            ? Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: _imageAttachment != null
                        ? (_imageAttachment!.bytes != null
                            ? Image.memory(
                                _imageAttachment!.bytes!,
                                height: previewHeight,
                                width: double.infinity,
                                fit: BoxFit.cover,
                              )
                            : Image.file(
                                _imageAttachment!.file!,
                                height: previewHeight,
                                width: double.infinity,
                                fit: BoxFit.cover,
                              ))
                        : Image.network(
                            editing!.fileUrl!,
                            height: previewHeight,
                            width: double.infinity,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              height: previewHeight,
                              color: cs.surfaceContainer,
                              alignment: Alignment.center,
                              child: Icon(
                                Icons.broken_image_outlined,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                  ),
                  Positioned(
                    left: 10,
                    bottom: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        borderRadius: M3Shapes.fullRadius,
                      ),
                      child: Text(
                        _imageAttachment != null
                            ? AcademicsOfflineService.formatBytes(
                                _imageAttachment!.sizeBytes,
                              )
                            : 'Current image',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: IconButton.filledTonal(
                      onPressed: _isUploading
                          ? null
                          : () => setState(() {
                                _imageAttachment = null;
                                _removedExistingAttachment = true;
                              }),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  ),
                ],
              )
            : Row(
                children: [
                  Expanded(
                    child: _MediaSourceTile(
                      icon: Icons.photo_library_outlined,
                      label: 'Gallery',
                      onTap: _isUploading
                          ? null
                          : () => _pickImage(ImageSource.gallery),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _MediaSourceTile(
                      icon: Icons.camera_alt_outlined,
                      label: 'Camera',
                      onTap: _isUploading
                          ? null
                          : () => _pickImage(ImageSource.camera),
                    ),
                  ),
                ],
              ),
      );
    }

    // Link mode
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _linkController,
        builder: (context, value, _) {
          final hasText = value.text.trim().isNotEmpty;
          final normalizedPreview = LinkMetadataService.normalizeUrl(value.text);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: TextField(
                  controller: _linkController,
                  enabled: !_isUploading,
                  onChanged: (_) => _clearError(),
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.next,
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                  decoration: _flatFieldDecoration(
                    cs: cs,
                    hint: 'https://drive.google.com/...',
                    prefixIcon: Icon(
                      Icons.link_rounded,
                      size: 20,
                      color: cs.primary,
                    ),
                    suffixIcon: IconButton(
                      onPressed: _isUploading
                          ? null
                          : (hasText ? _linkController.clear : _pasteLink),
                      tooltip: hasText ? 'Clear URL' : 'Paste link',
                      icon: Icon(
                        hasText
                            ? Icons.close_rounded
                            : Icons.content_paste_rounded,
                        size: 18,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
              if (normalizedPreview != null)
                AcademicLinkPreviewCard(
                  url: normalizedPreview,
                  compact: true,
                  showCopyAction: false,
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ComposerNotePill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  const _ComposerNotePill({
    required this.label,
    required this.selected,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onTap!();
            },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? cs.primaryContainer : Colors.transparent,
          borderRadius: M3Shapes.fullRadius,
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _FileAttachmentCard extends StatelessWidget {
  final _PickedAttachment? attachment;
  final String? existingFileName;
  final String? existingExtension;
  final String? existingSizeLabel;
  final bool isDesktop;
  final VoidCallback? onPick;
  final VoidCallback? onClear;

  const _FileAttachmentCard({
    required this.attachment,
    this.existingFileName,
    this.existingExtension,
    this.existingSizeLabel,
    this.isDesktop = false,
    this.onPick,
    this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final item = attachment;
    final hasExisting = item == null && existingFileName != null;

    if (item == null && !hasExisting) {
      if (isDesktop) {
        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onPick,
            borderRadius: BorderRadius.circular(22),
            child: Ink(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      Icons.upload_file_rounded,
                      color: cs.onPrimaryContainer,
                      size: 25,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Choose a file',
                          style: GoogleFonts.inter(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: cs.onSurface,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'PDF, Docs, Slides, ZIP · max 9 MB',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.tonalIcon(
                    onPressed: onPick,
                    icon: const Icon(Icons.folder_open_rounded, size: 17),
                    label: const Text('Browse'),
                    style: FilledButton.styleFrom(
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 11,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }

      return Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPick,
          borderRadius: BorderRadius.circular(20),
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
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
                    color: cs.primaryContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    Icons.upload_file_rounded,
                    color: cs.onPrimaryContainer,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Choose a file',
                        style: GoogleFonts.inter(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'PDF, Docs, Slides, ZIP · max 9 MB',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.add_rounded, color: cs.primary, size: 22),
              ],
            ),
          ),
        ),
      );
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPick,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          decoration: BoxDecoration(
            color: cs.primaryContainer.withValues(alpha: 0.42),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  iconForFileExtension(
                    item?.extension ?? existingExtension ?? '',
                  ),
                  color: cs.onPrimaryContainer,
                  size: 21,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item?.fileName ?? existingFileName!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item != null
                          ? (item.sizeBytes > 0
                              ? AcademicsOfflineService.formatBytes(
                                  item.sizeBytes,
                                )
                              : 'Selected')
                          : '${(existingSizeLabel?.isNotEmpty == true) ? '$existingSizeLabel • ' : ''}Uploaded (tap to replace)',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: onClear,
                tooltip: 'Remove file',
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MediaSourceTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  const _MediaSourceTile({
    required this.icon,
    required this.label,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 12),
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 20, color: cs.primary),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TagPill extends StatelessWidget {
  final String label;
  final bool selected;
  final bool isCustom;
  final VoidCallback? onTap;

  const _TagPill({
    required this.label,
    required this.selected,
    this.isCustom = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = !selected
        ? cs.surfaceContainer
        : (isCustom ? cs.tertiaryContainer : cs.primaryContainer);
    final fg = !selected
        ? cs.onSurfaceVariant
        : (isCustom ? cs.onTertiaryContainer : cs.onPrimaryContainer);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: M3Shapes.fullRadius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: M3Shapes.fullRadius,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: fg,
                ),
              ),
              if (isCustom) ...[
                const SizedBox(width: 4),
                Icon(Icons.close_rounded, size: 13, color: fg),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TagActionPill extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback? onTap;

  const _TagActionPill({
    required this.label,
    required this.active,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: M3Shapes.fullRadius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            color: active ? cs.secondaryContainer : cs.surfaceContainerHigh,
            borderRadius: M3Shapes.fullRadius,
          ),
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: active ? cs.onSecondaryContainer : cs.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

class _UploadDestinationSheet extends StatefulWidget {
  final String selectedBranch;
  final int selectedSemester;
  final List<String> branches;
  final ValueChanged<String> onSelectBranch;
  final ValueChanged<int> onSelectSemester;

  const _UploadDestinationSheet({
    required this.selectedBranch,
    required this.selectedSemester,
    required this.branches,
    required this.onSelectBranch,
    required this.onSelectSemester,
  });

  @override
  State<_UploadDestinationSheet> createState() =>
      _UploadDestinationSheetState();
}

class _UploadDestinationSheetState extends State<_UploadDestinationSheet> {
  late String _branch;

  @override
  void initState() {
    super.initState();
    _branch = widget.selectedBranch;
  }

  Future<void> _pickBranch() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AcademicBranchPickerSheet(
        selectedBranch: _branch,
        branches: widget.branches,
        onSelect: (branch) {
          if (mounted) setState(() => _branch = branch);
          widget.onSelectBranch(branch);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Center(
      heightFactor: 1.0,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
          ),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 28),
            child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.outlineVariant,
                  borderRadius: M3Shapes.fullRadius,
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Publish to',
              style: GoogleFonts.inter(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 16),
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _pickBranch,
                borderRadius: BorderRadius.circular(18),
                child: Ink(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainer,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.school_outlined, size: 20, color: cs.primary),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Branch',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            Text(
                              _branch,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurface,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        'Switch',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: cs.primary,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: cs.primary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Semester',
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 4,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 2.1,
              children: List.generate(8, (index) {
                final sem = index + 1;
                final active = sem == widget.selectedSemester;
                return Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      widget.onSelectSemester(sem);
                      Navigator.pop(context);
                    },
                    borderRadius: BorderRadius.circular(14),
                    child: Ink(
                      decoration: BoxDecoration(
                        color: active ? cs.primary : cs.surfaceContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Center(
                        child: Text(
                          'Sem $sem',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight:
                                active ? FontWeight.w700 : FontWeight.w600,
                            color: active ? cs.onPrimary : cs.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ],
        ),
      ),
        ),
      ),
    );
  }
}

// ── Report Resource Bottom Sheet ─────────────────────────────────────────────

class AcademicReportSheet extends StatefulWidget {
  final AcademicResource resource;

  const AcademicReportSheet({super.key, required this.resource});

  @override
  State<AcademicReportSheet> createState() => _AcademicReportSheetState();
}

class _AcademicReportSheetState extends State<AcademicReportSheet> {
  String _selectedReason = kAcademicReportReasons.first;
  final _detailsController = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _detailsController.dispose();
    super.dispose();
  }

  Future<void> _submitReport() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      final result = await AcademicsService.instance.reportResource(
        resource: widget.resource,
        reason: _selectedReason,
        details: _detailsController.text,
      );
      if (mounted) {
        Navigator.pop(context, result);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _submitting = false);
        showUtopiaSnackBar(
          context,
          message: 'Could not send report: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Center(
      heightFactor: 1.0,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Container(
          padding: EdgeInsets.fromLTRB(22, 14, 22, 24 + bottomInset),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: cs.outlineVariant,
                borderRadius: M3Shapes.fullRadius,
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Report Resource',
            style: GoogleFonts.inter(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Resources reaching ${AcademicResource.autoHideReportThreshold} reports are automatically hidden and sent to Super Controls.',
            style: GoogleFonts.inter(
              fontSize: 12.5,
              color: cs.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: kAcademicReportReasons.map((reason) {
              final active = _selectedReason == reason;
              return ChoiceChip(
                selected: active,
                showCheckmark: false,
                label: Text(reason),
                labelStyle: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? cs.onErrorContainer : cs.onSurfaceVariant,
                ),
                backgroundColor: cs.surfaceContainer,
                selectedColor: cs.errorContainer,
                side: BorderSide.none,
                shape: const StadiumBorder(),
                onSelected: _submitting
                    ? null
                    : (_) => setState(() => _selectedReason = reason),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _detailsController,
            enabled: !_submitting,
            maxLines: 2,
            style: GoogleFonts.inter(fontSize: 13.5, color: cs.onSurface),
            decoration: InputDecoration(
              hintText: 'Optional note for moderators...',
              filled: true,
              fillColor: cs.surfaceContainer,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton(
              onPressed: _submitting ? null : _submitReport,
              style: FilledButton.styleFrom(
                backgroundColor: cs.error,
                foregroundColor: cs.onError,
                shape: const StadiumBorder(),
              ),
              child: _submitting
                  ? M3ExpressiveShapeLoader(
                      size: 24,
                      color: cs.onError,
                      showContainer: false,
                    )
                  : Text(
                      'Submit Report',
                      style: GoogleFonts.inter(fontWeight: FontWeight.w700),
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

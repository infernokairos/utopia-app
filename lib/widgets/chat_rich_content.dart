import 'dart:io';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/link_metadata_service.dart';
import 'm3_expressive_shape_loader.dart';

/// Adaptive layout metrics for Campus Chat & Friend Chat across phones,
/// foldables, tablets, and desktop windows.
class ChatAdaptiveMetrics {
  final double viewportWidth;
  final double availableWidth;
  final bool isCompactPhone;
  final bool isTablet;
  final bool isDesktop;
  final double horizontalPadding;
  final double maxContentWidth;
  final double maxBubbleWidth;
  final double maxMediaWidth;
  final double maxMediaHeight;

  const ChatAdaptiveMetrics._({
    required this.viewportWidth,
    required this.availableWidth,
    required this.isCompactPhone,
    required this.isTablet,
    required this.isDesktop,
    required this.horizontalPadding,
    required this.maxContentWidth,
    required this.maxBubbleWidth,
    required this.maxMediaWidth,
    required this.maxMediaHeight,
  });

  factory ChatAdaptiveMetrics.fromConstraints(
    BuildContext context, {
    double? maxWidthOverride,
  }) {
    final size = MediaQuery.sizeOf(context);
    final viewportWidth = size.width;
    final available = maxWidthOverride ?? viewportWidth;
    final isCompactPhone = available < 375;
    final isTablet = available >= 600 && available < 900;
    final isDesktop = viewportWidth >= 900 && available >= 540;

    final horizontalPadding = isDesktop
        ? 28.0
        : (isTablet ? 20.0 : (isCompactPhone ? 12.0 : 14.0));

    final maxContentWidth = isDesktop
        ? 860.0
        : (isTablet ? 700.0 : double.infinity);

    final effectiveRowWidth = maxContentWidth.isFinite
        ? math.min(available, maxContentWidth)
        : available;
    final innerWidth = math.max(240.0, effectiveRowWidth - (horizontalPadding * 2));

    final maxBubbleWidth = (available >= 600)
        ? math.min(innerWidth * 0.68, 520.0)
        : innerWidth * 0.80;

    final maxMediaWidth = (available >= 600)
        ? math.min(innerWidth * 0.56, 360.0)
        : math.min(innerWidth * 0.72, 310.0);

    final maxMediaHeight = (available >= 600) ? 360.0 : 300.0;

    return ChatAdaptiveMetrics._(
      viewportWidth: viewportWidth,
      availableWidth: available,
      isCompactPhone: isCompactPhone,
      isTablet: isTablet,
      isDesktop: isDesktop,
      horizontalPadding: horizontalPadding,
      maxContentWidth: maxContentWidth,
      maxBubbleWidth: maxBubbleWidth,
      maxMediaWidth: maxMediaWidth,
      maxMediaHeight: maxMediaHeight,
    );
  }
}

/// Proper modern grouped bubble corner geometry.
BorderRadius groupedChatBubbleRadius({
  required bool isMe,
  required bool isGroupedAbove,
  required bool isGroupedBelow,
  double outerRadius = 20.0,
  double innerRadius = 6.0,
}) {
  final outer = Radius.circular(outerRadius);
  final inner = Radius.circular(innerRadius);
  if (isMe) {
    return BorderRadius.only(
      topLeft: outer,
      bottomLeft: outer,
      topRight: isGroupedAbove ? inner : outer,
      bottomRight: isGroupedBelow ? inner : outer,
    );
  }
  return BorderRadius.only(
    topRight: outer,
    bottomRight: outer,
    topLeft: isGroupedAbove ? inner : outer,
    bottomLeft: isGroupedBelow ? inner : outer,
  );
}

Future<void> launchChatExternalUrl(String rawUrl) async {
  final normalized = LinkMetadataService.normalizeUrl(rawUrl) ?? rawUrl;
  final uri = Uri.tryParse(normalized);
  if (uri == null) return;
  HapticFeedback.lightImpact();
  if (await canLaunchUrl(uri)) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

/// Renders message text or captions with inline, tappable URLs.
class ChatLinkedText extends StatefulWidget {
  final String text;
  final TextStyle style;
  final Color linkColor;
  final TextAlign textAlign;

  const ChatLinkedText({
    super.key,
    required this.text,
    required this.style,
    required this.linkColor,
    this.textAlign = TextAlign.start,
  });

  @override
  State<ChatLinkedText> createState() => _ChatLinkedTextState();
}

class _ChatLinkedTextState extends State<ChatLinkedText> {
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();

    final links = LinkMetadataService.extractLinks(widget.text);
    if (links.isEmpty) {
      return Text(
        widget.text,
        style: widget.style,
        textAlign: widget.textAlign,
      );
    }

    final spans = <InlineSpan>[];
    var cursor = 0;

    for (final link in links) {
      if (link.start > cursor) {
        spans.add(
          TextSpan(
            text: widget.text.substring(cursor, link.start),
            style: widget.style,
          ),
        );
      }

      final recognizer = TapGestureRecognizer()
        ..onTap = () => launchChatExternalUrl(link.url);
      _recognizers.add(recognizer);

      spans.add(
        TextSpan(
          text: widget.text.substring(link.start, link.end),
          style: widget.style.copyWith(
            color: widget.linkColor,
            fontWeight: FontWeight.w500,
            decoration: TextDecoration.underline,
            decorationColor: widget.linkColor.withValues(alpha: 0.6),
          ),
          recognizer: recognizer,
        ),
      );
      cursor = link.end;
    }

    if (cursor < widget.text.length) {
      spans.add(
        TextSpan(
          text: widget.text.substring(cursor),
          style: widget.style,
        ),
      );
    }

    return Text.rich(
      TextSpan(children: spans),
      textAlign: widget.textAlign,
    );
  }
}

/// Sleek OpenGraph link preview card with instant domain fallback and smooth
/// metadata hydration.
class ChatLinkPreviewCard extends StatefulWidget {
  final String text;
  final bool isMe;
  final bool isDarkTheme;

  const ChatLinkPreviewCard({
    super.key,
    required this.text,
    required this.isMe,
    required this.isDarkTheme,
  });

  @override
  State<ChatLinkPreviewCard> createState() => _ChatLinkPreviewCardState();
}

class _ChatLinkPreviewCardState extends State<ChatLinkPreviewCard> {
  String? _url;
  LinkPreviewData? _data;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant ChatLinkPreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _resolve();
    }
  }

  void _resolve() {
    final nextUrl = LinkMetadataService.extractFirstUrl(widget.text);
    _url = nextUrl;
    if (nextUrl == null) {
      _data = null;
      return;
    }

    final cached = LinkMetadataService.instance.getCached(nextUrl);
    if (cached != null) {
      _data = cached;
      return;
    }

    _data = LinkPreviewData(
      url: nextUrl,
      host: LinkMetadataService.displayHost(nextUrl),
    );
    LinkMetadataService.instance.fetchMetadata(nextUrl).then((fetched) {
      if (!mounted || _url != nextUrl) return;
      setState(() => _data = fetched);
    });
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    if (url == null) return const SizedBox.shrink();

    final cs = Theme.of(context).colorScheme;
    final data = _data ??
        LinkPreviewData(
          url: url,
          host: LinkMetadataService.displayHost(url),
        );

    final surfaceColor = widget.isMe
        ? (widget.isDarkTheme
            ? Colors.black.withValues(alpha: 0.20)
            : Colors.white.withValues(alpha: 0.55))
        : cs.surfaceContainerHigh;

    final primaryText = widget.isMe ? cs.onPrimaryContainer : cs.onSurface;
    final secondaryText = widget.isMe
        ? cs.onPrimaryContainer.withValues(alpha: 0.72)
        : cs.onSurfaceVariant;
    final accentColor = widget.isMe ? cs.onPrimaryContainer : cs.primary;

    final hasImage = data.imageUrl != null && data.imageUrl!.isNotEmpty;
    final hasTitle = data.title != null && data.title!.isNotEmpty;
    final hasDescription =
        data.description != null && data.description!.isNotEmpty;
    final pathSummary = LinkMetadataService.displayPathSummary(url);
    final siteLabel = (data.siteName != null && data.siteName!.isNotEmpty)
        ? data.siteName!
        : data.host;

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: surfaceColor,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => launchChatExternalUrl(url),
          child: AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasImage)
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: CachedNetworkImage(
                      imageUrl: data.imageUrl!,
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.public_rounded,
                            size: 13,
                            color: accentColor,
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              siteLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                color: accentColor,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.1,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.arrow_outward_rounded,
                            size: 13,
                            color: secondaryText,
                          ),
                        ],
                      ),
                      if (hasTitle) ...[
                        const SizedBox(height: 4),
                        Text(
                          data.title!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            color: primaryText,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            height: 1.3,
                            letterSpacing: -0.1,
                          ),
                        ),
                      ] else if (pathSummary.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          '${data.host}$pathSummary',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            color: primaryText,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                      if (hasDescription) ...[
                        const SizedBox(height: 3),
                        Text(
                          data.description!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            color: secondaryText,
                            fontSize: 11.5,
                            height: 1.35,
                          ),
                        ),
                      ],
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

/// Borderless WhatsApp/iMessage-style image card.
///
/// - When standalone (no caption and no reply): renders pure edge-to-edge
///   rounded media with zero outer border/padding and a subtle bottom-right
///   translucent pill overlay for time/status.
/// - When paired with a caption or reply: keeps the image flush/borderless on
///   top & sides inside the tonal bubble, with clean padding only on the text
///   section below.
class ChatBorderlessImageBubble extends StatelessWidget {
  final String imageUrl;
  final File? localFile;
  final String heroTag;
  final bool isMe;
  final BorderRadius bubbleRadius;
  final double maxWidth;
  final double maxHeight;
  final String caption;
  final bool isDarkTheme;
  final Widget? replySnippet;
  final Widget? inlineFooter;
  final Widget? overlayBadge;
  final VoidCallback onTap;
  final bool isUploading;
  final double? uploadProgress;
  final String? uploadError;
  final VoidCallback? onRetryUpload;
  final VoidCallback? onRemoveUpload;

  const ChatBorderlessImageBubble({
    super.key,
    required this.imageUrl,
    required this.heroTag,
    required this.isMe,
    required this.bubbleRadius,
    required this.maxWidth,
    required this.maxHeight,
    required this.caption,
    required this.isDarkTheme,
    required this.onTap,
    this.localFile,
    this.replySnippet,
    this.inlineFooter,
    this.overlayBadge,
    this.isUploading = false,
    this.uploadProgress,
    this.uploadError,
    this.onRetryUpload,
    this.onRemoveUpload,
  });

  Widget _buildImageSurface(ColorScheme cs) {
    final hasLocalFile =
        !kIsWeb && localFile != null && localFile!.existsSync();

    if (hasLocalFile && imageUrl.isEmpty) {
      return Image.file(
        localFile!,
        fit: BoxFit.cover,
      );
    }

    if (hasLocalFile && imageUrl.isNotEmpty) {
      return CachedNetworkImage(
        imageUrl: imageUrl,
        fit: BoxFit.cover,
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        placeholder: (context, _) => Image.file(
          localFile!,
          fit: BoxFit.cover,
        ),
        errorWidget: (context, _, _) => Image.file(
          localFile!,
          fit: BoxFit.cover,
        ),
      );
    }

    return CachedNetworkImage(
      imageUrl: imageUrl,
      fit: BoxFit.cover,
      placeholder: (context, _) => Container(
        height: 190,
        width: math.min(maxWidth, 250),
        color: cs.surfaceContainerHigh,
        child: Center(
          child: M3ExpressiveShapeLoader(
            size: 36,
            showContainer: false,
            color: cs.primary,
          ),
        ),
      ),
      errorWidget: (context, _, _) => Container(
        height: 140,
        width: math.min(maxWidth, 220),
        color: cs.surfaceContainerHigh,
        child: Icon(
          Icons.broken_image_outlined,
          color: cs.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _buildUploadStatusOverlay() {
    if (uploadError != null) {
      return Positioned.fill(
        child: Container(
          color: Colors.black.withValues(alpha: 0.48),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (onRetryUpload != null)
                  GestureDetector(
                    onTap: onRetryUpload,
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
                  ),
                if (onRemoveUpload != null) ...[
                  const SizedBox(height: 8),
                  GestureDetector(
                    onTap: onRemoveUpload,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.56),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        'Remove',
                        style: GoogleFonts.inter(
                          color: Colors.white.withValues(alpha: 0.9),
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    if (isUploading) {
      return Positioned.fill(
        child: IgnorePointer(
          child: _ImageUploadingOverlay(progress: uploadProgress),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasCaption = caption.isNotEmpty;
    final hasReply = replySnippet != null;
    final isStandalone = !hasCaption && !hasReply;

    final imageWidget = Hero(
      tag: heroTag,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxWidth,
          maxHeight: maxHeight,
          minWidth: 150,
          minHeight: 110,
        ),
        child: _buildImageSurface(cs),
      ),
    );

    if (isStandalone) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: ClipRRect(
            borderRadius: bubbleRadius,
            child: Stack(
              children: [
                imageWidget,
                _buildUploadStatusOverlay(),
                if (overlayBadge != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: IgnorePointer(
                      child: Container(
                        height: 44,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.transparent,
                              Colors.black.withValues(alpha: 0.42),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                if (overlayBadge != null)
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
                      child: overlayBadge,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    // Paired with caption or reply: image stays flush to top & side edges (0 padding).
    final sentBubbleColor = cs.primaryContainer;
    final sentTextColor = cs.onPrimaryContainer;
    final hasLinksInCaption =
        hasCaption && LinkMetadataService.extractFirstUrl(caption) != null;

    return Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      decoration: BoxDecoration(
        color: isMe ? sentBubbleColor : cs.surfaceContainer,
        borderRadius: bubbleRadius,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment:
            isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasReply)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
              child: replySnippet!,
            ),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: onTap,
              child: Stack(
                children: [
                  SizedBox(width: double.infinity, child: imageWidget),
                  _buildUploadStatusOverlay(),
                  if (!hasCaption && overlayBadge != null)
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
                        child: overlayBadge,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (hasCaption)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 4),
              child: Column(
                crossAxisAlignment:
                    isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  ChatLinkedText(
                    text: caption,
                    style: GoogleFonts.inter(
                      color: isMe ? sentTextColor : cs.onSurface,
                      fontSize: 14.5,
                      height: 1.4,
                    ),
                    linkColor: isMe ? sentTextColor : cs.primary,
                  ),
                  if (hasLinksInCaption)
                    ChatLinkPreviewCard(
                      text: caption,
                      isMe: isMe,
                      isDarkTheme: isDarkTheme,
                    ),
                ],
              ),
            ),
          if (hasCaption && inlineFooter != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
              child: inlineFooter!,
            ),
        ],
      ),
    );
  }
}

class _ImageUploadingOverlay extends StatefulWidget {
  final double? progress;

  const _ImageUploadingOverlay({this.progress});

  @override
  State<_ImageUploadingOverlay> createState() => _ImageUploadingOverlayState();
}

class _ImageUploadingOverlayState extends State<_ImageUploadingOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmerCtrl;

  @override
  void initState() {
    super.initState();
    _shimmerCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
  }

  @override
  void dispose() {
    _shimmerCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progressValue = widget.progress?.clamp(0.05, 0.98);
    return Stack(
      alignment: Alignment.center,
      children: [
        AnimatedBuilder(
          animation: _shimmerCtrl,
          builder: (context, _) {
            final shift = (_shimmerCtrl.value * 2.4) - 1.2;
            return Container(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.22),
                gradient: LinearGradient(
                  begin: Alignment(shift - 0.6, -0.6),
                  end: Alignment(shift + 0.6, 0.6),
                  colors: [
                    Colors.black.withValues(alpha: 0.16),
                    Colors.white.withValues(alpha: 0.16),
                    Colors.black.withValues(alpha: 0.16),
                  ],
                ),
              ),
            );
          },
        ),
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.52),
            shape: BoxShape.circle,
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 38,
                height: 38,
                child: CircularProgressIndicator(
                  value: progressValue,
                  strokeWidth: 2.5,
                  color: Colors.white,
                  backgroundColor: Colors.white.withValues(alpha: 0.22),
                ),
              ),
              const M3ExpressiveShapeLoader(
                size: 18,
                showContainer: false,
                color: Colors.white,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

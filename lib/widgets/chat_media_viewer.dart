import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:open_filex/open_filex.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/file_cache_service.dart';
import 'chat_rich_content.dart';
import 'm3_expressive_shape_loader.dart';
import 'utopia_snackbar.dart';

/// Media item displayed in [ChatMediaViewerScreen].
class ChatMediaItem {
  final String id;
  final String url;
  final String? localFilePath;
  final String? fileName;
  final String? caption;
  final String? senderName;
  final String? timestampLabel;
  final String heroTag;

  const ChatMediaItem({
    required this.id,
    required this.url,
    required this.heroTag,
    this.localFilePath,
    this.fileName,
    this.caption,
    this.senderName,
    this.timestampLabel,
  });
}

/// WhatsApp-style immersive full-screen image & GIF gallery viewer.
///
/// Supports pinch-to-zoom, double-tap zoom, swipe left/right between media in
/// the conversation, interactive vertical drag-to-dismiss, and tap-to-toggle UI.
class ChatMediaViewerScreen extends StatefulWidget {
  final List<ChatMediaItem> items;
  final int initialIndex;

  const ChatMediaViewerScreen({
    super.key,
    required this.items,
    this.initialIndex = 0,
  });

  static Future<void> open(
    BuildContext context, {
    required List<ChatMediaItem> items,
    int initialIndex = 0,
  }) {
    if (items.isEmpty) return Future.value();
    final safeIndex = initialIndex.clamp(0, items.length - 1);
    return Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        opaque: false,
        barrierColor: Colors.transparent,
        transitionDuration: const Duration(milliseconds: 260),
        reverseTransitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (_, _, _) => ChatMediaViewerScreen(
          items: items,
          initialIndex: safeIndex,
        ),
        transitionsBuilder: (_, animation, _, child) {
          return FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
            ),
            child: child,
          );
        },
      ),
    );
  }

  @override
  State<ChatMediaViewerScreen> createState() => _ChatMediaViewerScreenState();
}

class _ChatMediaViewerScreenState extends State<ChatMediaViewerScreen> {
  late final PageController _pageController;
  late int _currentIndex;
  bool _showChrome = true;
  bool _isZoomed = false;
  double _dragOffsetY = 0.0;
  bool _isDraggingDismiss = false;
  bool _saving = false;
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex.clamp(0, widget.items.length - 1);
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  ChatMediaItem get _activeItem => widget.items[_currentIndex];

  void _toggleChrome() {
    setState(() => _showChrome = !_showChrome);
  }

  Future<void> _saveOrOpenActive() async {
    if (_saving) return;
    setState(() => _saving = true);
    HapticFeedback.lightImpact();
    try {
      final url = _activeItem.url;
      final localPath = await FileCacheService().getOrDownload(url);
      if (localPath != null) {
        final result = await OpenFilex.open(localPath);
        if (result.type != ResultType.done && mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Saved to device cache',
            tone: UtopiaSnackBarTone.success,
          );
        }
      } else {
        final uri = Uri.tryParse(url);
        if (uri != null && await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        } else if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Could not save image',
            tone: UtopiaSnackBarTone.error,
          );
        }
      }
    } catch (_) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Could not save image',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _shareActive() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    HapticFeedback.lightImpact();
    try {
      final item = _activeItem;
      final localPath = await FileCacheService().getOrDownload(item.url);
      if (localPath != null && !kIsWeb && File(localPath).existsSync()) {
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(localPath)],
            text: (item.caption != null && item.caption!.isNotEmpty)
                ? item.caption
                : null,
          ),
        );
      } else {
        await SharePlus.instance.share(
          ShareParams(text: item.url),
        );
      }
    } catch (_) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Could not share image',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  void _onVerticalDragStart(DragStartDetails details) {
    if (_isZoomed) return;
    setState(() => _isDraggingDismiss = true);
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (_isZoomed || !_isDraggingDismiss) return;
    setState(() {
      _dragOffsetY += details.delta.dy;
    });
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (!_isDraggingDismiss) return;
    final velocity = details.primaryVelocity ?? 0.0;
    if (_dragOffsetY.abs() > 125 || velocity.abs() > 750) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _dragOffsetY = 0.0;
      _isDraggingDismiss = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final dragProgress = (_dragOffsetY.abs() / 320.0).clamp(0.0, 1.0);
    final bgAlpha = (1.0 - (dragProgress * 0.78)).clamp(0.18, 1.0);
    final scale = (1.0 - (dragProgress * 0.16)).clamp(0.84, 1.0);

    final item = _activeItem;
    final hasSender = item.senderName != null && item.senderName!.trim().isNotEmpty;
    final hasTime =
        item.timestampLabel != null && item.timestampLabel!.trim().isNotEmpty;
    final caption = (item.caption ?? '').trim();
    final hasCaption = caption.isNotEmpty;
    final chromeVisible = _showChrome && !_isDraggingDismiss;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black.withValues(alpha: bgAlpha),
        body: Stack(
          children: [
            // Full-screen swipeable & zoomable image canvas
            GestureDetector(
              onVerticalDragStart: _isZoomed ? null : _onVerticalDragStart,
              onVerticalDragUpdate: _isZoomed ? null : _onVerticalDragUpdate,
              onVerticalDragEnd: _isZoomed ? null : _onVerticalDragEnd,
              child: AnimatedContainer(
                duration: _isDraggingDismiss
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                transform: Matrix4.identity()
                  ..translateByDouble(0.0, _dragOffsetY, 0.0, 1.0)
                  ..scaleByDouble(scale, scale, 1.0, 1.0),
                transformAlignment: Alignment.center,
                child: PageView.builder(
                  controller: _pageController,
                  physics: _isZoomed
                      ? const NeverScrollableScrollPhysics()
                      : const BouncingScrollPhysics(),
                  itemCount: widget.items.length,
                  onPageChanged: (index) {
                    setState(() {
                      _currentIndex = index;
                      _isZoomed = false;
                    });
                  },
                  itemBuilder: (context, index) {
                    final pageItem = widget.items[index];
                    return _ZoomableMediaPage(
                      item: pageItem,
                      onSingleTap: _toggleChrome,
                      onZoomChanged: (zoomed) {
                        if (index == _currentIndex && zoomed != _isZoomed) {
                          setState(() => _isZoomed = zoomed);
                        }
                      },
                    );
                  },
                ),
              ),
            ),

            // Top translucent bar (WhatsApp-style)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !chromeVisible,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: chromeVisible ? 1.0 : 0.0,
                  child: Container(
                    padding: EdgeInsets.fromLTRB(
                      8,
                      mediaQuery.padding.top + 8,
                      8,
                      18,
                    ),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.72),
                          Colors.black.withValues(alpha: 0.35),
                          Colors.transparent,
                        ],
                      ),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Back',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(
                            Icons.arrow_back_rounded,
                            color: Colors.white,
                            size: 24,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (hasSender)
                                Text(
                                  item.senderName!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                              if (hasTime || widget.items.length > 1)
                                Text(
                                  [
                                    if (hasTime) item.timestampLabel!,
                                    if (widget.items.length > 1)
                                      '${_currentIndex + 1} of ${widget.items.length}',
                                  ].join(' • '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    color: Colors.white.withValues(alpha: 0.75),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w400,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Share',
                          onPressed: _sharing ? null : _shareActive,
                          icon: _sharing
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(
                                  Icons.share_rounded,
                                  color: Colors.white,
                                  size: 22,
                                ),
                        ),
                        IconButton(
                          tooltip: 'Save / Open',
                          onPressed: _saving ? null : _saveOrOpenActive,
                          icon: _saving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(
                                  Icons.download_rounded,
                                  color: Colors.white,
                                  size: 23,
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Bottom translucent caption overlay
            if (hasCaption)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  ignoring: !chromeVisible,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 200),
                    opacity: chromeVisible ? 1.0 : 0.0,
                    child: Container(
                      padding: EdgeInsets.fromLTRB(
                        20,
                        28,
                        20,
                        mediaQuery.padding.bottom + 20,
                      ),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.78),
                            Colors.black.withValues(alpha: 0.42),
                            Colors.transparent,
                          ],
                        ),
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 640),
                          child: ChatLinkedText(
                            text: caption,
                            textAlign: TextAlign.center,
                            style: GoogleFonts.inter(
                              color: Colors.white,
                              fontSize: 14.5,
                              height: 1.45,
                              fontWeight: FontWeight.w400,
                            ),
                            linkColor: const Color(0xFF93C5FD),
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
    );
  }
}

class _ZoomableMediaPage extends StatefulWidget {
  final ChatMediaItem item;
  final VoidCallback onSingleTap;
  final ValueChanged<bool> onZoomChanged;

  const _ZoomableMediaPage({
    required this.item,
    required this.onSingleTap,
    required this.onZoomChanged,
  });

  @override
  State<_ZoomableMediaPage> createState() => _ZoomableMediaPageState();
}

class _ZoomableMediaPageState extends State<_ZoomableMediaPage>
    with SingleTickerProviderStateMixin {
  final TransformationController _transformCtrl = TransformationController();
  late final AnimationController _animCtrl;
  Animation<Matrix4>? _matrixAnim;
  TapDownDetails? _doubleTapDetails;
  bool _isZoomed = false;

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(() {
        if (_matrixAnim != null) {
          _transformCtrl.value = _matrixAnim!.value;
        }
      });
  }

  @override
  void dispose() {
    _animCtrl.dispose();
    _transformCtrl.dispose();
    super.dispose();
  }

  void _handleDoubleTap() {
    HapticFeedback.selectionClick();
    final currentScale = _transformCtrl.value.getMaxScaleOnAxis();
    final targetMatrix = Matrix4.identity();

    if (currentScale <= 1.05 && _doubleTapDetails != null) {
      const zoomScale = 2.5;
      final pos = _doubleTapDetails!.localPosition;
      targetMatrix
        ..translateByDouble(
          -pos.dx * (zoomScale - 1),
          -pos.dy * (zoomScale - 1),
          0,
          1,
        )
        ..scaleByDouble(zoomScale, zoomScale, 1, 1);
      _isZoomed = true;
    } else {
      _isZoomed = false;
    }

    widget.onZoomChanged(_isZoomed);
    _matrixAnim = Matrix4Tween(
      begin: _transformCtrl.value,
      end: targetMatrix,
    ).animate(
      CurvedAnimation(parent: _animCtrl, curve: Curves.easeOutCubic),
    );
    _animCtrl.forward(from: 0);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final hasLocal = !kIsWeb &&
        widget.item.localFilePath != null &&
        widget.item.localFilePath!.isNotEmpty &&
        File(widget.item.localFilePath!).existsSync();

    final image = hasLocal
        ? Image.file(
            File(widget.item.localFilePath!),
            fit: BoxFit.contain,
          )
        : CachedNetworkImage(
            imageUrl: widget.item.url,
            fit: BoxFit.contain,
            placeholder: (_, _) => const Center(
              child: M3ExpressiveShapeLoader(
                size: 52,
                showContainer: false,
                color: Colors.white,
              ),
            ),
            errorWidget: (_, _, _) => const Center(
              child: Icon(
                Icons.broken_image_outlined,
                color: Colors.white70,
                size: 42,
              ),
            ),
          );

    return GestureDetector(
      onTap: widget.onSingleTap,
      onDoubleTapDown: (d) => _doubleTapDetails = d,
      onDoubleTap: _handleDoubleTap,
      child: InteractiveViewer(
        transformationController: _transformCtrl,
        minScale: 1.0,
        maxScale: 5.0,
        panEnabled: _isZoomed,
        onInteractionEnd: (_) {
          final zoomed = _transformCtrl.value.getMaxScaleOnAxis() > 1.04;
          if (zoomed != _isZoomed) {
            setState(() => _isZoomed = zoomed);
            widget.onZoomChanged(zoomed);
          }
        },
        child: SizedBox.expand(
          child: Center(
            child: Hero(
              tag: widget.item.heroTag,
              child: image,
            ),
          ),
        ),
      ),
    );
  }
}

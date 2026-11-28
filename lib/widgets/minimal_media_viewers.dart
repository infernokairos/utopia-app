import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../services/docs_service.dart';
import '../services/pdf_preview_service.dart';
import '../theme/m3_expressive_theme.dart';
import 'm3_expressive_shape_loader.dart';

/// Minimal zoomable image widget supporting pinch-to-zoom and double-tap zoom.
class ZoomableImageView extends StatefulWidget {
  final String? localFilePath;
  final String? networkUrl;
  final BoxFit fit;
  final double minScale;
  final double maxScale;
  final VoidCallback? onSingleTap;

  const ZoomableImageView({
    super.key,
    this.localFilePath,
    this.networkUrl,
    this.fit = BoxFit.contain,
    this.minScale = 1.0,
    this.maxScale = 5.0,
    this.onSingleTap,
  });

  @override
  State<ZoomableImageView> createState() => _ZoomableImageViewState();
}

class _ZoomableImageViewState extends State<ZoomableImageView>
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
      const double zoomScale = 2.5;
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
    final cs = Theme.of(context).colorScheme;
    final hasLocal = !kIsWeb &&
        widget.localFilePath != null &&
        widget.localFilePath!.isNotEmpty &&
        File(widget.localFilePath!).existsSync();

    Widget img;
    if (hasLocal) {
      img = Image.file(
        File(widget.localFilePath!),
        fit: widget.fit,
      );
    } else if (widget.networkUrl != null && widget.networkUrl!.isNotEmpty) {
      img = CachedNetworkImage(
        imageUrl: widget.networkUrl!,
        fit: widget.fit,
        placeholder: (_, _) => const SizedBox(
          height: 220,
          child: Center(child: M3ExpressiveShapeLoader(size: 44)),
        ),
        errorWidget: (_, _, _) => Center(
          child: Icon(
            Icons.broken_image_outlined,
            size: 36,
            color: cs.onSurfaceVariant,
          ),
        ),
      );
    } else {
      img = Center(
        child: Icon(
          Icons.image_not_supported_outlined,
          size: 36,
          color: cs.onSurfaceVariant,
        ),
      );
    }

    return GestureDetector(
      onTap: widget.onSingleTap,
      onDoubleTapDown: (d) => _doubleTapDetails = d,
      onDoubleTap: _handleDoubleTap,
      child: InteractiveViewer(
        transformationController: _transformCtrl,
        minScale: widget.minScale,
        maxScale: widget.maxScale,
        panEnabled: _isZoomed,
        onInteractionEnd: (_) {
          final zoomed = _transformCtrl.value.getMaxScaleOnAxis() > 1.04;
          if (zoomed != _isZoomed && mounted) {
            setState(() => _isZoomed = zoomed);
          }
        },
        child: img,
      ),
    );
  }
}

/// Full-screen minimal distraction-free zoomable image viewer.
class MinimalImageViewerScreen extends StatelessWidget {
  final String title;
  final String? localFilePath;
  final String? networkUrl;

  const MinimalImageViewerScreen({
    super.key,
    required this.title,
    this.localFilePath,
    this.networkUrl,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.inter(
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
            color: cs.onSurface,
          ),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: SizedBox.expand(
            child: ZoomableImageView(
              localFilePath: localFilePath,
              networkUrl: networkUrl,
              fit: BoxFit.contain,
            ),
          ),
        ),
      ),
    );
  }
}

/// Minimal inline PDF Page-1 preview card with tap-to-open zoomable reader.
class MinimalPdfPreviewCard extends StatefulWidget {
  final String title;
  final String? localFilePath;
  final String? remoteUrl;
  final bool isOfflineMode;
  final VoidCallback? onOpenExternal;

  const MinimalPdfPreviewCard({
    super.key,
    required this.title,
    this.localFilePath,
    this.remoteUrl,
    required this.isOfflineMode,
    this.onOpenExternal,
  });

  @override
  State<MinimalPdfPreviewCard> createState() => _MinimalPdfPreviewCardState();
}

class _MinimalPdfPreviewCardState extends State<MinimalPdfPreviewCard> {
  final _pdfService = PdfPreviewService.instance;
  bool _loading = true;
  String? _resolvedPath;
  int _pageCount = 0;
  Uint8List? _firstPageBytes;

  @override
  void initState() {
    super.initState();
    _loadPreview();
  }

  @override
  void didUpdateWidget(covariant MinimalPdfPreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.localFilePath != widget.localFilePath ||
        oldWidget.remoteUrl != widget.remoteUrl) {
      _loadPreview();
    }
  }

  Future<void> _loadPreview() async {
    if (!_pdfService.isNativePdfSupported) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    if (widget.isOfflineMode &&
        (widget.localFilePath == null || widget.localFilePath!.isEmpty)) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    setState(() => _loading = true);
    try {
      final path = await _pdfService.resolveLocalPdfPath(
        localPath: widget.localFilePath,
        remoteUrl: widget.isOfflineMode ? null : widget.remoteUrl,
      );
      if (path == null || !mounted) {
        if (mounted) setState(() => _loading = false);
        return;
      }

      final count = await _pdfService.getPageCount(path);
      final bytes = count > 0
          ? await _pdfService.renderPage(path, pageIndex: 0, widthPx: 960)
          : null;

      if (!mounted) return;
      setState(() {
        _resolvedPath = path;
        _pageCount = count;
        _firstPageBytes = bytes;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openFullScreenReader() {
    final hasRemote =
        !widget.isOfflineMode &&
        widget.remoteUrl != null &&
        widget.remoteUrl!.trim().isNotEmpty;
    if (_resolvedPath == null && !hasRemote) {
      widget.onOpenExternal?.call();
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MinimalPdfViewerScreen(
          title: widget.title,
          localPdfPath: _resolvedPath ?? '',
          remoteUrl: widget.isOfflineMode ? null : widget.remoteUrl,
          initialPageCount: _pageCount,
          onOpenExternal: widget.onOpenExternal,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    if (_loading) {
      return Container(
        height: 220,
        decoration: BoxDecoration(
          color: cs.surfaceContainer,
          borderRadius: BorderRadius.circular(20),
        ),
        child: const Center(
          child: M3ExpressiveShapeLoader(
            size: 46,
            label: 'Rendering preview...',
          ),
        ),
      );
    }

    if (_firstPageBytes == null) {
      return const SizedBox.shrink();
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _openFullScreenReader,
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(20)),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 380),
                  child: InteractiveViewer(
                    minScale: 1.0,
                    maxScale: 4.0,
                    panEnabled: false,
                    child: Image.memory(
                      _firstPageBytes!,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
              ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    Icon(
                      Icons.picture_as_pdf_rounded,
                      size: 17,
                      color: cs.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _pageCount > 1
                            ? 'Page 1 of $_pageCount • Tap to read & zoom'
                            : '1 page • Tap to zoom',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.open_in_full_rounded,
                      size: 16,
                      color: cs.primary,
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

/// Minimal distraction-free full-screen zoomable PDF reader.
///
/// Renders pages on-device using [PdfPreviewService], supports smooth vertical
/// scrolling at 1.0x, pinch-to-zoom up to 5.0x, and double-tap zoom.
class MinimalPdfViewerScreen extends StatefulWidget {
  final String title;
  final String localPdfPath;
  final String? remoteUrl;
  final int? initialPageCount;
  final VoidCallback? onOpenExternal;

  const MinimalPdfViewerScreen({
    super.key,
    required this.title,
    required this.localPdfPath,
    this.remoteUrl,
    this.initialPageCount,
    this.onOpenExternal,
  });

  @override
  State<MinimalPdfViewerScreen> createState() => _MinimalPdfViewerScreenState();
}

class _MinimalPdfViewerScreenState extends State<MinimalPdfViewerScreen>
    with SingleTickerProviderStateMixin {
  final _pdfService = PdfPreviewService.instance;
  final _scrollCtrl = ScrollController();
  final _transformCtrl = TransformationController();
  late final AnimationController _zoomAnimCtrl;
  Animation<Matrix4>? _zoomAnim;
  TapDownDetails? _doubleTapDetails;

  int _pageCount = 0;
  int _currentPage = 1;
  bool _loadingCount = true;
  bool _isZoomed = false;
  bool _useWebFallback = false;
  bool _webLoading = true;
  String? _renderError;
  WebViewController? _webController;
  final Map<int, Uint8List> _pages = {};
  final Set<int> _loadingPages = {};

  bool get _hasRemoteUrl =>
      widget.remoteUrl != null && widget.remoteUrl!.trim().isNotEmpty;

  bool get _supportsWebViewFallback =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);

  @override
  void initState() {
    super.initState();
    _zoomAnimCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(() {
        if (_zoomAnim != null) {
          _transformCtrl.value = _zoomAnim!.value;
        }
      });

    _pageCount = widget.initialPageCount ?? 0;
    if (_pageCount > 0 && widget.localPdfPath.trim().isNotEmpty) {
      _loadingCount = false;
      _ensurePageLoaded(0);
      if (_pageCount > 1) _ensurePageLoaded(1);
    } else {
      _loadCount();
    }
  }

  @override
  void dispose() {
    _zoomAnimCtrl.dispose();
    _transformCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _activateWebFallback() {
    if (!_hasRemoteUrl || !_supportsWebViewFallback) {
      if (mounted) {
        setState(() => _loadingCount = false);
      }
      return;
    }

    final rawUrl = widget.remoteUrl!.trim();
    final previewUrl = Platform.isIOS || Platform.isMacOS
        ? rawUrl
        : DocsService.toPreviewUrl(rawUrl);

    final ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..enableZoom(true)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _webLoading = true);
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _webLoading = false);
          },
          onWebResourceError: (_) {
            if (mounted) setState(() => _webLoading = false);
          },
        ),
      )
      ..loadRequest(Uri.parse(previewUrl));

    if (!mounted) return;
    setState(() {
      _webController = ctrl;
      _useWebFallback = true;
      _loadingCount = false;
    });
  }

  Future<void> _loadCount() async {
    if (!_pdfService.isNativePdfSupported ||
        widget.localPdfPath.trim().isEmpty) {
      if (_hasRemoteUrl && _supportsWebViewFallback) {
        _activateWebFallback();
      } else if (mounted) {
        setState(() => _loadingCount = false);
      }
      return;
    }

    try {
      final count = await _pdfService.getPageCount(widget.localPdfPath);
      if (!mounted) return;
      if (count > 0) {
        setState(() {
          _pageCount = count;
          _loadingCount = false;
        });
        _ensurePageLoaded(0);
        if (count > 1) _ensurePageLoaded(1);
      } else if (_hasRemoteUrl && _supportsWebViewFallback) {
        _activateWebFallback();
      } else {
        setState(() {
          _renderError = 'This PDF could not be rendered locally.';
          _loadingCount = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      if (_hasRemoteUrl && _supportsWebViewFallback) {
        _activateWebFallback();
      } else {
        setState(() {
          _renderError = 'Could not render PDF preview.';
          _loadingCount = false;
        });
      }
    }
  }

  Future<void> _ensurePageLoaded(int index) async {
    if (index < 0 || index >= _pageCount) return;
    if (_pages.containsKey(index) || _loadingPages.contains(index)) return;
    _loadingPages.add(index);
    try {
      final bytes = await _pdfService.renderPage(
        widget.localPdfPath,
        pageIndex: index,
        widthPx: 1280,
      );
      if (!mounted) return;
      setState(() {
        if (bytes != null) _pages[index] = bytes;
        _loadingPages.remove(index);
      });
    } catch (_) {
      _loadingPages.remove(index);
    }
  }

  void _handleDoubleTap() {
    HapticFeedback.selectionClick();
    final scale = _transformCtrl.value.getMaxScaleOnAxis();
    final target = Matrix4.identity();
    if (scale <= 1.05 && _doubleTapDetails != null) {
      const double zoom = 2.4;
      final pos = _doubleTapDetails!.localPosition;
      target
        ..translateByDouble(-pos.dx * (zoom - 1), -pos.dy * (zoom - 1), 0, 1)
        ..scaleByDouble(zoom, zoom, 1, 1);
      _isZoomed = true;
    } else {
      _isZoomed = false;
    }

    _zoomAnim = Matrix4Tween(
      begin: _transformCtrl.value,
      end: target,
    ).animate(
      CurvedAnimation(parent: _zoomAnimCtrl, curve: Curves.easeOutCubic),
    );
    _zoomAnimCtrl.forward(from: 0);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: cs.surfaceContainerLowest,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
                color: cs.onSurface,
              ),
            ),
            if (_pageCount > 0)
              Text(
                'Page $_currentPage of $_pageCount',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: cs.onSurfaceVariant,
                ),
              ),
          ],
        ),
        actions: [
          if (_isZoomed)
            IconButton(
              onPressed: () {
                _doubleTapDetails = null;
                _handleDoubleTap();
              },
              tooltip: 'Reset zoom',
              icon: const Icon(Icons.zoom_out_map_rounded, size: 20),
            ),
          IconButton(
            onPressed: widget.onOpenExternal ??
                () async {
                  if (widget.localPdfPath.trim().isNotEmpty &&
                      File(widget.localPdfPath).existsSync()) {
                    await OpenFilex.open(widget.localPdfPath);
                  } else if (_hasRemoteUrl) {
                    final uri = Uri.tryParse(widget.remoteUrl!.trim());
                    if (uri != null) {
                      await launchUrl(uri, mode: LaunchMode.externalApplication);
                    }
                  }
                },
            tooltip: 'Open externally',
            icon: const Icon(Icons.open_in_new_rounded, size: 20),
          ),
        ],
      ),
      body: SafeArea(
        child: _loadingCount
            ? const Center(
                child: M3ExpressiveShapeLoader(
                  size: 54,
                  label: 'Opening PDF...',
                ),
              )
            : _useWebFallback && _webController != null
                ? Stack(
                    children: [
                      WebViewWidget(controller: _webController!),
                      if (_webLoading)
                        const Center(
                          child: M3ExpressiveShapeLoader(
                            size: 46,
                            label: 'Loading PDF...',
                          ),
                        ),
                    ],
                  )
                : _pageCount == 0
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.picture_as_pdf_outlined,
                                size: 42,
                                color: cs.onSurfaceVariant,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                _renderError ??
                                    'Preview unavailable on this platform',
                                textAlign: TextAlign.center,
                                style: GoogleFonts.inter(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: cs.onSurface,
                                ),
                              ),
                              const SizedBox(height: 14),
                              FilledButton.tonal(
                                onPressed: widget.onOpenExternal ??
                                    () async {
                                      if (widget.localPdfPath.trim().isNotEmpty &&
                                          File(widget.localPdfPath)
                                              .existsSync()) {
                                        await OpenFilex.open(
                                          widget.localPdfPath,
                                        );
                                      } else if (_hasRemoteUrl) {
                                        final uri = Uri.tryParse(
                                          widget.remoteUrl!.trim(),
                                        );
                                        if (uri != null) {
                                          await launchUrl(
                                            uri,
                                            mode: LaunchMode
                                                .externalApplication,
                                          );
                                        }
                                      }
                                    },
                                style: FilledButton.styleFrom(
                                  shape: const StadiumBorder(),
                                ),
                                child: Text(
                                  _hasRemoteUrl &&
                                          widget.localPdfPath.trim().isEmpty
                                      ? 'Open in Browser'
                                      : 'Open File',
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : GestureDetector(
                    onDoubleTapDown: (d) => _doubleTapDetails = d,
                    onDoubleTap: _handleDoubleTap,
                    child: InteractiveViewer(
                      transformationController: _transformCtrl,
                      minScale: 1.0,
                      maxScale: 5.0,
                      panEnabled: _isZoomed,
                      onInteractionEnd: (_) {
                        final zoomed =
                            _transformCtrl.value.getMaxScaleOnAxis() > 1.04;
                        if (zoomed != _isZoomed && mounted) {
                          setState(() => _isZoomed = zoomed);
                        }
                      },
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (n) {
                          if (_scrollCtrl.hasClients && _pageCount > 0) {
                            final max = _scrollCtrl.position.maxScrollExtent;
                            if (max > 0) {
                              final frac =
                                  (_scrollCtrl.offset / max).clamp(0.0, 1.0);
                              final est =
                                  (frac * (_pageCount - 1)).round() + 1;
                              if (est != _currentPage && mounted) {
                                setState(() => _currentPage = est);
                              }
                            }
                          }
                          return false;
                        },
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 860),
                            child: ListView.separated(
                              controller: _scrollCtrl,
                              physics: _isZoomed
                                  ? const NeverScrollableScrollPhysics()
                                  : const BouncingScrollPhysics(),
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                              itemCount: _pageCount,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 12),
                              itemBuilder: (context, index) {
                                _ensurePageLoaded(index);
                                _ensurePageLoaded(index + 1);
                                final bytes = _pages[index];

                                return ClipRRect(
                                  borderRadius: BorderRadius.circular(14),
                                  child: Container(
                                    color: cs.surfaceContainer,
                                    constraints:
                                        const BoxConstraints(minHeight: 340),
                                    child: bytes == null
                                        ? SizedBox(
                                            height: 440,
                                            child: Center(
                                              child: M3ExpressiveShapeLoader(
                                                size: 38,
                                                label: 'Page ${index + 1}',
                                              ),
                                            ),
                                          )
                                        : Image.memory(
                                            bytes,
                                            fit: BoxFit.fitWidth,
                                            gaplessPlayback: true,
                                          ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
      ),
    );
  }
}

/// Clean, consistent academic Markdown renderer shared across detail pages,
/// full-screen readers, and live composer previews.
class MinimalMarkdownView extends StatelessWidget {
  final String data;
  final String? emptyHint;
  final bool selectable;
  final double baseFontSize;

  const MinimalMarkdownView({
    super.key,
    required this.data,
    this.emptyHint,
    this.selectable = true,
    this.baseFontSize = 15,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final trimmed = data.trim();
    if (trimmed.isEmpty) {
      return Text(
        emptyHint ?? 'Nothing to preview yet.',
        style: GoogleFonts.inter(
          fontSize: baseFontSize - 1,
          color: cs.onSurfaceVariant.withValues(alpha: 0.65),
        ),
      );
    }

    return MarkdownBody(
      data: data,
      selectable: selectable,
      softLineBreak: true,
      onTapLink: (_, href, _) async {
        if (href == null || href.trim().isEmpty) return;
        final uri = Uri.tryParse(href.trim());
        if (uri != null &&
            (uri.scheme == 'http' || uri.scheme == 'https')) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
      },
      styleSheet: MarkdownStyleSheet(
        p: GoogleFonts.inter(
          fontSize: baseFontSize,
          height: 1.58,
          color: cs.onSurface,
        ),
        pPadding: const EdgeInsets.only(bottom: 8),
        h1: GoogleFonts.inter(
          fontSize: baseFontSize + 7,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
          height: 1.25,
          color: cs.onSurface,
        ),
        h1Padding: const EdgeInsets.only(top: 10, bottom: 6),
        h2: GoogleFonts.inter(
          fontSize: baseFontSize + 4,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          height: 1.3,
          color: cs.onSurface,
        ),
        h2Padding: const EdgeInsets.only(top: 8, bottom: 4),
        h3: GoogleFonts.inter(
          fontSize: baseFontSize + 1.5,
          fontWeight: FontWeight.w700,
          height: 1.35,
          color: cs.onSurface,
        ),
        strong: GoogleFonts.inter(
          fontWeight: FontWeight.w700,
          color: cs.onSurface,
        ),
        em: GoogleFonts.inter(
          fontStyle: FontStyle.italic,
          color: cs.onSurface,
        ),
        a: GoogleFonts.inter(
          color: cs.primary,
          fontWeight: FontWeight.w600,
          decoration: TextDecoration.underline,
        ),
        listBullet: GoogleFonts.inter(
          fontSize: baseFontSize,
          fontWeight: FontWeight.w600,
          color: cs.primary,
        ),
        code: GoogleFonts.robotoMono(
          fontSize: (baseFontSize - 2).clamp(11, 16).toDouble(),
          color: cs.primary,
          backgroundColor: cs.surfaceContainerHigh,
        ),
        codeblockPadding: const EdgeInsets.all(14),
        codeblockDecoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
        ),
        blockquote: GoogleFonts.inter(
          fontSize: baseFontSize,
          height: 1.5,
          color: cs.onSurfaceVariant,
        ),
        blockquotePadding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        blockquoteDecoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border(
            left: BorderSide(color: cs.primary, width: 3),
          ),
        ),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: cs.outlineVariant.withValues(alpha: 0.45),
              width: 1,
            ),
          ),
        ),
        tableHead: GoogleFonts.inter(
          fontSize: baseFontSize - 1,
          fontWeight: FontWeight.w700,
          color: cs.onSurface,
        ),
        tableBody: GoogleFonts.inter(
          fontSize: baseFontSize - 1,
          color: cs.onSurface,
        ),
        tableBorder: TableBorder.all(
          color: cs.outlineVariant.withValues(alpha: 0.35),
          width: 1,
        ),
      ),
    );
  }
}

/// Distraction-free Markdown reader tailored for comfortable reading on both
/// phones and large desktop/tablet displays.
class MinimalMarkdownReaderScreen extends StatelessWidget {
  final String title;
  final String markdown;
  final String? subtitle;

  const MinimalMarkdownReaderScreen({
    super.key,
    required this.title,
    required this.markdown,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 760;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: cs.surfaceContainerLowest,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: cs.onSurface,
              ),
            ),
            if (subtitle != null && subtitle!.isNotEmpty)
              Text(
                subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: cs.onSurfaceVariant,
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Copy Markdown',
            onPressed: () {
              Clipboard.setData(ClipboardData(text: markdown));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Copied notes to clipboard'),
                  behavior: SnackBarBehavior.floating,
                  duration: Duration(seconds: 2),
                ),
              );
            },
            icon: const Icon(Icons.copy_rounded, size: 20),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                wide ? 32 : 20,
                12,
                wide ? 32 : 20,
                48,
              ),
              child: Container(
                width: double.infinity,
                padding: EdgeInsets.all(wide ? 28 : 20),
                decoration: BoxDecoration(
                  color: cs.surfaceContainer,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: MinimalMarkdownView(
                  data: markdown,
                  baseFontSize: wide ? 15.5 : 15,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Simple distraction-free Markdown editor with live rendering.
///
/// Automatically adapts by viewport width:
/// - Compact (`< 720px`): instant `Write | Live` toggle
/// - Wide (`>= 720px`): calm side-by-side Write + Live Preview split
class MinimalMarkdownEditorScreen extends StatefulWidget {
  final TextEditingController controller;
  final String title;

  const MinimalMarkdownEditorScreen({
    super.key,
    required this.controller,
    this.title = 'Study Notes',
  });

  @override
  State<MinimalMarkdownEditorScreen> createState() =>
      _MinimalMarkdownEditorScreenState();
}

class _MinimalMarkdownEditorScreenState
    extends State<MinimalMarkdownEditorScreen> {
  bool _previewMode = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: cs.surfaceContainerLowest,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(
          widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.inter(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: cs.onSurface,
          ),
        ),
        actions: [
          LayoutBuilder(
            builder: (context, _) {
              final isWide = MediaQuery.sizeOf(context).width >= 720;
              if (isWide) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainer,
                    borderRadius: M3Shapes.fullRadius,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _ModeTab(
                        label: 'Write',
                        selected: !_previewMode,
                        onTap: () => setState(() => _previewMode = false),
                      ),
                      _ModeTab(
                        label: 'Live',
                        selected: _previewMode,
                        onTap: () => setState(() => _previewMode = true),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: FilledButton.tonal(
              onPressed: () => Navigator.pop(context),
              style: FilledButton.styleFrom(
                shape: const StadiumBorder(),
                visualDensity: VisualDensity.compact,
              ),
              child: const Text('Done'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 720;
            final editorPane = TextField(
              controller: widget.controller,
              expands: true,
              maxLines: null,
              minLines: null,
              textAlignVertical: TextAlignVertical.top,
              style: GoogleFonts.inter(
                fontSize: 15,
                height: 1.55,
                color: cs.onSurface,
              ),
              decoration: InputDecoration(
                hintText:
                    '# Topic Heading\n\nWrite formulas, bullets, `code`, or summaries here...',
                hintStyle: GoogleFonts.inter(
                  fontSize: 14.5,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.55),
                ),
                border: InputBorder.none,
                contentPadding: const EdgeInsets.all(20),
              ),
            );

            final previewPane = ValueListenableBuilder<TextEditingValue>(
              valueListenable: widget.controller,
              builder: (context, val, _) {
                return SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.all(20),
                  child: MinimalMarkdownView(
                    data: val.text,
                    emptyHint:
                        'Live preview appears here as you type Markdown...',
                  ),
                );
              },
            );

            if (isWide) {
              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                    child: Container(
                      decoration: BoxDecoration(
                        color: cs.surfaceContainer,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: editorPane),
                          VerticalDivider(
                            width: 1,
                            thickness: 1,
                            color: cs.outlineVariant.withValues(alpha: 0.28),
                          ),
                          Expanded(child: previewPane),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }

            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: cs.surfaceContainer,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: _previewMode ? previewPane : editorPane,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ModeTab extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ModeTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? cs.primaryContainer : Colors.transparent,
          borderRadius: M3Shapes.fullRadius,
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

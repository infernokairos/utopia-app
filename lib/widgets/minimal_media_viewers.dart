import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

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
          child: Center(child: M3ExpressiveShapeLoader(size: 56)),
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
            size: 60,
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

/// Reading color modes for [MinimalPdfViewerScreen].
enum PdfReadingMode {
  normal,
  reading,
  night,
  comfort,
  contrast;

  String get label => switch (this) {
        PdfReadingMode.normal => 'Normal',
        PdfReadingMode.reading => 'Reading',
        PdfReadingMode.night => 'Night',
        PdfReadingMode.comfort => 'Comfort',
        PdfReadingMode.contrast => 'Contrast',
      };

  IconData get icon => switch (this) {
        PdfReadingMode.normal => Icons.wb_sunny_outlined,
        PdfReadingMode.reading => Icons.menu_book_rounded,
        PdfReadingMode.night => Icons.dark_mode_rounded,
        PdfReadingMode.comfort => Icons.visibility_outlined,
        PdfReadingMode.contrast => Icons.contrast_rounded,
      };

  Color get canvasColor => switch (this) {
        PdfReadingMode.normal => const Color(0xFFF3F3F6),
        PdfReadingMode.reading => const Color(0xFFF4ECD8),
        PdfReadingMode.night => const Color(0xFF101012),
        PdfReadingMode.comfort => const Color(0xFFE6EAE2),
        PdfReadingMode.contrast => const Color(0xFFFFFFFF),
      };

  bool get isDarkChrome => this == PdfReadingMode.night;

  List<double>? get colorMatrix => switch (this) {
        PdfReadingMode.normal => null,
        PdfReadingMode.reading => const <double>[
            1.00, 0.00, 0.00, 0.0, 0.0,
            0.00, 0.94, 0.00, 0.0, 0.0,
            0.00, 0.00, 0.80, 0.0, 0.0,
            0.00, 0.00, 0.00, 1.0, 0.0,
          ],
        PdfReadingMode.night => const <double>[
            -0.84, 0.00, 0.00, 0.0, 234.0,
            0.00, -0.84, 0.00, 0.0, 234.0,
            0.00, 0.00, -0.82, 0.0, 236.0,
            0.00, 0.00, 0.00, 1.0, 0.0,
          ],
        PdfReadingMode.comfort => const <double>[
            0.80, 0.00, 0.00, 0.0, 28.0,
            0.00, 0.82, 0.00, 0.0, 30.0,
            0.00, 0.00, 0.78, 0.0, 26.0,
            0.00, 0.00, 0.00, 1.0, 0.0,
          ],
        PdfReadingMode.contrast => const <double>[
            1.45, 0.00, 0.00, 0.0, -57.6,
            0.00, 1.45, 0.00, 0.0, -57.6,
            0.00, 0.00, 1.45, 0.0, -57.6,
            0.00, 0.00, 0.00, 1.0, 0.0,
          ],
      };
}

enum _EdgeGestureZone { none, brightness }

const List<double> _kIdentityColorMatrix = <double>[
  1.0, 0.0, 0.0, 0.0, 0.0,
  0.0, 1.0, 0.0, 0.0, 0.0,
  0.0, 0.0, 1.0, 0.0, 0.0,
  0.0, 0.0, 0.0, 1.0, 0.0,
];

/// Minimal distraction-free full-page zoomable PDF reader.
///
/// Features:
/// - True edge-to-edge full-page rendering with zero corner rounding/cuts
/// - Immediate 2-finger pinch-to-zoom from 1.0x up to 5.0x & double-tap zoom
/// - Auto-hiding top UI on scroll + Google Drive-style floating page pill & draggable thumb
/// - Reading modes (Normal, Reading/Sepia, Night, Eye Comfort, High Contrast) preserved in-place
/// - Normal default brightness with left-edge slide brightness & corner-tap gestures
class MinimalPdfViewerScreen extends StatefulWidget {
  final String title;
  final String localPdfPath;
  final String? remoteUrl;
  final int? initialPageCount;
  final VoidCallback? onOpenExternal;
  final List<Uint8List>? initialPagesOverride;

  const MinimalPdfViewerScreen({
    super.key,
    required this.title,
    required this.localPdfPath,
    this.remoteUrl,
    this.initialPageCount,
    this.onOpenExternal,
    this.initialPagesOverride,
  });

  @override
  State<MinimalPdfViewerScreen> createState() => _MinimalPdfViewerScreenState();
}

class _MinimalPdfViewerScreenState extends State<MinimalPdfViewerScreen>
    with TickerProviderStateMixin {
  static const MethodChannel _displayChannel = MethodChannel('utopia_app/display');
  static const double _pageSeparatorHeight = 3.0;

  final _pdfService = PdfPreviewService.instance;
  final _scrollCtrl = ScrollController();
  final _transformCtrl = TransformationController();
  late final AnimationController _zoomAnimCtrl;
  late final AnimationController _flingAnimCtrl;
  Animation<Matrix4>? _zoomAnim;
  TapDownDetails? _doubleTapDetails;
  Offset? _lastTapPos;

  String _resolvedLocalPath = '';
  int _pageCount = 0;
  int _currentPage = 1;
  bool _loadingCount = true;
  bool _isZoomed = false;
  bool _showControls = true;
  bool _useWebFallback = false;
  bool _webLoading = true;
  String? _renderError;
  WebViewController? _webController;
  final Map<int, Uint8List> _pages = {};
  final Set<int> _loadingPages = {};
  double _pageAspectRatio = 1 / 1.414;
  List<double> _pageAspectRatios = const [];
  bool _measuredFirstPageRatio = false;
  int _renderWidthPx = 1080;

  PdfReadingMode _readingMode = PdfReadingMode.normal;
  PdfReadingMode _lastLightMode = PdfReadingMode.normal;
  double? _brightnessOverride;
  bool _hasPlatformBrightness = false;

  // Google Drive-style floating page pill & draggable thumb state
  double _scrollProgress = 0.0;
  bool _showPageScrubber = false;
  bool _isDraggingScrubber = false;
  double _dragStartGlobalY = 0.0;
  double _dragStartThumbFrac = 0.0;
  Timer? _pageScrubberTimer;
  Timer? _scrubRenderDebounce;

  // Gesture coordination state
  final Set<int> _activePointers = {};
  Size _viewportSize = Size.zero;
  _EdgeGestureZone _edgeZone = _EdgeGestureZone.none;
  bool _edgeDragActive = false;
  double _edgeStartY = 0;
  double _edgeStartBrightness = 0.7;
  bool _wasPinchInteraction = false;
  double _accumulatedScrollForHide = 0;

  // Transient HUD feedback state
  String? _hudToastText;
  IconData? _hudToastIcon;
  Timer? _hudToastTimer;
  bool _showEdgeBrightnessHud = false;
  Timer? _edgeHudTimer;
  bool _isAnimatingPageJump = false;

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

    _flingAnimCtrl = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        if (!_scrollCtrl.hasClients) return;
        final max = _scrollCtrl.position.maxScrollExtent;
        final clamped = _flingAnimCtrl.value.clamp(0.0, max);
        _scrollCtrl.jumpTo(clamped);
        _syncScrollStateFromOffset(clamped, max);
        if (clamped != _flingAnimCtrl.value) {
          _flingAnimCtrl.stop();
        }
      });

    _initBrightness();

    final overridePages = widget.initialPagesOverride;
    if (overridePages != null && overridePages.isNotEmpty) {
      _pageCount = overridePages.length;
      for (var i = 0; i < overridePages.length; i++) {
        _pages[i] = overridePages[i];
      }
      _loadingCount = false;
      _measurePageAspectRatio(overridePages.first);
    } else {
      _resolvedLocalPath = widget.localPdfPath.trim();
      _pageCount = widget.initialPageCount ?? 0;
      if (_pageCount > 0 && _resolvedLocalPath.isNotEmpty) {
        _loadingCount = false;
        _loadAspectRatiosAndInitialPages();
      } else {
        _loadCount();
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final mq = MediaQuery.maybeOf(context);
    if (mq != null) {
      final logicalWidth = mq.size.width.clamp(320.0, 920.0);
      _renderWidthPx = (logicalWidth * mq.devicePixelRatio).round().clamp(720, 1440);
    }
  }

  @override
  void dispose() {
    _hudToastTimer?.cancel();
    _edgeHudTimer?.cancel();
    _pageScrubberTimer?.cancel();
    _scrubRenderDebounce?.cancel();
    _restoreSystemUi();
    _resetPlatformBrightness();
    _zoomAnimCtrl.dispose();
    _flingAnimCtrl.dispose();
    _transformCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _initBrightness() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final val = await _displayChannel.invokeMethod<double>('getBrightness');
      if (!mounted) return;
      _hasPlatformBrightness = true;
      if (val != null) {
        setState(() => _brightnessOverride = val.clamp(0.0, 1.0));
      }
    } catch (_) {}
  }

  void _setBrightness(double value, {bool showHud = false}) {
    final clamped = value.clamp(0.0, 1.0);
    setState(() {
      _brightnessOverride = clamped;
      if (showHud) {
        _showEdgeBrightnessHud = true;
      }
    });
    if (!kIsWeb && Platform.isAndroid) {
      // Keep native window brightness >= 0.20 when using software dimmer below 20%.
      final hw = clamped < 0.20 ? 0.02 : clamped;
      _displayChannel
          .invokeMethod<void>('setBrightness', {'brightness': hw})
          .catchError((_) {});
    }
    if (showHud) {
      _edgeHudTimer?.cancel();
      _edgeHudTimer = Timer(const Duration(milliseconds: 900), () {
        if (mounted) setState(() => _showEdgeBrightnessHud = false);
      });
    }
  }

  void _resetPlatformBrightness() {
    if (!kIsWeb && Platform.isAndroid && _brightnessOverride != null) {
      _displayChannel.invokeMethod<void>('resetBrightness').catchError((_) {});
    }
  }

  void _applySystemUiForControls(bool visible) {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    try {
      SystemChrome.setEnabledSystemUIMode(
        visible ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
      );
    } catch (_) {}
  }

  void _restoreSystemUi() {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    try {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } catch (_) {}
  }

  void _setControlsVisible(bool visible) {
    if (_showControls == visible) return;
    setState(() => _showControls = visible);
    _applySystemUiForControls(visible);
    if (visible) {
      _bumpPageScrubber();
    }
  }

  void _hideControlsOnScroll() {
    if (_showControls) {
      _setControlsVisible(false);
    }
  }

  void _bumpPageScrubber({bool keepVisible = false}) {
    if (_pageCount <= 1) return;
    if (!_showPageScrubber) {
      setState(() => _showPageScrubber = true);
    }
    _pageScrubberTimer?.cancel();
    if (!keepVisible) {
      _pageScrubberTimer = Timer(const Duration(milliseconds: 1500), () {
        if (mounted && !_isDraggingScrubber) {
          setState(() => _showPageScrubber = false);
        }
      });
    }
  }

  void _showHudToast(String text, IconData icon) {
    _hudToastTimer?.cancel();
    setState(() {
      _hudToastText = text;
      _hudToastIcon = icon;
    });
    _hudToastTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) {
        setState(() {
          _hudToastText = null;
          _hudToastIcon = null;
        });
      }
    });
  }

  void _setReadingMode(PdfReadingMode mode, {bool showToast = false}) {
    HapticFeedback.selectionClick();
    setState(() {
      if (mode != PdfReadingMode.night) {
        _lastLightMode = mode;
      }
      _readingMode = mode;
    });
    if (showToast) {
      _showHudToast('${mode.label} mode', mode.icon);
    }
  }

  void _toggleNightMode() {
    final next = _readingMode == PdfReadingMode.night
        ? _lastLightMode
        : PdfReadingMode.night;
    _setReadingMode(next, showToast: true);
  }

  void _cycleReadingMode() {
    const modes = PdfReadingMode.values;
    final next = modes[(_readingMode.index + 1) % modes.length];
    _setReadingMode(next, showToast: true);
  }

  double _currentPageWidth(double availableWidth) {
    return availableWidth > 980 ? 920.0 : availableWidth;
  }

  double _heightForPage(int index, double pageWidth) {
    final ratio = index < _pageAspectRatios.length
        ? _pageAspectRatios[index]
        : _pageAspectRatio;
    return (pageWidth / ratio).clamp(160.0, 3200.0);
  }

  double _offsetForPage(int pageIndex, double pageWidth, double maxScrollExtent) {
    if (pageIndex <= 0) return 0.0;
    var y = 0.0;
    final limit = pageIndex.clamp(0, _pageCount);
    for (var i = 0; i < limit; i++) {
      y += _heightForPage(i, pageWidth) + _pageSeparatorHeight;
    }
    return y.clamp(0.0, maxScrollExtent);
  }

  int _pageForScrollOffset(
    double offset,
    double maxScrollExtent,
    double pageWidth,
    double viewportHeight,
  ) {
    if (_pageCount <= 1) return 1;
    if (maxScrollExtent > 0 && offset >= maxScrollExtent - 3.0) {
      return _pageCount;
    }
    final probe = (offset + viewportHeight * 0.35).clamp(0.0, double.infinity);
    var cumulative = 0.0;
    for (var i = 0; i < _pageCount; i++) {
      cumulative += _heightForPage(i, pageWidth) + _pageSeparatorHeight;
      if (cumulative > probe) {
        return i + 1;
      }
    }
    return _pageCount;
  }

  void _syncScrollStateFromOffset(double offset, double maxScrollExtent) {
    if (_pageCount <= 0) return;
    final progress = maxScrollExtent > 0
        ? (offset / maxScrollExtent).clamp(0.0, 1.0)
        : 0.0;
    final pageWidth = _viewportSize.width > 0
        ? _currentPageWidth(_viewportSize.width)
        : 400.0;
    final vpHeight = _viewportSize.height > 0 ? _viewportSize.height : 800.0;
    final nextPage = _pageForScrollOffset(
      offset,
      maxScrollExtent,
      pageWidth,
      vpHeight,
    );

    if ((progress - _scrollProgress).abs() > 0.003 || nextPage != _currentPage) {
      setState(() {
        _scrollProgress = progress;
        _currentPage = nextPage;
      });
    }
  }

  void _scrubToFraction(double fraction) {
    if (!_scrollCtrl.hasClients || _pageCount <= 1) return;
    final max = _scrollCtrl.position.maxScrollExtent;
    if (max <= 0) return;
    final clampedFrac = fraction.clamp(0.0, 1.0);
    final targetOffset = clampedFrac * max;
    _scrollCtrl.jumpTo(targetOffset);
    final pageWidth = _viewportSize.width > 0
        ? _currentPageWidth(_viewportSize.width)
        : 400.0;
    final vpHeight = _viewportSize.height > 0 ? _viewportSize.height : 800.0;
    final targetPage = _pageForScrollOffset(
      targetOffset,
      max,
      pageWidth,
      vpHeight,
    );
    setState(() {
      _scrollProgress = clampedFrac;
      _currentPage = targetPage;
      _showPageScrubber = true;
    });

    _scrubRenderDebounce?.cancel();
    _scrubRenderDebounce = Timer(const Duration(milliseconds: 50), () {
      if (!mounted) return;
      _ensurePageLoaded(targetPage - 1, preloadNeighbors: true);
    });
  }

  void _jumpToPage(int page, {bool animate = false}) {
    if (_pageCount <= 0) return;
    final target = page.clamp(1, _pageCount);
    setState(() {
      _currentPage = target;
    });
    if (_scrollCtrl.hasClients && _pageCount > 1) {
      final max = _scrollCtrl.position.maxScrollExtent;
      if (max > 0) {
        final pageWidth = _viewportSize.width > 0
            ? _currentPageWidth(_viewportSize.width)
            : 400.0;
        final offset = _offsetForPage(target - 1, pageWidth, max);
        final progress = (offset / max).clamp(0.0, 1.0);
        setState(() => _scrollProgress = progress);
        if (animate) {
          _isAnimatingPageJump = true;
          _scrollCtrl
              .animateTo(
                offset,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
              )
              .whenComplete(() {
                _isAnimatingPageJump = false;
                if (mounted) {
                  _ensurePageLoaded(target - 1, preloadNeighbors: true);
                }
              });
        } else {
          _scrollCtrl.jumpTo(offset);
          _ensurePageLoaded(target - 1, preloadNeighbors: true);
        }
      }
    }
    _bumpPageScrubber();
  }

  void _stopScrollFling() {
    if (_flingAnimCtrl.isAnimating) {
      _flingAnimCtrl.stop();
    }
  }

  void _startScrollFling(double velocityY) {
    if (!_scrollCtrl.hasClients) return;
    final max = _scrollCtrl.position.maxScrollExtent;
    if (max <= 0 || velocityY.abs() < 80) return;
    final sim = ClampingScrollSimulation(
      position: _scrollCtrl.offset,
      velocity: velocityY,
    );
    _flingAnimCtrl.animateWith(sim);
  }

  void _measurePageAspectRatio(Uint8List bytes) {
    if (_measuredFirstPageRatio) return;
    _measuredFirstPageRatio = true;
    ui.decodeImageFromList(bytes, (img) {
      if (!mounted || img.width <= 0 || img.height <= 0) return;
      final ratio = (img.width / img.height).clamp(0.25, 4.0);
      if ((ratio - _pageAspectRatio).abs() > 0.02) {
        setState(() => _pageAspectRatio = ratio);
      }
    });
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

  Future<void> _loadAspectRatiosAndInitialPages() async {
    final ratios = await _pdfService.getPageAspectRatios(_resolvedLocalPath);
    if (!mounted) return;
    if (ratios.isNotEmpty) {
      setState(() {
        _pageAspectRatios = ratios;
        _pageAspectRatio = ratios.first;
      });
    }
    unawaited(_ensurePageLoaded(0, preloadNeighbors: true));
  }

  Future<void> _loadCount() async {
    if (_pdfService.isNativePdfSupported &&
        _resolvedLocalPath.isEmpty &&
        _hasRemoteUrl) {
      final downloaded = await _pdfService.resolveLocalPdfPath(
        remoteUrl: widget.remoteUrl,
      );
      if (!mounted) return;
      if (downloaded != null && downloaded.isNotEmpty) {
        _resolvedLocalPath = downloaded;
      }
    }

    if (!_pdfService.isNativePdfSupported || _resolvedLocalPath.isEmpty) {
      if (_hasRemoteUrl && _supportsWebViewFallback) {
        _activateWebFallback();
      } else if (mounted) {
        setState(() => _loadingCount = false);
      }
      return;
    }

    try {
      final count = await _pdfService.getPageCount(_resolvedLocalPath);
      if (!mounted) return;
      if (count > 0) {
        final ratios = await _pdfService.getPageAspectRatios(_resolvedLocalPath);
        if (!mounted) return;
        setState(() {
          _pageCount = count;
          if (ratios.isNotEmpty) {
            _pageAspectRatios = ratios;
            _pageAspectRatio = ratios.first;
          }
          _loadingCount = false;
        });
        await _ensurePageLoaded(0, preloadNeighbors: true);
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

  Future<void> _ensurePageLoaded(
    int index, {
    bool preloadNeighbors = false,
  }) async {
    if (_resolvedLocalPath.isEmpty) return;
    if (index < 0 || index >= _pageCount) return;

    final cached = _pdfService.getCachedPage(
      _resolvedLocalPath,
      pageIndex: index,
      widthPx: _renderWidthPx,
    );
    if (cached != null) {
      if (!_pages.containsKey(index)) {
        _pages[index] = cached;
      }
      if (preloadNeighbors) {
        _preloadNeighbors(index);
      }
      return;
    }

    if (!_pages.containsKey(index) && !_loadingPages.contains(index)) {
      _loadingPages.add(index);
      try {
        final bytes = await _pdfService.renderPage(
          _resolvedLocalPath,
          pageIndex: index,
          widthPx: _renderWidthPx,
        );
        if (!mounted) return;
        if (bytes != null && index == 0 && _pageAspectRatios.isEmpty) {
          _measurePageAspectRatio(bytes);
        }
        setState(() {
          if (bytes != null) _pages[index] = bytes;
          _loadingPages.remove(index);
        });
      } catch (_) {
        _loadingPages.remove(index);
      }
    }

    if (preloadNeighbors) {
      _preloadNeighbors(index);
    }
  }

  void _preloadNeighbors(int index) {
    if (_isDraggingScrubber) return;
    for (final offset in const [1, -1, 2]) {
      final neighbor = index + offset;
      if (neighbor >= 0 && neighbor < _pageCount) {
        unawaited(_ensurePageLoaded(neighbor, preloadNeighbors: false));
      }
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

  void _handleSingleTap(Offset? localPos) {
    if (_edgeDragActive || _isDraggingScrubber) return;
    if (localPos == null || _viewportSize == Size.zero) {
      _setControlsVisible(!_showControls);
      return;
    }

    final w = _viewportSize.width;
    final h = _viewportSize.height;
    const cornerW = 84.0;
    const cornerH = 104.0;

    final isLeft = localPos.dx <= cornerW;
    final isRight = localPos.dx >= w - cornerW;
    final isTop = localPos.dy <= cornerH;
    final isBottom = localPos.dy >= h - cornerH;

    if (isTop && isLeft) {
      _toggleNightMode();
      return;
    }
    if (isTop && isRight) {
      _cycleReadingMode();
      return;
    }
    if (isBottom && isLeft && _pageCount > 1) {
      if (_currentPage > 1) {
        final target = _currentPage - 1;
        HapticFeedback.selectionClick();
        _jumpToPage(target, animate: true);
        _showHudToast('Page $target / $_pageCount', Icons.arrow_upward_rounded);
      } else {
        _showHudToast('First page', Icons.first_page_rounded);
      }
      return;
    }
    if (isBottom && isRight && _pageCount > 1) {
      if (_currentPage < _pageCount) {
        final target = _currentPage + 1;
        HapticFeedback.selectionClick();
        _jumpToPage(target, animate: true);
        _showHudToast('Page $target / $_pageCount', Icons.arrow_downward_rounded);
      } else {
        _showHudToast('Last page', Icons.last_page_rounded);
      }
      return;
    }

    _setControlsVisible(!_showControls);
  }

  Future<void> _openExternally() async {
    if (widget.onOpenExternal != null) {
      widget.onOpenExternal!();
      return;
    }
    final localPath = _resolvedLocalPath.isNotEmpty
        ? _resolvedLocalPath
        : widget.localPdfPath.trim();
    if (localPath.isNotEmpty && File(localPath).existsSync()) {
      await OpenFilex.open(localPath);
    } else if (_hasRemoteUrl) {
      final uri = Uri.tryParse(widget.remoteUrl!.trim());
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    }
  }

  void _showGestureGuideSheet() {
    final cs = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: cs.surfaceContainerLow,
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Reader Gestures',
              style: GoogleFonts.inter(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 12),
            const _PdfGestureGuideRow(
              icon: Icons.pinch_rounded,
              title: '2-Finger Pinch',
              subtitle: 'Zoom directly anytime from 1.0x up to 5.0x',
            ),
            const _PdfGestureGuideRow(
              icon: Icons.brightness_6_rounded,
              title: 'Left Edge Slide',
              subtitle: 'Drag up or down along left edge for brightness',
            ),
            const _PdfGestureGuideRow(
              icon: Icons.swap_vert_rounded,
              title: 'Right Handle Drag',
              subtitle: 'Drag the scrollbar thumb or right edge to jump pages',
            ),
            const _PdfGestureGuideRow(
              icon: Icons.dark_mode_rounded,
              title: 'Top-Left Corner Tap',
              subtitle: 'Quickly toggle Night mode',
            ),
            const _PdfGestureGuideRow(
              icon: Icons.palette_outlined,
              title: 'Top-Right Corner Tap',
              subtitle: 'Cycle reading modes (Normal, Reading, Night, Comfort, Contrast)',
            ),
            const _PdfGestureGuideRow(
              icon: Icons.auto_stories_rounded,
              title: 'Bottom Corners Tap',
              subtitle: 'Tap bottom-left for previous page, bottom-right for next page',
            ),
            const _PdfGestureGuideRow(
              icon: Icons.touch_app_outlined,
              title: 'Center Tap & Scroll',
              subtitle: 'Tap center to show/hide UI; scrolling auto-hides UI',
            ),
          ],
        ),
        ),
      ),
    );
  }

  double get _softwareDimOpacity {
    final val = _brightnessOverride;
    if (val == null) return 0.0;
    if (_hasPlatformBrightness || (!kIsWeb && Platform.isAndroid)) {
      if (val >= 0.20) return 0.0;
      return ((0.20 - val) / 0.20 * 0.62).clamp(0.0, 0.62);
    }
    return ((1.0 - val) * 0.65).clamp(0.0, 0.65);
  }

  Widget _buildReadingFiltered(Widget child) {
    final matrix = _readingMode.colorMatrix ?? _kIdentityColorMatrix;
    return ColorFiltered(
      colorFilter: ColorFilter.matrix(matrix),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bgColor = _readingMode.canvasColor;
    final isDarkMode = _readingMode.isDarkChrome;
    final hudBg = (isDarkMode ? const Color(0xFF1A1A1E) : cs.surfaceContainerLowest)
        .withValues(alpha: 0.92);
    final hudFg = isDarkMode ? Colors.white : cs.onSurface;
    final hudSub = isDarkMode
        ? Colors.white.withValues(alpha: 0.72)
        : cs.onSurfaceVariant;

    Widget content;
    if (_loadingCount) {
      content = const Center(
        child: M3ExpressiveShapeLoader(
          size: 68,
          label: 'Opening PDF...',
        ),
      );
    } else if (_useWebFallback && _webController != null) {
      content = _buildReadingFiltered(
        Stack(
          children: [
            WebViewWidget(controller: _webController!),
            if (_webLoading)
              const Center(
                child: M3ExpressiveShapeLoader(
                  size: 64,
                  label: 'Loading PDF...',
                ),
              ),
          ],
        ),
      );
    } else if (_pageCount == 0) {
      content = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.picture_as_pdf_outlined,
                size: 42,
                color: hudSub,
              ),
              const SizedBox(height: 12),
              Text(
                _renderError ?? 'Preview unavailable on this platform',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: hudFg,
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.tonal(
                onPressed: _openExternally,
                style: FilledButton.styleFrom(
                  shape: const StadiumBorder(),
                ),
                child: Text(
                  _hasRemoteUrl && _resolvedLocalPath.isEmpty
                      ? 'Open in Browser'
                      : 'Open File',
                ),
              ),
            ],
          ),
        ),
      );
    } else {
      content = LayoutBuilder(
        builder: (context, constraints) {
          _viewportSize = constraints.biggest;
          final pageWidth = _currentPageWidth(constraints.maxWidth);

          final listView = ListView.builder(
            key: PageStorageKey<String>('pdf_pages_${widget.title}_$_resolvedLocalPath'),
            controller: _scrollCtrl,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            itemCount: _pageCount,
            itemExtentBuilder: (index, _) {
              final pageH = _heightForPage(index, pageWidth);
              return index < _pageCount - 1
                  ? pageH + _pageSeparatorHeight
                  : pageH;
            },
            itemBuilder: (context, index) {
              final cached = _pages[index] ??
                  (_resolvedLocalPath.isNotEmpty
                      ? _pdfService.getCachedPage(
                          _resolvedLocalPath,
                          pageIndex: index,
                          widthPx: _renderWidthPx,
                        )
                      : null);
              if (cached != null && !_pages.containsKey(index)) {
                _pages[index] = cached;
              }
              if (!_isDraggingScrubber) {
                unawaited(_ensurePageLoaded(index, preloadNeighbors: true));
              }

              final estHeight = _heightForPage(index, pageWidth);
              final showDivider = index < _pageCount - 1;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: pageWidth,
                    height: estHeight,
                    child: cached == null
                        ? Container(
                            color: Colors.white,
                            child: Center(
                              child: M3ExpressiveShapeLoader(
                                size: 46,
                                label: 'Page ${index + 1}',
                              ),
                            ),
                          )
                        : Image.memory(
                            cached,
                            width: pageWidth,
                            height: estHeight,
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                          ),
                  ),
                  if (showDivider)
                    Container(
                      width: pageWidth,
                      height: _pageSeparatorHeight,
                      color: const Color(0xFFD8DAE0),
                    ),
                ],
              );
            },
          );

          return Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (e) {
              _activePointers.add(e.pointer);
              if (_activePointers.length == 1 && _viewportSize != Size.zero) {
                final x = e.localPosition.dx;
                if (x <= 36.0) {
                  _edgeZone = _EdgeGestureZone.brightness;
                  _edgeStartY = e.localPosition.dy;
                  _edgeStartBrightness = _brightnessOverride ?? 0.7;
                  _edgeDragActive = false;
                } else {
                  _edgeZone = _EdgeGestureZone.none;
                  _edgeDragActive = false;
                }
              } else if (_activePointers.length >= 2) {
                _edgeZone = _EdgeGestureZone.none;
                _edgeDragActive = false;
                _stopScrollFling();
              }
            },
            onPointerMove: (e) {
              if (_activePointers.length == 1 &&
                  _edgeZone == _EdgeGestureZone.brightness &&
                  _viewportSize.height > 0) {
                final dy = e.localPosition.dy - _edgeStartY;
                if (!_edgeDragActive && dy.abs() > 8.0) {
                  setState(() => _edgeDragActive = true);
                }
                if (_edgeDragActive) {
                  final delta = -dy / (_viewportSize.height * 0.55);
                  _setBrightness(_edgeStartBrightness + delta, showHud: true);
                }
              }
            },
            onPointerUp: (e) {
              _activePointers.remove(e.pointer);
              if (_activePointers.isEmpty) {
                _edgeZone = _EdgeGestureZone.none;
                _edgeDragActive = false;
              }
            },
            onPointerCancel: (e) {
              _activePointers.remove(e.pointer);
              if (_activePointers.isEmpty) {
                _edgeZone = _EdgeGestureZone.none;
                _edgeDragActive = false;
              }
            },
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTapDown: (d) => _lastTapPos = d.localPosition,
              onTap: () => _handleSingleTap(_lastTapPos),
              onDoubleTapDown: (d) => _doubleTapDetails = d,
              onDoubleTap: _handleDoubleTap,
              child: InteractiveViewer(
                transformationController: _transformCtrl,
                minScale: 1.0,
                maxScale: 5.0,
                panEnabled: true,
                scaleEnabled: true,
                onInteractionStart: (details) {
                  _stopScrollFling();
                  _wasPinchInteraction = details.pointerCount >= 2;
                  _accumulatedScrollForHide = 0;
                },
                onInteractionUpdate: (details) {
                  if (_edgeDragActive || _isDraggingScrubber) return;
                  if (details.pointerCount >= 2) {
                    _wasPinchInteraction = true;
                    final zoomed = _transformCtrl.value.getMaxScaleOnAxis() > 1.04;
                    if (zoomed != _isZoomed && mounted) {
                      setState(() => _isZoomed = zoomed);
                    }
                    _hideControlsOnScroll();
                    return;
                  }

                  final scale = _transformCtrl.value.getMaxScaleOnAxis();
                  final dy = details.focalPointDelta.dy;
                  if (scale <= 1.03) {
                    if (_scrollCtrl.hasClients && dy != 0) {
                      final max = _scrollCtrl.position.maxScrollExtent;
                      final next = (_scrollCtrl.offset - dy).clamp(0.0, max);
                      if (next != _scrollCtrl.offset) {
                        _scrollCtrl.jumpTo(next);
                        _syncScrollStateFromOffset(next, max);
                      }
                      _accumulatedScrollForHide += dy.abs();
                      if (_accumulatedScrollForHide > 10.0) {
                        _hideControlsOnScroll();
                        _bumpPageScrubber();
                      }
                    }
                  } else if (_scrollCtrl.hasClients &&
                      dy != 0 &&
                      _viewportSize.height > 0) {
                    final ty = _transformCtrl.value.getTranslation().y;
                    final minTy = -(scale - 1.0) * _viewportSize.height;
                    final atBottom = ty <= minTy + 2.0 && dy < 0;
                    final atTop = ty >= -2.0 && dy > 0;
                    if (atBottom || atTop) {
                      final max = _scrollCtrl.position.maxScrollExtent;
                      final next =
                          (_scrollCtrl.offset - (dy / scale)).clamp(0.0, max);
                      if (next != _scrollCtrl.offset) {
                        _scrollCtrl.jumpTo(next);
                        _syncScrollStateFromOffset(next, max);
                      }
                      _hideControlsOnScroll();
                      _bumpPageScrubber();
                    }
                  }
                },
                onInteractionEnd: (details) {
                  final scale = _transformCtrl.value.getMaxScaleOnAxis();
                  if (scale < 1.03) {
                    if (scale != 1.0) {
                      _transformCtrl.value = Matrix4.identity();
                    }
                    if (_isZoomed && mounted) {
                      setState(() => _isZoomed = false);
                    }
                    if (!_wasPinchInteraction &&
                        !_edgeDragActive &&
                        !_isDraggingScrubber) {
                      _startScrollFling(-details.velocity.pixelsPerSecond.dy);
                    }
                  } else if (!_isZoomed && mounted) {
                    setState(() => _isZoomed = true);
                  }
                  _wasPinchInteraction = false;
                },
                child: NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (_isAnimatingPageJump || _isDraggingScrubber) return false;
                    if (_scrollCtrl.hasClients && _pageCount > 0) {
                      _syncScrollStateFromOffset(
                        _scrollCtrl.offset,
                        _scrollCtrl.position.maxScrollExtent,
                      );
                    }
                    return false;
                  },
                  child: _buildReadingFiltered(listView),
                ),
              ),
            ),
          );
        },
      );
    }

    return Scaffold(
      backgroundColor: bgColor,
      extendBodyBehindAppBar: true,
      extendBody: true,
      body: Stack(
        fit: StackFit.expand,
        children: [
          content,

          // ── Software Brightness Dimmer Overlay (only when user dims manually) ──
          if (_softwareDimOpacity > 0.005)
            IgnorePointer(
              child: Container(
                color: Colors.black.withValues(alpha: _softwareDimOpacity),
              ),
            ),

          // ── Floating Top Overlay Bar (Auto-Hides on Scroll) ──
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_showControls,
              child: AnimatedSlide(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                offset: _showControls ? Offset.zero : const Offset(0, -1),
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 180),
                  opacity: _showControls ? 1.0 : 0.0,
                  child: Container(
                    decoration: BoxDecoration(
                      color: hudBg,
                      border: Border(
                        bottom: BorderSide(
                          color: (isDarkMode ? Colors.white : cs.outlineVariant)
                              .withValues(alpha: 0.14),
                        ),
                      ),
                    ),
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
                        child: Row(
                          children: [
                            IconButton(
                              onPressed: () => Navigator.maybePop(context),
                              tooltip: 'Back',
                              icon: Icon(
                                Icons.arrow_back_rounded,
                                color: hudFg,
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    widget.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.inter(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: hudFg,
                                    ),
                                  ),
                                  if (_pageCount > 0)
                                    Text(
                                      'Page $_currentPage of $_pageCount',
                                      style: GoogleFonts.inter(
                                        fontSize: 11.5,
                                        color: hudSub,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (_isZoomed)
                              IconButton(
                                onPressed: () {
                                  _doubleTapDetails = null;
                                  _handleDoubleTap();
                                },
                                tooltip: 'Reset zoom',
                                icon: Icon(
                                  Icons.zoom_out_map_rounded,
                                  size: 20,
                                  color: hudFg,
                                ),
                              ),
                            PopupMenuButton<PdfReadingMode>(
                              tooltip: 'Reading mode',
                              initialValue: _readingMode,
                              color: isDarkMode
                                  ? const Color(0xFF232329)
                                  : cs.surfaceContainerHigh,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(18),
                              ),
                              onSelected: (mode) =>
                                  _setReadingMode(mode, showToast: true),
                              itemBuilder: (_) => PdfReadingMode.values
                                  .map(
                                    (mode) => PopupMenuItem<PdfReadingMode>(
                                      value: mode,
                                      child: Row(
                                        children: [
                                          Icon(
                                            mode.icon,
                                            size: 18,
                                            color: _readingMode == mode
                                                ? cs.primary
                                                : hudFg,
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              mode.label,
                                              style: GoogleFonts.inter(
                                                fontSize: 13.5,
                                                fontWeight: _readingMode == mode
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                                color: hudFg,
                                              ),
                                            ),
                                          ),
                                          if (_readingMode == mode)
                                            Icon(
                                              Icons.check_rounded,
                                              size: 17,
                                              color: cs.primary,
                                            ),
                                        ],
                                      ),
                                    ),
                                  )
                                  .toList(),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 6,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _readingMode.icon,
                                      size: 19,
                                      color: hudFg,
                                    ),
                                    const SizedBox(width: 2),
                                    Icon(
                                      Icons.arrow_drop_down_rounded,
                                      size: 18,
                                      color: hudSub,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: _showGestureGuideSheet,
                              tooltip: 'Reader gestures',
                              icon: Icon(
                                Icons.help_outline_rounded,
                                size: 20,
                                color: hudSub,
                              ),
                            ),
                            IconButton(
                              onPressed: _openExternally,
                              tooltip: 'Open externally',
                              icon: Icon(
                                Icons.open_in_new_rounded,
                                size: 20,
                                color: hudFg,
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
          ),

          // ── Google Drive-style Draggable Page Thumb + Floating Page Pill ──
          if (_pageCount > 1 && !_loadingCount && !_useWebFallback)
            Positioned(
              top: 108,
              bottom: 108,
              right: 0,
              child: LayoutBuilder(
                builder: (context, trackConstraints) {
                  const thumbHeight = 52.0;
                  final trackH = (trackConstraints.maxHeight - thumbHeight)
                      .clamp(1.0, 2000.0);
                  final thumbTop = _scrollProgress * trackH;
                  final showBubble = _showPageScrubber || _isDraggingScrubber;

                  return SizedBox(
                    width: 140,
                    height: trackConstraints.maxHeight,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          top: thumbTop,
                          right: 0,
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 180),
                            opacity: showBubble ? 1.0 : 0.0,
                            child: IgnorePointer(
                              ignoring: !showBubble,
                              child: GestureDetector(
                                key: const ValueKey('pdf_gdrive_scrubber_thumb'),
                                behavior: HitTestBehavior.opaque,
                                onVerticalDragStart: (details) {
                                  _stopScrollFling();
                                  _pageScrubberTimer?.cancel();
                                  _dragStartGlobalY = details.globalPosition.dy;
                                  _dragStartThumbFrac = _scrollProgress;
                                  setState(() {
                                    _isDraggingScrubber = true;
                                    _showPageScrubber = true;
                                  });
                                },
                                onVerticalDragUpdate: (details) {
                                  final deltaY =
                                      details.globalPosition.dy - _dragStartGlobalY;
                                  final nextFrac =
                                      (_dragStartThumbFrac + (deltaY / trackH))
                                          .clamp(0.0, 1.0);
                                  _scrubToFraction(nextFrac);
                                },
                                onVerticalDragEnd: (_) {
                                  setState(() => _isDraggingScrubber = false);
                                  _ensurePageLoaded(
                                    _currentPage - 1,
                                    preloadNeighbors: true,
                                  );
                                  _bumpPageScrubber();
                                },
                                onVerticalDragCancel: () {
                                  setState(() => _isDraggingScrubber = false);
                                  _bumpPageScrubber();
                                },
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                    left: 12,
                                    right: 4,
                                    top: 3,
                                    bottom: 3,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 11,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.black.withValues(
                                            alpha: 0.80,
                                          ),
                                          borderRadius: M3Shapes.fullRadius,
                                        ),
                                        child: Text(
                                          '$_currentPage / $_pageCount',
                                          style: GoogleFonts.inter(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Container(
                                        width: 24,
                                        height: thumbHeight - 6,
                                        decoration: BoxDecoration(
                                          color: _isDraggingScrubber
                                              ? cs.primary
                                              : (isDarkMode
                                                  ? Colors.white.withValues(
                                                      alpha: 0.88,
                                                    )
                                                  : const Color(0xFF3A3A40)),
                                          borderRadius:
                                              const BorderRadius.horizontal(
                                            left: Radius.circular(18),
                                            right: Radius.circular(8),
                                          ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.black.withValues(
                                                alpha: 0.22,
                                              ),
                                              blurRadius: 6,
                                            ),
                                          ],
                                        ),
                                        child: Icon(
                                          Icons.unfold_more_rounded,
                                          size: 16,
                                          color: _isDraggingScrubber
                                              ? cs.onPrimary
                                              : (isDarkMode
                                                  ? Colors.black
                                                  : Colors.white),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),

          // ── Edge Slide Brightness HUD ──
          if (_showEdgeBrightnessHud)
            Positioned(
              left: 22,
              top: 0,
              bottom: 0,
              child: Center(
                child: IgnorePointer(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.brightness_6_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${((_brightnessOverride ?? 1.0) * 100).round()}%',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // ── Transient Corner / Mode Gesture Pill ──
          if (_hudToastText != null)
            Positioned(
              top: 96,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.78),
                      borderRadius: M3Shapes.fullRadius,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_hudToastIcon != null) ...[
                          Icon(_hudToastIcon, size: 15, color: Colors.white),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          _hudToastText!,
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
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
  }
}

class _PdfGestureGuideRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _PdfGestureGuideRow({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: cs.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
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

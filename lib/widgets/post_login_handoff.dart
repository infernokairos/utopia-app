import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../widgets/app_motion.dart';

/// Plays a post-login choreographed transition over [child]:
/// 1. Starts on a blank surface matching the app background.
/// 2. Eases in a typing animation for `"utopia."` centered halfway to the top.
/// 3. Smoothly drags & scales the typed `"utopia."` directly onto [targetKey]'s
///    rendered header bounds while revealing [child] underneath.
class PostLoginHandoff extends StatefulWidget {
  const PostLoginHandoff({
    super.key,
    required this.active,
    required this.targetKey,
    required this.child,
    this.onRevealTarget,
    this.onCompleted,
  });

  final bool active;
  final GlobalKey targetKey;
  final Widget child;
  final VoidCallback? onRevealTarget;
  final VoidCallback? onCompleted;

  @override
  State<PostLoginHandoff> createState() => _PostLoginHandoffState();
}

class _PostLoginHandoffState extends State<PostLoginHandoff>
    with TickerProviderStateMixin {
  static const String _word = 'utopia';
  static const String _dot = '.';
  static const String _fullWordmark = '$_word$_dot';
  static const double _startScale = 1.28;

  // Phase 1: Blank pause -> caret ease-in -> typing "utopia." -> brief settle
  late final AnimationController _typeController;
  // Phase 2: Drag & scale onto targetKey + backdrop dissolve
  late final AnimationController _mergeController;

  final GlobalKey _stackKey = GlobalKey();

  bool _handoffVisible = false;
  bool _waitingForTarget = false;
  bool _targetWaitTimedOut = false;
  Rect? _targetRect;
  int _waitAttempts = 0;

  @override
  void initState() {
    super.initState();
    _typeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1320),
    )..addStatusListener(_onTypeStatusChanged);

    _mergeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 660),
    )..addStatusListener(_onMergeStatusChanged);

    if (widget.active) {
      _startHandoff();
    }
  }

  @override
  void didUpdateWidget(covariant PostLoginHandoff oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      _startHandoff();
    } else if (!widget.active && oldWidget.active) {
      _resetHandoff();
    }
  }

  @override
  void dispose() {
    _typeController.dispose();
    _mergeController.dispose();
    super.dispose();
  }

  void _startHandoff() {
    _targetRect = null;
    _waitingForTarget = false;
    _targetWaitTimedOut = false;
    _waitAttempts = 0;
    _handoffVisible = true;
    _mergeController.reset();
    _typeController.forward(from: 0.0);
  }

  void _resetHandoff() {
    _typeController.stop();
    _mergeController.stop();
    _handoffVisible = false;
    _waitingForTarget = false;
    _targetWaitTimedOut = false;
    _targetRect = null;
  }

  void _onTypeStatusChanged(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted || !widget.active) {
      return;
    }
    _attemptStartMerge();
  }

  void _attemptStartMerge() {
    if (!mounted || !widget.active) return;

    final rect = _measureTargetRect();
    if (rect != null) {
      setState(() {
        _targetRect = rect;
        _waitingForTarget = false;
      });
      _mergeController.forward(from: 0.0);
      return;
    }

    // Target may still be mounting (e.g. initial Firestore load); poll cleanly per frame up to ~2s.
    if (_waitAttempts < 120) {
      _waitingForTarget = true;
      _waitAttempts++;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.active && _waitingForTarget) {
          _attemptStartMerge();
        }
      });
      WidgetsBinding.instance.scheduleFrame();
      return;
    }

    // Defensive fallback if target never attached: smoothly reveal child.
    setState(() {
      _waitingForTarget = false;
      _targetWaitTimedOut = true;
    });
    _mergeController.forward(from: 0.0);
  }

  void _onMergeStatusChanged(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    widget.onRevealTarget?.call();
    setState(() {
      _handoffVisible = false;
    });
    widget.onCompleted?.call();
  }

  Rect? _measureTargetRect() {
    final targetContext = widget.targetKey.currentContext;
    final stackContext = _stackKey.currentContext;
    if (targetContext == null || stackContext == null) return null;

    final targetBox = targetContext.findRenderObject() as RenderBox?;
    final stackBox = stackContext.findRenderObject() as RenderBox?;
    if (targetBox == null ||
        stackBox == null ||
        !targetBox.hasSize ||
        !stackBox.hasSize) {
      return null;
    }

    final topLeft = targetBox.localToGlobal(Offset.zero, ancestor: stackBox);
    if (!topLeft.dx.isFinite || !topLeft.dy.isFinite) return null;
    return topLeft & targetBox.size;
  }

  @override
  Widget build(BuildContext context) {
    final showOverlay = widget.active && _handoffVisible;
    final cs = Theme.of(context).colorScheme;

    return Stack(
      key: _stackKey,
      children: [
        widget.child,
        if (showOverlay)
          Positioned.fill(
            child: AbsorbPointer(
              child: Material(
                type: MaterialType.transparency,
                child: AnimatedBuilder(
                  animation: Listenable.merge([
                    _typeController,
                    _mergeController,
                  ]),
                  builder: (context, _) {
                    return _buildHandoffFrame(context, cs);
                  },
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildHandoffFrame(BuildContext context, ColorScheme cs) {
    final mediaSize = MediaQuery.sizeOf(context);
    final safePadding = MediaQuery.paddingOf(context);
    final textScaler = MediaQuery.textScalerOf(context);

    final scaffoldDefault = Theme.of(context).textTheme.bodyMedium;
    final baseStyle = (scaffoldDefault ?? const TextStyle()).merge(
      GoogleFonts.inter(
        fontSize: 32,
        fontWeight: FontWeight.w700,
        letterSpacing: -1.2,
        color: cs.onSurface,
        decoration: TextDecoration.none,
      ),
    );
    final dotStyle = baseStyle.copyWith(
      color: cs.primary,
      decoration: TextDecoration.none,
    );

    final metrics = _measureWordmarkMetrics(
      baseStyle: baseStyle,
      dotStyle: dotStyle,
      textScaler: textScaler,
    );

    final baseSize = _targetRect?.size ?? metrics.totalSize;
    final availableHeight =
        (mediaSize.height - safePadding.top - safePadding.bottom).clamp(
          200.0,
          mediaSize.height,
        );

    // Aligned horizontally centered, halfway between top edge and vertical center.
    final startCenterY = safePadding.top + availableHeight * 0.25;
    final startTopLeft = Offset(
      (mediaSize.width - (baseSize.width * _startScale)) / 2,
      startCenterY - (baseSize.height * _startScale) / 2,
    );

    final rawTypeT = _typeController.value;
    final rawMergeT = _mergeController.value;
    final mergeCurveT = M3Motion.emphasizedDecelerate.transform(rawMergeT);

    // Re-measure live target during merge if available so orientation/insets never drift.
    final liveRect =
        (_mergeController.isAnimating || _targetRect != null)
            ? (_measureTargetRect() ?? _targetRect)
            : null;

    final currentTopLeft = liveRect != null && !_targetWaitTimedOut
        ? Offset.lerp(startTopLeft, liveRect.topLeft, mergeCurveT)!
        : startTopLeft;
    final currentScale = liveRect != null && !_targetWaitTimedOut
        ? lerpDouble(_startScale, 1.0, mergeCurveT)!
        : _startScale;

    // Backdrop stays fully opaque during typing and dissolves during the glide.
    final double backdropOpacity;
    if (_targetWaitTimedOut) {
      backdropOpacity = (1.0 - Curves.easeOut.transform(rawMergeT)).clamp(
        0.0,
        1.0,
      );
    } else if (rawMergeT <= 0.0) {
      backdropOpacity = 1.0;
    } else {
      final fadeT = ((rawMergeT - 0.16) / 0.74).clamp(0.0, 1.0);
      backdropOpacity = 1.0 - Curves.easeInOut.transform(fadeT);
    }

    // Typing sub-timelines inside _typeController (0.0 .. 1.0 over 1320ms):
    // - 0.00 .. 0.16 (~210ms): pure blank screen
    // - 0.16 .. 0.28 (~160ms): caret eases in
    // - 0.28 .. 0.84 (~740ms): "utopia." types out letter by letter
    // - 0.84 .. 1.00 (~210ms): caret eases out, completed wordmark settles
    final caretEnterT = ((rawTypeT - 0.16) / 0.12).clamp(0.0, 1.0);
    final typingT = ((rawTypeT - 0.28) / 0.56).clamp(0.0, 1.0);
    final caretExitT = ((rawTypeT - 0.84) / 0.12).clamp(0.0, 1.0);

    final double caretOpacity;
    final double caretScaleY;
    if (rawTypeT < 0.16 || rawMergeT > 0.0) {
      caretOpacity = 0.0;
      caretScaleY = 0.0;
    } else if (rawTypeT < 0.84) {
      final eased = M3Motion.emphasizedDecelerate.transform(caretEnterT);
      caretOpacity = eased;
      caretScaleY = lerpDouble(0.25, 1.0, eased)!;
    } else {
      final exit = Curves.easeOut.transform(caretExitT);
      caretOpacity = 1.0 - exit;
      caretScaleY = lerpDouble(1.0, 0.25, exit)!;
    }

    final wordOpacity = _targetWaitTimedOut
        ? (1.0 - Curves.easeOut.transform(rawMergeT)).clamp(0.0, 1.0)
        : 1.0;

    return Stack(
      children: [
        Positioned.fill(
          child: Opacity(
            opacity: backdropOpacity,
            child: ColoredBox(color: cs.surfaceContainerLowest),
          ),
        ),
        if (rawTypeT >= 0.16)
          Positioned(
            key: const ValueKey<String>('post_login_handoff_wordmark'),
            left: currentTopLeft.dx,
            top: currentTopLeft.dy,
            child: Opacity(
              opacity: wordOpacity,
              child: Transform.scale(
                alignment: Alignment.topLeft,
                scale: currentScale,
                child: _TypedWordmark(
                  baseStyle: baseStyle,
                  dotStyle: dotStyle,
                  metrics: metrics,
                  typingT: typingT,
                  caretOpacity: caretOpacity,
                  caretScaleY: caretScaleY,
                  caretColor: cs.primary,
                ),
              ),
            ),
          ),
      ],
    );
  }

  _WordmarkMetrics _measureWordmarkMetrics({
    required TextStyle baseStyle,
    required TextStyle dotStyle,
    required TextScaler textScaler,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: _word,
        style: baseStyle,
        children: [TextSpan(text: _dot, style: dotStyle)],
      ),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();

    final caretXs = <double>[];
    for (int i = 0; i <= _fullWordmark.length; i++) {
      final offset = painter.getOffsetForCaret(
        TextPosition(offset: i),
        Rect.zero,
      );
      caretXs.add(offset.dx);
    }

    return _WordmarkMetrics(
      totalSize: painter.size,
      caretXs: caretXs,
    );
  }
}

class _WordmarkMetrics {
  const _WordmarkMetrics({
    required this.totalSize,
    required this.caretXs,
  });

  final Size totalSize;
  final List<double> caretXs;
}

class _TypedWordmark extends StatelessWidget {
  const _TypedWordmark({
    required this.baseStyle,
    required this.dotStyle,
    required this.metrics,
    required this.typingT,
    required this.caretOpacity,
    required this.caretScaleY,
    required this.caretColor,
  });

  final TextStyle baseStyle;
  final TextStyle dotStyle;
  final _WordmarkMetrics metrics;
  final double typingT;
  final double caretOpacity;
  final double caretScaleY;
  final Color caretColor;

  static const String _fullWordmark = 'utopia.';

  @override
  Widget build(BuildContext context) {
    final count = _fullWordmark.length;
    final isTypingComplete = typingT >= 1.0;

    // Smoothly interpolated caret position across character keystrokes.
    final scaledProgress = typingT * count;
    final activeIndex = scaledProgress.floor().clamp(0, count);
    final stepFraction = (scaledProgress - activeIndex).clamp(0.0, 1.0);
    final easedStep = Curves.easeOutCubic.transform(
      (stepFraction / 0.55).clamp(0.0, 1.0),
    );
    final fromX = metrics.caretXs[activeIndex];
    final toX =
        activeIndex < count ? metrics.caretXs[activeIndex + 1] : fromX;
    final caretX = lerpDouble(fromX, toX, easedStep)!;

    // Once typing finishes, render the exact two-span Text.rich used on FocusScreen
    // so kerning and subpixel metrics match 1:1 on merge.
    final Widget textWidget;
    if (isTypingComplete) {
      textWidget = Text.rich(
        TextSpan(
          text: 'utopia',
          style: baseStyle,
          children: [TextSpan(text: '.', style: dotStyle)],
        ),
        maxLines: 1,
      );
    } else {
      final spans = <InlineSpan>[];
      for (int i = 0; i < count; i++) {
        final charT = ((scaledProgress - i) / 0.72).clamp(0.0, 1.0);
        final alpha = Curves.easeOut.transform(charT);
        final charStyle = i == count - 1 ? dotStyle : baseStyle;
        spans.add(
          TextSpan(
            text: _fullWordmark[i],
            style: charStyle.copyWith(
              color: charStyle.color!.withValues(alpha: alpha),
            ),
          ),
        );
      }
      textWidget = Text.rich(
        TextSpan(children: spans),
        maxLines: 1,
      );
    }

    final caretHeight = metrics.totalSize.height * 0.68;
    final caretTop = (metrics.totalSize.height - caretHeight) * 0.52;

    return SizedBox(
      width: metrics.totalSize.width,
      height: metrics.totalSize.height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          textWidget,
          if (caretOpacity > 0.001)
            Positioned(
              left: caretX + 1.5,
              top: caretTop,
              child: Opacity(
                opacity: caretOpacity,
                child: Transform.scale(
                  scaleY: caretScaleY,
                  alignment: Alignment.center,
                  child: Container(
                    width: 2.0,
                    height: caretHeight,
                    decoration: BoxDecoration(
                      color: caretColor,
                      borderRadius: BorderRadius.circular(2),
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

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../main.dart';
import '../services/do_you_know_service.dart';
import '../theme/attendance_colors.dart';
import '../theme/m3_expressive_theme.dart';
import 'app_motion.dart';

/// A single concise discovery tip shown inside [DoYouKnowBox].
class DoYouKnowTip {
  const DoYouKnowTip({
    required this.title,
    required this.description,
    this.icon = Icons.lightbulb_outline_rounded,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String description;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;
}

/// Minimal, high-hierarchy "Do you know?" discovery card.
///
/// Designed for 1-second scannability:
/// - Quiet uppercase eyebrow (`DO YOU KNOW`) with `Don't show again` & `×`
/// - Prominent bold hook + one crisp line of copy + optional quick action pill
/// - Smooth tip cycling via swipe, Next tap, or progress segments
class DoYouKnowBox extends StatefulWidget {
  const DoYouKnowBox({
    super.key,
    required this.sectionId,
    required this.tips,
    this.margin = EdgeInsets.zero,
    this.isClassicStyle = false,
    this.service,
  });

  final String sectionId;
  final List<DoYouKnowTip> tips;
  final EdgeInsetsGeometry margin;
  final bool isClassicStyle;
  final DoYouKnowService? service;

  @override
  State<DoYouKnowBox> createState() => _DoYouKnowBoxState();
}

class _DoYouKnowBoxState extends State<DoYouKnowBox>
    with SingleTickerProviderStateMixin {
  DoYouKnowService get _service => widget.service ?? DoYouKnowService.instance;

  late final AnimationController _entranceController;
  late final Animation<double> _entranceFade;
  late final Animation<Offset> _entranceSlide;

  int _currentIndex = 0;
  int _slideDirection = 1;
  bool _hasBeenVisible = false;
  bool _isCollapsing = false;
  Timer? _collapseTimer;

  @override
  void initState() {
    super.initState();
    _currentIndex = _service.tipIndexFor(widget.sectionId, widget.tips.length);
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _entranceFade = CurvedAnimation(
      parent: _entranceController,
      curve: M3Motion.emphasizedDecelerate,
    );
    _entranceSlide = Tween<Offset>(
      begin: const Offset(0, 0.06),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: M3Motion.emphasizedDecelerate,
      ),
    );

    _service.addListener(_onServiceChanged);
    if (_service.isVisibleFor(widget.sectionId) && widget.tips.isNotEmpty) {
      _hasBeenVisible = true;
      _entranceController.forward();
    } else {
      unawaited(_service.ensureLoaded());
    }
  }

  @override
  void didUpdateWidget(covariant DoYouKnowBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      (oldWidget.service ?? DoYouKnowService.instance).removeListener(
        _onServiceChanged,
      );
      _service.addListener(_onServiceChanged);
    }
    if (oldWidget.sectionId != widget.sectionId) {
      _currentIndex =
          _service.tipIndexFor(widget.sectionId, widget.tips.length);
      _hasBeenVisible =
          _service.isVisibleFor(widget.sectionId) && widget.tips.isNotEmpty;
      _isCollapsing = false;
    }
    if (widget.tips.isNotEmpty && _currentIndex >= widget.tips.length) {
      _currentIndex = 0;
    }
  }

  @override
  void dispose() {
    _collapseTimer?.cancel();
    _service.removeListener(_onServiceChanged);
    _entranceController.dispose();
    super.dispose();
  }

  void _onServiceChanged() {
    if (!mounted) return;
    final visibleNow =
        _service.isVisibleFor(widget.sectionId) && widget.tips.isNotEmpty;
    if (visibleNow && !_hasBeenVisible) {
      setState(() {
        _hasBeenVisible = true;
        _isCollapsing = false;
        _currentIndex =
            _service.tipIndexFor(widget.sectionId, widget.tips.length);
      });
      _entranceController.forward(from: 0);
    } else if (!visibleNow && _hasBeenVisible && !_isCollapsing) {
      setState(() => _isCollapsing = true);
      _collapseTimer?.cancel();
      _collapseTimer = Timer(const Duration(milliseconds: 240), () {
        if (mounted) {
          setState(() => _isCollapsing = false);
        }
      });
    } else {
      setState(() {});
    }
  }

  void _stepTip(int delta) {
    if (widget.tips.length <= 1) return;
    HapticFeedback.selectionClick();
    final next =
        ((_currentIndex + delta) % widget.tips.length + widget.tips.length) %
            widget.tips.length;
    setState(() {
      _slideDirection = delta >= 0 ? 1 : -1;
      _currentIndex = next;
    });
    _service.setTipIndex(widget.sectionId, next, widget.tips.length);
  }

  void _dismissForNow() {
    HapticFeedback.lightImpact();
    _service.dismissForSession(widget.sectionId);
  }

  void _dontShowAgain() {
    HapticFeedback.lightImpact();
    unawaited(_service.disableForeverFor(widget.sectionId));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.tips.isEmpty) return const SizedBox.shrink();

    final isVisible = _service.isVisibleFor(widget.sectionId);
    if (!isVisible && !_isCollapsing) {
      return const SizedBox.shrink();
    }

    final cs = Theme.of(context).colorScheme;
    final classic = widget.isClassicStyle;
    final tip = widget.tips[_currentIndex.clamp(0, widget.tips.length - 1)];
    final hasMultiple = widget.tips.length > 1;
    final hasAction = tip.actionLabel != null && tip.onAction != null;

    final cardColor = AttendanceColors.cardSurface(
      cs,
      darkSurface: classic ? U.card : cs.surfaceContainer,
    );
    final borderColor = AttendanceColors.cardBorderColor(
      cs,
      isClassic: classic,
      customBorder: classic ? U.border : cs.outlineVariant,
    );
    final accent = classic ? U.primary : cs.primary;
    final titleColor = classic ? U.text : cs.onSurface;
    final bodyColor = classic ? U.sub : cs.onSurfaceVariant;

    TextStyle fontStyle({
      required double size,
      required FontWeight weight,
      required Color color,
      double? height,
      double? letterSpacing,
    }) {
      return classic
          ? GoogleFonts.robotoFlex(
              fontSize: size,
              fontWeight: weight,
              color: color,
              height: height,
              letterSpacing: letterSpacing,
            )
          : GoogleFonts.inter(
              fontSize: size,
              fontWeight: weight,
              color: color,
              height: height,
              letterSpacing: letterSpacing,
            );
    }

    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: M3Motion.emphasizedAccelerate,
      alignment: Alignment.topCenter,
      child: !isVisible
          ? const SizedBox(width: double.infinity, height: 0)
          : FadeTransition(
              opacity: _entranceFade,
              child: SlideTransition(
                position: _entranceSlide,
                child: Padding(
                  padding: widget.margin,
                  child: GestureDetector(
                    onHorizontalDragEnd: hasMultiple
                        ? (details) {
                            final vx = details.primaryVelocity ?? 0;
                            if (vx < -180) {
                              _stepTip(1);
                            } else if (vx > 180) {
                              _stepTip(-1);
                            }
                          }
                        : null,
                    child: Container(
                      decoration: BoxDecoration(
                        color: cardColor,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: borderColor, width: 0.8),
                      ),
                      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // ── Quiet Eyebrow Row ──
                          Row(
                            children: [
                              TweenAnimationBuilder<double>(
                                key: ValueKey('bulb_$_currentIndex'),
                                tween: Tween(begin: 0.8, end: 1.0),
                                duration: const Duration(milliseconds: 300),
                                curve: M3Motion.expressiveCurve,
                                builder: (context, scale, child) =>
                                    Transform.scale(scale: scale, child: child),
                                child: Icon(
                                  Icons.tips_and_updates_rounded,
                                  size: 12,
                                  color: accent,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                hasMultiple
                                    ? 'DO YOU KNOW · ${_currentIndex + 1}/${widget.tips.length}'
                                    : 'DO YOU KNOW',
                                style: fontStyle(
                                  size: 10,
                                  weight: FontWeight.w700,
                                  color: accent,
                                  letterSpacing: 0.8,
                                ),
                              ),
                              const Spacer(),
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _dontShowAgain,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  child: Text(
                                    "Don't show again",
                                    style: fontStyle(
                                      size: 11,
                                      weight: FontWeight.w500,
                                      color: bodyColor.withValues(alpha: 0.65),
                                    ),
                                  ),
                                ),
                              ),
                              Tooltip(
                                message: 'Hide for now',
                                child: InkWell(
                                  onTap: _dismissForNow,
                                  borderRadius: M3Shapes.fullRadius,
                                  child: Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: Icon(
                                      Icons.close_rounded,
                                      size: 15,
                                      color: bodyColor.withValues(alpha: 0.65),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),

                          // ── Hero Hook + One-Line Copy + Single CTA ──
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: hasMultiple ? () => _stepTip(1) : null,
                                  child: AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 220),
                                    switchInCurve:
                                        M3Motion.emphasizedDecelerate,
                                    switchOutCurve:
                                        M3Motion.emphasizedAccelerate,
                                    layoutBuilder:
                                        (currentChild, previousChildren) {
                                      return Stack(
                                        alignment: Alignment.centerLeft,
                                        children: [
                                          ...previousChildren,
                                          ?currentChild,
                                        ],
                                      );
                                    },
                                    transitionBuilder: (child, animation) {
                                      final offsetAnim = Tween<Offset>(
                                        begin: Offset(
                                          0.05 * _slideDirection,
                                          0,
                                        ),
                                        end: Offset.zero,
                                      ).animate(animation);
                                      return FadeTransition(
                                        opacity: animation,
                                        child: SlideTransition(
                                          position: offsetAnim,
                                          child: child,
                                        ),
                                      );
                                    },
                                    child: Column(
                                      key: ValueKey(
                                        '${widget.sectionId}_tip_$_currentIndex',
                                      ),
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          tip.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: fontStyle(
                                            size: 15,
                                            weight: FontWeight.w700,
                                            color: titleColor,
                                            letterSpacing: -0.3,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          tip.description,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: fontStyle(
                                            size: 12.5,
                                            weight: FontWeight.w400,
                                            color: bodyColor,
                                            height: 1.32,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              if (hasAction || hasMultiple) ...[
                                const SizedBox(width: 12),
                                if (hasAction)
                                  Material(
                                    color: accent.withValues(alpha: 0.13),
                                    borderRadius: M3Shapes.fullRadius,
                                    clipBehavior: Clip.antiAlias,
                                    child: InkWell(
                                      onTap: () {
                                        HapticFeedback.selectionClick();
                                        tip.onAction?.call();
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 7,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              tip.actionLabel!,
                                              style: fontStyle(
                                                size: 12,
                                                weight: FontWeight.w700,
                                                color: accent,
                                              ),
                                            ),
                                            const SizedBox(width: 3),
                                            Icon(
                                              Icons.arrow_forward_rounded,
                                              size: 13,
                                              color: accent,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  )
                                else
                                  Tooltip(
                                    message: 'Next tip',
                                    child: Material(
                                      color: bodyColor.withValues(alpha: 0.08),
                                      shape: const CircleBorder(),
                                      clipBehavior: Clip.antiAlias,
                                      child: InkWell(
                                        onTap: () => _stepTip(1),
                                        child: Padding(
                                          padding: const EdgeInsets.all(8),
                                          child: Icon(
                                            Icons.chevron_right_rounded,
                                            size: 18,
                                            color: titleColor,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ],
                          ),

                          // ── Minimal Tappable Step Indicator ──
                          if (hasMultiple) ...[
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                for (var i = 0; i < widget.tips.length; i++)
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () {
                                      if (i == _currentIndex) return;
                                      _stepTip(i - _currentIndex);
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.only(
                                        right: 5,
                                        top: 2,
                                        bottom: 2,
                                      ),
                                      child: AnimatedContainer(
                                        duration: const Duration(
                                          milliseconds: 220,
                                        ),
                                        curve: Curves.easeOutCubic,
                                        width: i == _currentIndex ? 18 : 6,
                                        height: 3.5,
                                        decoration: BoxDecoration(
                                          color: i == _currentIndex
                                              ? accent
                                              : bodyColor.withValues(
                                                  alpha: 0.22,
                                                ),
                                          borderRadius: M3Shapes.fullRadius,
                                        ),
                                      ),
                                    ),
                                  ),
                                const Spacer(),
                                if (hasAction)
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => _stepTip(1),
                                    child: Padding(
                                      padding: const EdgeInsets.only(left: 8),
                                      child: Text(
                                        'Next →',
                                        style: fontStyle(
                                          size: 11,
                                          weight: FontWeight.w600,
                                          color: bodyColor.withValues(
                                            alpha: 0.75,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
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

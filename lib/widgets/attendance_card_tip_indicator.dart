import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/attendance_card_tip_service.dart';
import '../theme/attendance_colors.dart';
import 'app_motion.dart';

/// Anchored discovery indicator pointing up at the Home Attendance card,
/// teaching users they can long-press the card to switch between 20 styles.
///
/// Appears after the app has been opened a few times and includes a
/// "Don't show this again" checkbox alongside an "OK" button.
class AttendanceCardTipIndicator extends StatefulWidget {
  const AttendanceCardTipIndicator({
    super.key,
    this.margin = EdgeInsets.zero,
    this.pointerLeftOffset = 34.0,
    this.service,
  });

  final EdgeInsetsGeometry margin;
  final double pointerLeftOffset;
  final AttendanceCardTipService? service;

  @override
  State<AttendanceCardTipIndicator> createState() =>
      _AttendanceCardTipIndicatorState();
}

class _AttendanceCardTipIndicatorState extends State<AttendanceCardTipIndicator>
    with SingleTickerProviderStateMixin {
  AttendanceCardTipService get _service =>
      widget.service ?? AttendanceCardTipService.instance;

  late final AnimationController _entranceController;
  late final Animation<double> _entranceFade;
  late final Animation<Offset> _entranceSlide;

  bool _dontShowAgain = false;
  bool _hasBeenVisible = false;
  bool _isCollapsing = false;
  Timer? _collapseTimer;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _entranceFade = CurvedAnimation(
      parent: _entranceController,
      curve: M3Motion.emphasizedDecelerate,
    );
    _entranceSlide = Tween<Offset>(
      begin: const Offset(0, -0.04),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: M3Motion.emphasizedDecelerate,
      ),
    );

    _service.addListener(_onServiceChanged);
    if (_service.shouldShowTip) {
      _hasBeenVisible = true;
      _entranceController.forward();
    } else {
      unawaited(_service.ensureLoaded());
    }
  }

  @override
  void didUpdateWidget(covariant AttendanceCardTipIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      (oldWidget.service ?? AttendanceCardTipService.instance).removeListener(
        _onServiceChanged,
      );
      _service.addListener(_onServiceChanged);
      _onServiceChanged();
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
    final visibleNow = _service.shouldShowTip;
    if (visibleNow && !_hasBeenVisible) {
      setState(() {
        _hasBeenVisible = true;
        _isCollapsing = false;
      });
      _entranceController.forward(from: 0);
    } else if (!visibleNow && _hasBeenVisible && !_isCollapsing) {
      setState(() => _isCollapsing = true);
      _collapseTimer?.cancel();
      _collapseTimer = Timer(const Duration(milliseconds: 240), () {
        if (mounted) {
          setState(() {
            _isCollapsing = false;
            _hasBeenVisible = false;
          });
        }
      });
    } else {
      setState(() {});
    }
  }

  void _toggleDontShowAgain([bool? value]) {
    HapticFeedback.selectionClick();
    setState(() {
      _dontShowAgain = value ?? !_dontShowAgain;
    });
  }

  Future<void> _handleOk() async {
    HapticFeedback.lightImpact();
    await _service.acknowledge(dontShowAgain: _dontShowAgain);
  }

  @override
  Widget build(BuildContext context) {
    final isVisible = _service.shouldShowTip;
    if (!isVisible && !_isCollapsing) {
      return const SizedBox.shrink();
    }

    final cs = Theme.of(context).colorScheme;
    final isDark = AttendanceColors.isDark(cs);
    final surfaceColor = isDark
        ? cs.surfaceContainerHigh
        : Color.alphaBlend(
            cs.primary.withValues(alpha: 0.04),
            cs.surfaceContainerLowest,
          );
    final borderColor = cs.primary.withValues(alpha: isDark ? 0.28 : 0.24);
    const pointerWidth = 18.0;
    const pointerHeight = 9.0;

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
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // Main Callout Card
                      Container(
                        margin: const EdgeInsets.only(top: pointerHeight - 1),
                        decoration: BoxDecoration(
                          color: surfaceColor,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: borderColor, width: 1.0),
                          boxShadow: isDark
                              ? null
                              : [
                                  BoxShadow(
                                    color: cs.primary.withValues(alpha: 0.06),
                                    blurRadius: 16,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                        ),
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // ── Tier 1: Icon Badge + Eyebrow + Style Pill + Headline ──
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: cs.primaryContainer,
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                  child: Icon(
                                    Icons.touch_app_rounded,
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
                                      Row(
                                        children: [
                                          Expanded(
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              alignment: Alignment.centerLeft,
                                              child: Text(
                                                'CARD TIP',
                                                maxLines: 1,
                                                style: GoogleFonts.inter(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w700,
                                                  letterSpacing: 0.9,
                                                  color: cs.primary,
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 9,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: cs.primary
                                                  .withValues(alpha: 0.11),
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                            ),
                                            child: Text(
                                              '20 styles',
                                              maxLines: 1,
                                              style: GoogleFonts.inter(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: cs.primary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerLeft,
                                        child: Text(
                                          'Long press to change this',
                                          maxLines: 1,
                                          style: GoogleFonts.inter(
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: -0.35,
                                            color: cs.onSurface,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),

                            // ── Tier 2: Concise Explanation ──
                            Text(
                              'Press and hold the attendance card above anytime to pick a different style.',
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.w400,
                                height: 1.42,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 12),

                            Divider(
                              height: 1,
                              thickness: 0.8,
                              color: cs.outlineVariant.withValues(alpha: 0.4),
                            ),
                            const SizedBox(height: 8),

                            // ── Tier 3: "Don't show this again" Checkbox + OK Button ──
                            Row(
                              children: [
                                Expanded(
                                  child: InkWell(
                                    onTap: () => _toggleDontShowAgain(),
                                    borderRadius: BorderRadius.circular(10),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 4,
                                        horizontal: 2,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          SizedBox(
                                            width: 20,
                                            height: 20,
                                            child: Checkbox(
                                              value: _dontShowAgain,
                                              onChanged: _toggleDontShowAgain,
                                              materialTapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                              visualDensity:
                                                  VisualDensity.compact,
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(5),
                                              ),
                                              side: BorderSide(
                                                color: cs.onSurfaceVariant
                                                    .withValues(alpha: 0.65),
                                                width: 1.5,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Flexible(
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              alignment: Alignment.centerLeft,
                                              child: Text(
                                                "Don't show this again",
                                                maxLines: 1,
                                                style: GoogleFonts.inter(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w500,
                                                  color: cs.onSurfaceVariant,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                FilledButton(
                                  onPressed: _handleOk,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: cs.primary,
                                    foregroundColor: cs.onPrimary,
                                    elevation: 0,
                                    minimumSize: const Size(68, 36),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                      vertical: 8,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  child: Text(
                                    'OK',
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.2,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),

                      // Upward Pointer Caret anchored directly toward the card above
                      Positioned(
                        top: 0,
                        left: widget.pointerLeftOffset,
                        child: CustomPaint(
                          size: const Size(pointerWidth, pointerHeight),
                          painter: _UpwardTipCaretPainter(
                            fillColor: surfaceColor,
                            borderColor: borderColor,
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

class _UpwardTipCaretPainter extends CustomPainter {
  const _UpwardTipCaretPainter({
    required this.fillColor,
    required this.borderColor,
  });

  final Color fillColor;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final fillPath = Path()
      ..moveTo(0, h)
      ..lineTo(w * 0.5 - 1.2, 1.2)
      ..quadraticBezierTo(w * 0.5, 0, w * 0.5 + 1.2, 1.2)
      ..lineTo(w, h)
      ..close();

    canvas.drawPath(fillPath, Paint()..color = fillColor);

    final borderPath = Path()
      ..moveTo(0.5, h - 0.5)
      ..lineTo(w * 0.5 - 1.2, 1.2)
      ..quadraticBezierTo(w * 0.5, 0, w * 0.5 + 1.2, 1.2)
      ..lineTo(w - 0.5, h - 0.5);

    canvas.drawPath(
      borderPath,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _UpwardTipCaretPainter oldDelegate) =>
      oldDelegate.fillColor != fillColor ||
      oldDelegate.borderColor != borderColor;
}

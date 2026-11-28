import 'dart:math' as math;
import 'dart:ui' show lerpDouble;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Material 3 Expressive animated shape-morphing loading indicator.
///
/// Continuously morphs and rotates smoothly across organic M3 Expressive
/// geometric silhouettes (circle, squircle, 4-lobe clover, 6-petal cookie,
/// 8-scallop starburst) with harmonic spring easing, optionally framed inside
/// a soft tonal container.
class M3ExpressiveShapeLoader extends StatefulWidget {
  final double size;
  final Color? color;
  final Color? containerColor;
  final bool showContainer;
  final String? label;

  const M3ExpressiveShapeLoader({
    super.key,
    this.size = 48,
    this.color,
    this.containerColor,
    this.showContainer = true,
    this.label,
  });

  @override
  State<M3ExpressiveShapeLoader> createState() =>
      _M3ExpressiveShapeLoaderState();
}

class _M3ExpressiveShapeLoaderState extends State<M3ExpressiveShapeLoader>
    with TickerProviderStateMixin {
  late final AnimationController _morphController;
  late final AnimationController _rotationController;

  @override
  void initState() {
    super.initState();
    _morphController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    )..repeat();

    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 5200),
    )..repeat();
  }

  @override
  void dispose() {
    _morphController.dispose();
    _rotationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = widget.color ?? cs.primary;
    final bg = widget.containerColor ?? cs.primaryContainer.withValues(alpha: 0.72);
    final shapeSize = widget.showContainer ? widget.size * 0.62 : widget.size;

    final indicator = SizedBox(
      width: widget.size,
      height: widget.size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (widget.showContainer)
            Container(
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                color: bg,
                shape: BoxShape.circle,
              ),
            ),
          AnimatedBuilder(
            animation: Listenable.merge([_morphController, _rotationController]),
            builder: (context, _) {
              return Transform.rotate(
                angle: _rotationController.value * 2 * math.pi,
                child: CustomPaint(
                  size: Size(shapeSize, shapeSize),
                  painter: _ExpressiveShapePainter(
                    morphPhase: _morphController.value,
                    color: fg,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );

    if (widget.label == null || widget.label!.trim().isEmpty) {
      return indicator;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        indicator,
        const SizedBox(height: 14),
        Text(
          widget.label!,
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            color: cs.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// Morphs smoothly through 5 Material 3 Expressive polar harmonic silhouettes.
class _ExpressiveShapePainter extends CustomPainter {
  final double morphPhase;
  final Color color;

  const _ExpressiveShapePainter({
    required this.morphPhase,
    required this.color,
  });

  /// Each stop defines a pair of polar cosine harmonics (freq, amp) so the
  /// curve remains C2-smooth while shifting between distinct expressive shapes.
  static const List<(int f1, double a1, int f2, double a2)> _keyframes = [
    (4, 0.14, 8, 0.03), // Soft 4-lobe squircle/clover
    (6, 0.13, 12, 0.02), // 6-petal flower cookie
    (3, 0.13, 6, 0.04), // Soft tri-lobe / rounded triangle
    (8, 0.10, 16, 0.02), // 8-scallop starburst
    (2, 0.14, 4, 0.05), // Pill-oval / expressive diamond
  ];

  static double _smoothStep(double t) {
    final clamped = t.clamp(0.0, 1.0);
    return clamped * clamped * (3.0 - 2.0 * clamped);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final baseRadius = math.min(size.width, size.height) * 0.42;

    final scaled = morphPhase * _keyframes.length;
    final idxA = scaled.floor() % _keyframes.length;
    final idxB = (idxA + 1) % _keyframes.length;
    final localT = _smoothStep(scaled - scaled.floor());

    final kfA = _keyframes[idxA];
    final kfB = _keyframes[idxB];

    const int steps = 96;
    final path = Path();

    for (int i = 0; i <= steps; i++) {
      final theta = (i / steps) * 2 * math.pi;

      final rA = 1.0 +
          kfA.$2 * math.cos(kfA.$1 * theta) +
          kfA.$4 * math.cos(kfA.$3 * theta);
      final rB = 1.0 +
          kfB.$2 * math.cos(kfB.$1 * theta) +
          kfB.$4 * math.cos(kfB.$3 * theta);

      final r = baseRadius * (lerpDouble(rA, rB, localT) ?? 1.0);
      final x = center.dx + r * math.cos(theta);
      final y = center.dy + r * math.sin(theta);

      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_ExpressiveShapePainter oldDelegate) =>
      oldDelegate.morphPhase != morphPhase || oldDelegate.color != color;
}

/// Wavy Material 3 Expressive linear progress bar for offline downloads.
class M3ExpressiveWavyProgress extends StatefulWidget {
  final double? progress;
  final double height;
  final Color? color;
  final Color? trackColor;

  const M3ExpressiveWavyProgress({
    super.key,
    this.progress,
    this.height = 10,
    this.color,
    this.trackColor,
  });

  @override
  State<M3ExpressiveWavyProgress> createState() =>
      _M3ExpressiveWavyProgressState();
}

class _M3ExpressiveWavyProgressState extends State<M3ExpressiveWavyProgress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _waveController;

  @override
  void initState() {
    super.initState();
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
  }

  @override
  void dispose() {
    _waveController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = widget.color ?? cs.primary;
    final track = widget.trackColor ?? cs.surfaceContainerHighest;

    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: AnimatedBuilder(
        animation: _waveController,
        builder: (context, _) {
          return CustomPaint(
            painter: _WavyProgressPainter(
              progress: widget.progress?.clamp(0.0, 1.0),
              phase: _waveController.value * 2 * math.pi,
              activeColor: active,
              trackColor: track,
            ),
          );
        },
      ),
    );
  }
}

class _WavyProgressPainter extends CustomPainter {
  final double? progress;
  final double phase;
  final Color activeColor;
  final Color trackColor;

  const _WavyProgressPainter({
    required this.progress,
    required this.phase,
    required this.activeColor,
    required this.trackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height / 2;
    final strokeWidth = (size.height * 0.36).clamp(2.5, 4.5);
    final leftEdge = strokeWidth / 2;
    final rightEdge = size.width - strokeWidth / 2;
    if (rightEdge <= leftEdge) return;

    final trackPaint = Paint()
      ..color = trackColor
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;

    // Separate the straight inactive track from the active wave with an M3 gap
    // so the background line never runs behind the squiggly curve.
    final gap = strokeWidth + 3.0;

    final double segStart;
    final double segEnd;
    if (progress == null) {
      final span = (rightEdge - leftEdge) * 0.36;
      final totalTravel = (rightEdge - leftEdge) + span;
      final head = leftEdge + (phase / (2 * math.pi)) * totalTravel;
      final tail = head - span;
      segStart = tail.clamp(leftEdge, rightEdge);
      segEnd = head.clamp(leftEdge, rightEdge);
    } else {
      segStart = leftEdge;
      segEnd = lerpDouble(leftEdge, rightEdge, progress!.clamp(0.0, 1.0))!
          .clamp(leftEdge, rightEdge);
    }

    final hasActiveWave = segEnd > segStart + 1.0;

    if (!hasActiveWave) {
      canvas.drawLine(Offset(leftEdge, midY), Offset(rightEdge, midY), trackPaint);
      return;
    }

    // Draw inactive track ONLY outside the active wave range (never underneath it).
    if (segStart - gap > leftEdge + 1.0) {
      canvas.drawLine(
        Offset(leftEdge, midY),
        Offset(segStart - gap, midY),
        trackPaint,
      );
    }
    if (segEnd + gap < rightEdge - 1.0) {
      canvas.drawLine(
        Offset(segEnd + gap, midY),
        Offset(rightEdge, midY),
        trackPaint,
      );
    }

    final amplitude = (size.height - strokeWidth) * 0.42;
    final wavePath = Path();
    const double step = 1.0;
    bool started = false;
    for (double x = segStart; x <= segEnd; x += step) {
      final y = midY + math.sin((x * 0.16) - phase) * amplitude;
      if (!started) {
        wavePath.moveTo(x, y);
        started = true;
      } else {
        wavePath.lineTo(x, y);
      }
    }
    wavePath.lineTo(
      segEnd,
      midY + math.sin((segEnd * 0.16) - phase) * amplitude,
    );

    final activePaint = Paint()
      ..color = activeColor
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;

    canvas.drawPath(wavePath, activePaint);
  }

  @override
  bool shouldRepaint(_WavyProgressPainter old) =>
      old.progress != progress ||
      old.phase != phase ||
      old.activeColor != activeColor ||
      old.trackColor != trackColor;
}

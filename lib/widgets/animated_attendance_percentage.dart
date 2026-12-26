import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Five curated pro transitions for animating attendance percentage increases.
enum AttendanceIncreaseTransition {
  odometerRoll,
  velvetCount,
  slotCascade,
  blurBloom,
  springPop;

  String get shortLabel {
    switch (this) {
      case AttendanceIncreaseTransition.odometerRoll:
        return 'Odometer';
      case AttendanceIncreaseTransition.velvetCount:
        return 'Velvet';
      case AttendanceIncreaseTransition.slotCascade:
        return 'Cascade';
      case AttendanceIncreaseTransition.blurBloom:
        return 'Morph';
      case AttendanceIncreaseTransition.springPop:
        return 'Precision';
    }
  }

  String get title {
    switch (this) {
      case AttendanceIncreaseTransition.odometerRoll:
        return 'Odometer Drum';
      case AttendanceIncreaseTransition.velvetCount:
        return 'Velvet Glide';
      case AttendanceIncreaseTransition.slotCascade:
        return 'Slot Cascade';
      case AttendanceIncreaseTransition.blurBloom:
        return 'Luminous Morph';
      case AttendanceIncreaseTransition.springPop:
        return 'Elastic Precision';
    }
  }

  String get description {
    switch (this) {
      case AttendanceIncreaseTransition.odometerRoll:
        return 'Mechanical rolling digit wheels with carry physics';
      case AttendanceIncreaseTransition.velvetCount:
        return 'Silky slow glide with crossfading digits & emerald sheen';
      case AttendanceIncreaseTransition.slotCascade:
        return 'Crisp stepped ticker cascade per changing digit';
      case AttendanceIncreaseTransition.blurBloom:
        return 'Optical vertical motion blur & luminous tint fade';
      case AttendanceIncreaseTransition.springPop:
        return 'Steady climb ending with spring pop & light gleam';
    }
  }

  Duration get duration {
    switch (this) {
      case AttendanceIncreaseTransition.odometerRoll:
        return const Duration(milliseconds: 1750);
      case AttendanceIncreaseTransition.velvetCount:
        return const Duration(milliseconds: 2000);
      case AttendanceIncreaseTransition.slotCascade:
        return const Duration(milliseconds: 1650);
      case AttendanceIncreaseTransition.blurBloom:
        return const Duration(milliseconds: 1800);
      case AttendanceIncreaseTransition.springPop:
        return const Duration(milliseconds: 1600);
    }
  }

  String get storageKey => name;

  static AttendanceIncreaseTransition fromStorage(String? value) {
    for (final t in AttendanceIncreaseTransition.values) {
      if (t.name == value) return t;
    }
    return AttendanceIncreaseTransition.odometerRoll;
  }
}

/// Persists and broadcasts the selected attendance number-increase animation.
class AttendanceIncreasePrefs {
  AttendanceIncreasePrefs._();

  static const transitionKey = 'attendance_increase_transition';

  static final ValueNotifier<AttendanceIncreaseTransition> transitionNotifier =
      ValueNotifier<AttendanceIncreaseTransition>(
        AttendanceIncreaseTransition.odometerRoll,
      );

  static bool _loaded = false;

  static Future<void> load({bool force = false}) async {
    if (_loaded && !force) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      transitionNotifier.value = AttendanceIncreaseTransition.fromStorage(
        prefs.getString(transitionKey),
      );
      _loaded = true;
    } catch (_) {}
  }

  static Future<void> setTransition(
    AttendanceIncreaseTransition transition,
  ) async {
    transitionNotifier.value = transition;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(transitionKey, transition.storageKey);
    } catch (_) {}
  }
}

/// Slowly animates an attendance percentage when it increases, using one of the
/// five selectable pro transitions. Unchanged or decreased values render statically.
class AnimatedAttendancePercentage extends StatefulWidget {
  const AnimatedAttendancePercentage({
    super.key,
    required this.value,
    required this.style,
    this.decimalStyle,
    this.showPercentSign = true,
    this.decimalPlaces = 1,
    this.previousValue,
    this.increaseKey,
    this.playOncePerSession = false,
    this.transitionOverride,
    this.replaySeed,
    this.increaseHighlightColor,
    this.splitDecimal = false,
    this.textScaler,
  });

  final double value;
  final TextStyle style;
  final TextStyle? decimalStyle;
  final bool showPercentSign;
  final int decimalPlaces;

  /// Optional baseline value when mounting with an already-computed increase.
  final double? previousValue;

  /// Optional token identifying this specific increase event.
  final Object? increaseKey;

  /// Prevents replaying the mount animation for the same [increaseKey] when
  /// switching tabs or remounting.
  final bool playOncePerSession;

  /// Explicit transition override (used by the preview testing sheet).
  final AttendanceIncreaseTransition? transitionOverride;

  /// Incrementing this value forces a replay from [previousValue] to [value].
  final int? replaySeed;

  /// Highlight tint blended gently during the climb.
  final Color? increaseHighlightColor;

  /// Renders integer and `.decimal%` parts with [style] and [decimalStyle].
  final bool splitDecimal;

  final TextScaler? textScaler;

  static final Set<String> _playedSessionKeys = <String>{};

  @override
  State<AnimatedAttendancePercentage> createState() =>
      _AnimatedAttendancePercentageState();
}

class _AnimatedAttendancePercentageState
    extends State<AnimatedAttendancePercentage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  double _fromValue = 0.0;
  double _toValue = 0.0;
  bool _hasActiveIncrease = false;

  AttendanceIncreaseTransition get _activeTransition =>
      widget.transitionOverride ??
      AttendanceIncreasePrefs.transitionNotifier.value;

  @override
  void initState() {
    super.initState();
    unawaited(AttendanceIncreasePrefs.load());
    _controller = AnimationController(
      vsync: this,
      duration: _activeTransition.duration,
    );
    AttendanceIncreasePrefs.transitionNotifier.addListener(_onPrefsChanged);

    _fromValue = widget.value;
    _toValue = widget.value;

    final prev = widget.previousValue;
    if (prev != null && widget.value > prev + 0.005) {
      if (_shouldPlayInitialIncrease()) {
        _markSessionKeyPlayed();
        _fromValue = prev;
        _toValue = widget.value;
        _hasActiveIncrease = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _hasActiveIncrease) {
            _controller.forward(from: 0.0);
          }
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant AnimatedAttendancePercentage oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.transitionOverride != oldWidget.transitionOverride) {
      _controller.duration = _activeTransition.duration;
    }

    // Explicit replay trigger (e.g. preview testing sheet)
    if (widget.replaySeed != oldWidget.replaySeed &&
        widget.replaySeed != null) {
      final prev = widget.previousValue ?? oldWidget.value;
      if (widget.value > prev + 0.005) {
        _startIncrease(from: prev, to: widget.value);
        return;
      }
    }

    // Live value increased while widget stayed mounted
    if (widget.value > oldWidget.value + 0.005) {
      final startFrom = _controller.isAnimating
          ? _currentInterpolatedValue()
          : oldWidget.value;
      _markSessionKeyPlayed();
      _startIncrease(from: startFrom, to: widget.value);
      return;
    }

    // Value decreased: snap immediately without increase animation
    if (widget.value < oldWidget.value - 0.005) {
      _controller.stop();
      _hasActiveIncrease = false;
      _fromValue = widget.value;
      _toValue = widget.value;
      return;
    }

    // Async metadata resolved after mount (e.g. todaySummary loaded)
    if (widget.increaseKey != oldWidget.increaseKey &&
        widget.previousValue != null &&
        widget.value > widget.previousValue! + 0.005 &&
        _shouldPlayInitialIncrease()) {
      _markSessionKeyPlayed();
      _startIncrease(from: widget.previousValue!, to: widget.value);
    }
  }

  bool _shouldPlayInitialIncrease() {
    if (!widget.playOncePerSession || widget.increaseKey == null) {
      return true;
    }
    return !AnimatedAttendancePercentage._playedSessionKeys.contains(
      widget.increaseKey.toString(),
    );
  }

  void _markSessionKeyPlayed() {
    if (widget.playOncePerSession && widget.increaseKey != null) {
      AnimatedAttendancePercentage._playedSessionKeys.add(
        widget.increaseKey.toString(),
      );
    }
  }

  void _onPrefsChanged() {
    if (!mounted) return;
    _controller.duration = _activeTransition.duration;
  }

  void _startIncrease({required double from, required double to}) {
    _controller.duration = _activeTransition.duration;
    _fromValue = from;
    _toValue = to;
    _hasActiveIncrease = true;
    _controller.forward(from: 0.0);
  }

  double _currentInterpolatedValue() {
    final t = const Cubic(0.18, 1.0, 0.28, 1.0).transform(_controller.value);
    return lerpDouble(_fromValue, _toValue, t) ?? _toValue;
  }

  @override
  void dispose() {
    AttendanceIncreasePrefs.transitionNotifier.removeListener(_onPrefsChanged);
    _controller.dispose();
    super.dispose();
  }

  Color _defaultHighlightColor(BuildContext context) {
    if (widget.increaseHighlightColor != null) {
      return widget.increaseHighlightColor!;
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return isDark ? const Color(0xFF34D399) : const Color(0xFF059669);
  }

  String _formatValue(double v) {
    final fixed = v.toStringAsFixed(widget.decimalPlaces);
    return widget.showPercentSign ? '$fixed%' : fixed;
  }

  Widget _buildStaticText(double val, {Color? overrideColor, Shadow? shadow}) {
    final intStyle = (overrideColor == null && shadow == null)
        ? widget.style
        : widget.style.copyWith(
            color: overrideColor ?? widget.style.color,
            shadows: shadow != null ? [shadow] : widget.style.shadows,
          );
    if (widget.splitDecimal && widget.decimalPlaces > 0) {
      final parts = val.toStringAsFixed(widget.decimalPlaces).split('.');
      final decBase = widget.decimalStyle ?? widget.style;
      final decStyle = (overrideColor == null && shadow == null)
          ? decBase
          : decBase.copyWith(
              color: overrideColor ?? decBase.color,
              shadows: shadow != null ? [shadow] : decBase.shadows,
            );
      return Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(parts[0], style: intStyle, textScaler: widget.textScaler),
          Text(
            '.${parts[1]}${widget.showPercentSign ? '%' : ''}',
            style: decStyle,
            textScaler: widget.textScaler,
          ),
        ],
      );
    }

    return Text(
      _formatValue(val),
      style: intStyle,
      textScaler: widget.textScaler,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasActiveIncrease || _toValue <= _fromValue + 0.005) {
      return _buildStaticText(widget.value);
    }

    return ValueListenableBuilder<AttendanceIncreaseTransition>(
      valueListenable: AttendanceIncreasePrefs.transitionNotifier,
      builder: (context, prefTransition, _) {
        final transition = widget.transitionOverride ?? prefTransition;
        return AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final rawT = _controller.value;
            if (rawT <= 0.0) {
              return _buildStaticText(_fromValue);
            }
            if (rawT >= 1.0) {
              return _buildStaticText(_toValue);
            }

            final highlight = _defaultHighlightColor(context);
            switch (transition) {
              case AttendanceIncreaseTransition.velvetCount:
                return _buildVelvetCount(rawT, highlight);
              case AttendanceIncreaseTransition.odometerRoll:
                return _buildOdometerRoll(rawT, highlight);
              case AttendanceIncreaseTransition.slotCascade:
                return _buildSlotCascade(rawT, highlight);
              case AttendanceIncreaseTransition.blurBloom:
                return _buildBlurBloom(rawT, highlight);
              case AttendanceIncreaseTransition.springPop:
                return _buildSpringPop(rawT, highlight);
            }
          },
        );
      },
    );
  }

  Widget _buildVelvetCount(double rawT, Color highlight) {
    // Balanced ease-in-out-to-soft-landing curve so every tenth glides visibly
    // over the full duration instead of rushing in the first 300ms.
    final t = const Cubic(0.32, 0.04, 0.18, 1.0).transform(rawT);
    final val = (lerpDouble(_fromValue, _toValue, t) ?? _toValue).clamp(
      _fromValue,
      _toValue,
    );
    final bell = math.sin(rawT * math.pi).clamp(0.0, 1.0);
    final baseColor =
        widget.style.color ?? Theme.of(context).colorScheme.onSurface;
    final blended = Color.lerp(baseColor, highlight, bell * 0.50);
    final glow = Shadow(
      color: highlight.withValues(alpha: bell * 0.34),
      blurRadius: 14 * bell,
    );

    final placesFactor = math.pow(10, widget.decimalPlaces).toDouble();
    final targetStep = (_toValue * placesFactor).round();
    final scaled = val * placesFactor;
    final currStep = math.min(scaled.floor(), targetStep);
    final nextStep = math.min(currStep + 1, targetStep);
    final rawFrac = (scaled - currStep).clamp(0.0, 1.0);
    final frac = currStep >= targetStep
        ? 0.0
        : Curves.easeInOutSine.transform(rawFrac);

    final currStr = (currStep / placesFactor).toStringAsFixed(
      widget.decimalPlaces,
    );
    final nextStr = (nextStep / placesFactor).toStringAsFixed(
      widget.decimalPlaces,
    );

    final intStyle = widget.style.copyWith(
      color: blended,
      shadows: [glow],
    );
    final decBase = widget.decimalStyle ?? widget.style;
    final decStyle = decBase.copyWith(
      color: blended,
      shadows: [glow],
    );

    final dotIdx = nextStr.indexOf('.');
    final paddedCurr = currStr.padLeft(nextStr.length, ' ');

    final children = <Widget>[];
    for (int i = 0; i < nextStr.length; i++) {
      final nextCh = nextStr[i];
      final currCh = paddedCurr[i];
      final isDecimalPart =
          widget.splitDecimal && dotIdx != -1 && i >= dotIdx;
      final charStyle = isDecimalPart ? decStyle : intStyle;

      if (currCh == nextCh || nextCh == '.' || frac <= 0.001) {
        children.add(
          Text(
            frac > 0.5 ? nextCh : (currCh == ' ' ? nextCh : currCh),
            style: charStyle,
            textScaler: widget.textScaler,
          ),
        );
      } else {
        final fontSize = charStyle.fontSize ?? 16.0;
        final drift = fontSize * (charStyle.height ?? 1.15) * 0.28;
        final hideLeadingSpace = currCh == ' ';

        children.add(
          Stack(
            alignment: Alignment.center,
            children: [
              Opacity(
                opacity: 0.0,
                child: Text(
                  nextCh,
                  style: charStyle,
                  textScaler: widget.textScaler,
                ),
              ),
              if (!hideLeadingSpace)
                Transform.translate(
                  offset: Offset(0, -frac * drift),
                  child: Opacity(
                    opacity: (1.0 - frac).clamp(0.0, 1.0),
                    child: Text(
                      currCh,
                      style: charStyle,
                      textScaler: widget.textScaler,
                    ),
                  ),
                ),
              Transform.translate(
                offset: Offset(0, (1.0 - frac) * drift),
                child: Opacity(
                  opacity: frac.clamp(0.0, 1.0),
                  child: Text(
                    nextCh,
                    style: charStyle,
                    textScaler: widget.textScaler,
                  ),
                ),
              ),
            ],
          ),
        );
      }
    }

    if (widget.showPercentSign) {
      final pctStyle = widget.splitDecimal ? decStyle : intStyle;
      children.add(
        Text('%', style: pctStyle, textScaler: widget.textScaler),
      );
    }

    return Transform.scale(
      scale: 1.0 + 0.025 * bell,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: widget.splitDecimal
            ? CrossAxisAlignment.baseline
            : CrossAxisAlignment.center,
        textBaseline: widget.splitDecimal ? TextBaseline.alphabetic : null,
        children: children,
      ),
    );
  }

  Widget _buildBlurBloom(double rawT, Color highlight) {
    final t = const Cubic(0.16, 1.0, 0.30, 1.0).transform(rawT);
    final val = lerpDouble(_fromValue, _toValue, t) ?? _toValue;
    final bell = math.sin(rawT * math.pi).clamp(0.0, 1.0);
    final baseColor = widget.style.color ?? Theme.of(context).colorScheme.onSurface;
    final blended = Color.lerp(baseColor, highlight, bell * 0.65);

    Widget content = _buildStaticText(val, overrideColor: blended);
    final sigmaY = bell * 2.1;
    if (sigmaY > 0.05) {
      content = ImageFiltered(
        imageFilter: ImageFilter.blur(
          sigmaX: bell * 0.35,
          sigmaY: sigmaY,
        ),
        child: content,
      );
    }

    return Transform.translate(
      offset: Offset(0, -2.5 * bell),
      child: Transform.scale(
        scale: 1.0 + 0.045 * bell,
        child: content,
      ),
    );
  }

  Widget _buildSpringPop(double rawT, Color highlight) {
    const splitPoint = 0.70;
    final climbFraction = (rawT / splitPoint).clamp(0.0, 1.0);
    final climbT = const Cubic(0.20, 1.0, 0.32, 1.0).transform(climbFraction);
    final val = lerpDouble(_fromValue, _toValue, climbT) ?? _toValue;

    final popFraction = ((rawT - splitPoint) / (1.0 - splitPoint)).clamp(
      0.0,
      1.0,
    );
    final scale = popFraction > 0.0 && popFraction < 1.0
        ? 1.0 +
              0.08 *
                  math.sin(popFraction * math.pi) *
                  math.exp(-1.5 * popFraction)
        : 1.0;

    final baseColor = widget.style.color ?? Theme.of(context).colorScheme.onSurface;
    final climbGlow = rawT < splitPoint
        ? math.sin(climbFraction * math.pi) * 0.32
        : (1.0 - popFraction) * 0.25;
    final blended = Color.lerp(baseColor, highlight, climbGlow.clamp(0.0, 1.0));

    Widget textWidget = _buildStaticText(val, overrideColor: blended);

    if (popFraction > 0.02 && popFraction < 0.98) {
      final sweep = -0.5 + popFraction * 2.0;
      textWidget = ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (bounds) {
          return LinearGradient(
            begin: Alignment(sweep - 0.35, -0.2),
            end: Alignment(sweep + 0.35, 0.2),
            colors: [
              Colors.transparent,
              highlight.withValues(alpha: 0.55),
              Colors.white.withValues(alpha: 0.65),
              highlight.withValues(alpha: 0.55),
              Colors.transparent,
            ],
            stops: const [0.0, 0.3, 0.5, 0.7, 1.0],
          ).createShader(bounds);
        },
        child: textWidget,
      );
    }

    return Transform.scale(scale: scale, child: textWidget);
  }

  Widget _buildSlotCascade(double rawT, Color highlight) {
    final t = const Cubic(0.22, 1.0, 0.36, 1.0).transform(rawT);
    const totalSteps = 7;
    final exactStep = t * totalSteps;
    final stepIndex = exactStep.floor().clamp(0, totalSteps);
    final stepFrac = (exactStep - stepIndex).clamp(0.0, 1.0);

    final prevStepVal =
        lerpDouble(_fromValue, _toValue, (stepIndex - 1).clamp(0, totalSteps) / totalSteps) ??
        _fromValue;
    final currStepVal =
        lerpDouble(_fromValue, _toValue, stepIndex / totalSteps) ?? _toValue;

    final prevStr = prevStepVal.toStringAsFixed(widget.decimalPlaces);
    final currStr = currStepVal.toStringAsFixed(widget.decimalPlaces);

    final bell = math.sin(rawT * math.pi).clamp(0.0, 1.0);
    final baseColor = widget.style.color ?? Theme.of(context).colorScheme.onSurface;
    final activeTint = Color.lerp(baseColor, highlight, bell * 0.42);

    final intStyle = widget.style.copyWith(color: activeTint);
    final decBase = widget.decimalStyle ?? widget.style;
    final decStyle = decBase.copyWith(color: activeTint);

    final dotIdx = currStr.indexOf('.');
    final paddedPrev = prevStr.padLeft(currStr.length, ' ');

    final slotAnim = Curves.easeOutBack.transform(stepFrac.clamp(0.0, 1.0));
    final slotFade = Curves.easeOut.transform(stepFrac.clamp(0.0, 1.0));

    final children = <Widget>[];
    for (int i = 0; i < currStr.length; i++) {
      final ch = currStr[i];
      final prevCh = paddedPrev[i];
      final isDecimalPart =
          widget.splitDecimal && dotIdx != -1 && i >= dotIdx;
      final charStyle = isDecimalPart ? decStyle : intStyle;
      final changed = ch != prevCh && stepIndex > 0;

      if (!changed || ch == '.') {
        children.add(
          Text(ch, style: charStyle, textScaler: widget.textScaler),
        );
      } else {
        final h = (charStyle.fontSize ?? 16) * (charStyle.height ?? 1.15);
        children.add(
          ClipRect(
            child: Transform.translate(
              offset: Offset(0, (1.0 - slotAnim) * h * 0.48),
              child: Opacity(
                opacity: (0.35 + 0.65 * slotFade).clamp(0.0, 1.0),
                child: Text(ch, style: charStyle, textScaler: widget.textScaler),
              ),
            ),
          ),
        );
      }
    }

    if (widget.showPercentSign) {
      final pctStyle = widget.splitDecimal ? decStyle : intStyle;
      children.add(
        Text('%', style: pctStyle, textScaler: widget.textScaler),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: widget.splitDecimal
          ? CrossAxisAlignment.baseline
          : CrossAxisAlignment.center,
      textBaseline: widget.splitDecimal ? TextBaseline.alphabetic : null,
      children: children,
    );
  }

  Widget _buildOdometerRoll(double rawT, Color highlight) {
    final t = const Cubic(0.18, 1.0, 0.28, 1.0).transform(rawT);
    final val = lerpDouble(_fromValue, _toValue, t) ?? _toValue;

    final bell = math.sin(rawT * math.pi).clamp(0.0, 1.0);
    final baseColor = widget.style.color ?? Theme.of(context).colorScheme.onSurface;
    final activeColor = Color.lerp(baseColor, highlight, bell * 0.35);

    final intStyle = widget.style.copyWith(color: activeColor);
    final decBase = widget.decimalStyle ?? widget.style;
    final decStyle = decBase.copyWith(color: activeColor);

    final placesFactor = math.pow(10, widget.decimalPlaces).toDouble();
    final safeScaled = val * placesFactor + 1e-6;
    final floorFormatted =
        (safeScaled.floor() / placesFactor).toStringAsFixed(widget.decimalPlaces);
    final dotIdx = floorFormatted.indexOf('.');
    final intLen = dotIdx == -1 ? floorFormatted.length : dotIdx;

    // Build digit wheels from left to right.
    final children = <Widget>[];
    int placePowerFromRight = floorFormatted.replaceAll('.', '').length - 1;

    for (int i = 0; i < floorFormatted.length; i++) {
      final ch = floorFormatted[i];
      final isDecimalPart = widget.splitDecimal && dotIdx != -1 && i >= dotIdx;
      final charStyle = isDecimalPart ? decStyle : intStyle;

      if (ch == '.') {
        children.add(
          Text('.', style: charStyle, textScaler: widget.textScaler),
        );
        continue;
      }

      final placeScale = math.pow(10, placePowerFromRight).toDouble();
      placePowerFromRight--;

      final totalInPlace = safeScaled / placeScale;
      final baseIdx = totalInPlace.floor();
      final subFrac = totalInPlace - baseIdx;

      final double roll;
      if (placeScale <= 1.001) {
        // Least-significant decimal digit rolls continuously.
        roll = subFrac.clamp(0.0, 1.0);
      } else {
        // Higher digits smoothly carry over during the last 28% of a cycle.
        const carryThreshold = 0.72;
        if (subFrac > carryThreshold) {
          roll = Curves.easeInOutCubic.transform(
            ((subFrac - carryThreshold) / (1.0 - carryThreshold)).clamp(0.0, 1.0),
          );
        } else {
          roll = 0.0;
        }
      }

      final currDigit = baseIdx % 10;
      final nextDigit = (baseIdx + 1) % 10;

      // Keep leading digits crisp when not carrying.
      if (roll <= 0.001) {
        children.add(
          Text(
            '$currDigit',
            style: charStyle,
            textScaler: widget.textScaler,
          ),
        );
      } else {
        final fontSize = charStyle.fontSize ?? 16.0;
        final lineH = fontSize * (charStyle.height ?? 1.15);
        final isHighestIntDigit = i == 0 && intLen > 1 && currDigit == 0;

        children.add(
          ClipRect(
            child: Stack(
              alignment: Alignment.center,
              children: [
                // Invisible spacer preserving exact tabular digit width & baseline.
                Opacity(
                  opacity: 0.0,
                  child: Text(
                    '8',
                    style: charStyle,
                    textScaler: widget.textScaler,
                  ),
                ),
                Transform.translate(
                  offset: Offset(0, -roll * lineH * 0.85),
                  child: Opacity(
                    opacity: isHighestIntDigit
                        ? 0.0
                        : (1.0 - roll * 0.75).clamp(0.0, 1.0),
                    child: Text(
                      '$currDigit',
                      style: charStyle,
                      textScaler: widget.textScaler,
                    ),
                  ),
                ),
                Transform.translate(
                  offset: Offset(0, (1.0 - roll) * lineH * 0.85),
                  child: Opacity(
                    opacity: (0.25 + roll * 0.75).clamp(0.0, 1.0),
                    child: Text(
                      '$nextDigit',
                      style: charStyle,
                      textScaler: widget.textScaler,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }

    if (widget.showPercentSign) {
      final pctStyle = widget.splitDecimal ? decStyle : intStyle;
      children.add(
        Text('%', style: pctStyle, textScaler: widget.textScaler),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: widget.splitDecimal
          ? CrossAxisAlignment.baseline
          : CrossAxisAlignment.center,
      textBaseline: widget.splitDecimal ? TextBaseline.alphabetic : null,
      children: children,
    );
  }
}

/// Interactive preview & selection bottom sheet displaying all 5 attendance
/// percentage increase transitions side-by-side.
Future<AttendanceIncreaseTransition?> showAttendanceAnimationStyleSheet(
  BuildContext context, {
  double? sampleCurrentPercentage,
}) {
  return showModalBottomSheet<AttendanceIncreaseTransition>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _AttendanceAnimationStyleSheet(
      sampleCurrentPercentage: sampleCurrentPercentage,
    ),
  );
}

class _AttendanceAnimationStyleSheet extends StatefulWidget {
  const _AttendanceAnimationStyleSheet({
    this.sampleCurrentPercentage,
  });

  final double? sampleCurrentPercentage;

  @override
  State<_AttendanceAnimationStyleSheet> createState() =>
      _AttendanceAnimationStyleSheetState();
}

class _AttendanceAnimationStyleSheetState
    extends State<_AttendanceAnimationStyleSheet> {
  static const List<double> _deltaPresets = [0.6, 2.4, 5.8];

  double _selectedDelta = 2.4;
  bool _autoLoop = true;
  int _globalReplaySeed = 1;
  final Map<AttendanceIncreaseTransition, int> _cardReplaySeeds = {};
  Timer? _loopTimer;

  double get _targetPercentage {
    final raw = widget.sampleCurrentPercentage;
    if (raw != null && raw > 10.0 && raw <= 100.0) {
      return raw;
    }
    return 82.4;
  }

  double get _fromPercentage =>
      (_targetPercentage - _selectedDelta).clamp(0.0, 99.9);

  @override
  void initState() {
    super.initState();
    unawaited(AttendanceIncreasePrefs.load());
    _syncAutoLoopTimer();
  }

  @override
  void dispose() {
    _loopTimer?.cancel();
    super.dispose();
  }

  void _syncAutoLoopTimer() {
    _loopTimer?.cancel();
    if (!_autoLoop) return;
    _loopTimer = Timer.periodic(const Duration(milliseconds: 3200), (_) {
      if (!mounted) return;
      _replayAll();
    });
  }

  void _replayAll() {
    setState(() {
      _globalReplaySeed++;
      for (final t in AttendanceIncreaseTransition.values) {
        _cardReplaySeeds[t] = (_cardReplaySeeds[t] ?? 0) + 1;
      }
    });
  }

  void _replaySingle(AttendanceIncreaseTransition t) {
    HapticFeedback.selectionClick();
    setState(() {
      _cardReplaySeeds[t] = (_cardReplaySeeds[t] ?? 0) + 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = cs.brightness == Brightness.dark;
    final emerald = isDark ? const Color(0xFF34D399) : const Color(0xFF059669);
    final media = MediaQuery.of(context);
    final availableH = (media.size.height - media.padding.top).clamp(
      0.0,
      media.size.height,
    );
    final maxH = (media.size.height * 0.88).clamp(0.0, availableH);

    return SafeArea(
      bottom: false,
      child: Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 620, maxHeight: maxH),
          child: Material(
            color: cs.surfaceContainerLowest,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            clipBehavior: Clip.antiAlias,
          child: ValueListenableBuilder<AttendanceIncreaseTransition>(
            valueListenable: AttendanceIncreasePrefs.transitionNotifier,
            builder: (context, selectedTransition, _) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 10),
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: cs.outlineVariant.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 14, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Attendance % animation',
                                style: GoogleFonts.inter(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.4,
                                  color: cs.onSurface,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '5 transitions · preview live & tap to select',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            _replayAll();
                          },
                          icon: const Icon(Icons.replay_rounded, size: 16),
                          label: Text(
                            'Replay',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          onPressed: () =>
                              Navigator.pop(context, selectedTransition),
                          icon: const Icon(Icons.close_rounded),
                          color: cs.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),

                  // ── Preview controls (delta presets & auto-loop toggle) ──
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final d in _deltaPresets) ...[
                            ChoiceChip(
                              label: Text(
                                '+${d.toStringAsFixed(1)}%',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              selected: (_selectedDelta - d).abs() < 0.05,
                              onSelected: (_) {
                                HapticFeedback.selectionClick();
                                setState(() => _selectedDelta = d);
                                _replayAll();
                              },
                              visualDensity: VisualDensity.compact,
                            ),
                            const SizedBox(width: 6),
                          ],
                          FilterChip(
                            avatar: Icon(
                              _autoLoop
                                  ? Icons.loop_rounded
                                  : Icons.pause_circle_outline_rounded,
                              size: 15,
                            ),
                            label: Text(
                              'Auto-loop',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            selected: _autoLoop,
                            onSelected: (val) {
                              HapticFeedback.selectionClick();
                              setState(() => _autoLoop = val);
                              _syncAutoLoopTimer();
                              if (val) _replayAll();
                            },
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                    ),
                  ),

                  Expanded(
                    child: ListView.separated(
                      padding: EdgeInsets.fromLTRB(
                        20,
                        4,
                        20,
                        28 + MediaQuery.paddingOf(context).bottom,
                      ),
                      itemCount: AttendanceIncreaseTransition.values.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        final t = AttendanceIncreaseTransition.values[index];
                        final isSelected = t == selectedTransition;
                        final seed =
                            (_cardReplaySeeds[t] ?? 0) + _globalReplaySeed;

                        return Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(22),
                            onTap: () async {
                              HapticFeedback.selectionClick();
                              await AttendanceIncreasePrefs.setTransition(t);
                              if (mounted) {
                                _replaySingle(t);
                              }
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              padding: const EdgeInsets.fromLTRB(
                                18,
                                14,
                                14,
                                16,
                              ),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? cs.primaryContainer.withValues(
                                        alpha: 0.24,
                                      )
                                    : cs.surfaceContainer,
                                borderRadius: BorderRadius.circular(22),
                                border: Border.all(
                                  color: isSelected
                                      ? cs.primary
                                      : cs.outlineVariant.withValues(
                                          alpha: 0.25,
                                        ),
                                  width: isSelected ? 2 : 0.8,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    '${index + 1} · ${t.title}',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: GoogleFonts.inter(
                                                      fontSize: 14,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: isSelected
                                                          ? cs.primary
                                                          : cs.onSurface,
                                                    ),
                                                  ),
                                                ),
                                                if (isSelected) ...[
                                                  const SizedBox(width: 8),
                                                  Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 8,
                                                          vertical: 2,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: cs.primaryContainer,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            99,
                                                          ),
                                                    ),
                                                    child: Text(
                                                      'Selected',
                                                      style: GoogleFonts.inter(
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: cs
                                                            .onPrimaryContainer,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              t.description,
                                              style: GoogleFonts.inter(
                                                fontSize: 12,
                                                color: cs.onSurfaceVariant,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Replay ${t.shortLabel}',
                                        onPressed: () => _replaySingle(t),
                                        icon: const Icon(
                                          Icons.refresh_rounded,
                                          size: 19,
                                        ),
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 12,
                                    ),
                                    decoration: BoxDecoration(
                                      color: cs.surfaceContainerLowest,
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                '${_fromPercentage.toStringAsFixed(1)}%  →  ${_targetPercentage.toStringAsFixed(1)}%',
                                                style: GoogleFonts.inter(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w500,
                                                  color: cs.onSurfaceVariant,
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    Icons.north_east_rounded,
                                                    size: 13,
                                                    color: emerald,
                                                  ),
                                                  const SizedBox(width: 3),
                                                  Flexible(
                                                    child: Text(
                                                      '+${_selectedDelta.toStringAsFixed(1)}% today',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: GoogleFonts.inter(
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: emerald,
                                                        fontFeatures: const [
                                                          FontFeature.tabularFigures(),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        AnimatedAttendancePercentage(
                                          value: _targetPercentage,
                                          previousValue: _fromPercentage,
                                          replaySeed: seed,
                                          transitionOverride: t,
                                          increaseHighlightColor: emerald,
                                          style: GoogleFonts.inter(
                                            fontSize: 34,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: -1.1,
                                            height: 1.0,
                                            color: cs.onSurface,
                                          ),
                                        ),
                                      ],
                                    ),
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
              );
            },
          ),
        ),
      ),
    ),
    );
  }
}

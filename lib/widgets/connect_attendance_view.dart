import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import 'app_motion.dart';

/// Minimal, accent-driven portal sign-in view aligned with UTOPIA's Interceptor aesthetic.
class ConnectAttendanceView extends StatefulWidget {
  const ConnectAttendanceView({
    super.key,
    required this.rollController,
    required this.passwordController,
    required this.selectedCollege,
    required this.onCollegeChanged,
    required this.onSubmit,
    this.isLoading = false,
    this.isClassicUi = false,
    this.enableAmbientAnimations = true,
  });

  final TextEditingController rollController;
  final TextEditingController passwordController;
  final String selectedCollege;
  final ValueChanged<String> onCollegeChanged;
  final VoidCallback onSubmit;
  final bool isLoading;
  final bool isClassicUi;
  final bool enableAmbientAnimations;

  @override
  State<ConnectAttendanceView> createState() => _ConnectAttendanceViewState();
}

class _ConnectAttendanceViewState extends State<ConnectAttendanceView>
    with TickerProviderStateMixin {
  late final AnimationController _entranceController;
  late final AnimationController _dotBreathController;
  late final AnimationController _rollShakeController;
  late final AnimationController _passwordShakeController;

  late final Animation<Offset> _titleSlide;
  late final Animation<double> _titleFade;
  late final Animation<Offset> _subtitleSlide;
  late final Animation<double> _subtitleFade;
  late final Animation<Offset> _formSlide;
  late final Animation<double> _formFade;
  late final Animation<double> _footerFade;

  final FocusNode _rollFocusNode = FocusNode();
  final FocusNode _passwordFocusNode = FocusNode();

  bool _obscurePassword = true;
  bool _hasRoll = false;
  bool _hasPassword = false;

  bool get _isAus => widget.selectedCollege == 'aus';
  bool get _isReady => _hasRoll && _hasPassword;

  @override
  void initState() {
    super.initState();
    _hasRoll = widget.rollController.text.trim().isNotEmpty;
    _hasPassword = widget.passwordController.text.isNotEmpty;

    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 620),
    );
    _dotBreathController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    );
    _rollShakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    );
    _passwordShakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    );

    _titleSlide = Tween<Offset>(
      begin: const Offset(0, 0.75),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: const Interval(0.0, 0.55, curve: M3Motion.emphasizedDecelerate),
      ),
    );
    _titleFade = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.0, 0.42, curve: Curves.easeOut),
    );

    _subtitleSlide = Tween<Offset>(
      begin: const Offset(0, 0.4),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: const Interval(0.10, 0.64, curve: M3Motion.emphasizedDecelerate),
      ),
    );
    _subtitleFade = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.10, 0.52, curve: Curves.easeOut),
    );

    _formSlide = Tween<Offset>(
      begin: const Offset(0, 0.14),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: const Interval(0.20, 0.88, curve: M3Motion.emphasizedDecelerate),
      ),
    );
    _formFade = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.20, 0.72, curve: Curves.easeOut),
    );

    _footerFade = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.45, 1.0, curve: Curves.easeOut),
    );

    widget.rollController.addListener(_onTextChanged);
    widget.passwordController.addListener(_onTextChanged);
    _rollFocusNode.addListener(_onFocusChanged);
    _passwordFocusNode.addListener(_onFocusChanged);

    _entranceController.forward();
    if (widget.enableAmbientAnimations) {
      _dotBreathController.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant ConnectAttendanceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rollController != widget.rollController) {
      oldWidget.rollController.removeListener(_onTextChanged);
      widget.rollController.addListener(_onTextChanged);
    }
    if (oldWidget.passwordController != widget.passwordController) {
      oldWidget.passwordController.removeListener(_onTextChanged);
      widget.passwordController.addListener(_onTextChanged);
    }
    if (oldWidget.enableAmbientAnimations != widget.enableAmbientAnimations) {
      if (widget.enableAmbientAnimations) {
        _dotBreathController.repeat(reverse: true);
      } else {
        _dotBreathController.stop();
        _dotBreathController.value = 0.0;
      }
    }
  }

  @override
  void dispose() {
    widget.rollController.removeListener(_onTextChanged);
    widget.passwordController.removeListener(_onTextChanged);
    _rollFocusNode.removeListener(_onFocusChanged);
    _passwordFocusNode.removeListener(_onFocusChanged);
    _rollFocusNode.dispose();
    _passwordFocusNode.dispose();
    _entranceController.dispose();
    _dotBreathController.dispose();
    _rollShakeController.dispose();
    _passwordShakeController.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    final nextHasRoll = widget.rollController.text.trim().isNotEmpty;
    final nextHasPassword = widget.passwordController.text.isNotEmpty;
    if (nextHasRoll != _hasRoll || nextHasPassword != _hasPassword) {
      setState(() {
        _hasRoll = nextHasRoll;
        _hasPassword = nextHasPassword;
      });
    }
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  void _handleSubmit() {
    if (widget.isLoading) return;
    final rollEmpty = widget.rollController.text.trim().isEmpty;
    final passwordEmpty = widget.passwordController.text.isEmpty;

    if (rollEmpty || passwordEmpty) {
      HapticFeedback.mediumImpact();
      if (rollEmpty) _rollShakeController.forward(from: 0);
      if (passwordEmpty) _passwordShakeController.forward(from: 0);
      if (rollEmpty) {
        _rollFocusNode.requestFocus();
      } else {
        _passwordFocusNode.requestFocus();
      }
    } else {
      HapticFeedback.lightImpact();
      TextInput.finishAutofillContext();
      FocusScope.of(context).unfocus();
    }
    widget.onSubmit();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isDesktop = screenWidth >= 840;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxHeight < 560;
        final horizontalPad = isDesktop ? 32.0 : 28.0;
        final verticalPad = isCompact ? 16.0 : 28.0;

        return SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.symmetric(
            horizontal: horizontalPad,
            vertical: verticalPad,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (constraints.maxHeight - verticalPad * 2).clamp(
                0.0,
                double.infinity,
              ),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── Editorial Header (utopia. style) ──
                    ClipRect(
                      child: SlideTransition(
                        position: _titleSlide,
                        child: FadeTransition(
                          opacity: _titleFade,
                          child: AnimatedBuilder(
                            animation: _dotBreathController,
                            builder: (context, _) {
                              final breath = widget.enableAmbientAnimations
                                  ? 0.55 +
                                      0.45 *
                                          math.sin(
                                            _dotBreathController.value *
                                                math.pi,
                                          )
                                  : 1.0;
                              return Text.rich(
                                TextSpan(
                                  text: 'Connect Attendance',
                                  style: GoogleFonts.inter(
                                    fontSize: isCompact ? 28 : 32,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -1.1,
                                    height: 1.1,
                                    color: cs.onSurface,
                                  ),
                                  children: [
                                    TextSpan(
                                      text: '.',
                                      style: TextStyle(
                                        color: cs.primary.withValues(
                                          alpha: breath,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SlideTransition(
                      position: _subtitleSlide,
                      child: FadeTransition(
                        opacity: _subtitleFade,
                        child: Text(
                          'Sign in with your campus portal • stays on device',
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            fontWeight: FontWeight.w400,
                            letterSpacing: -0.1,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),

                    SizedBox(height: isCompact ? 24 : 32),

                    // ── Form Controls (no outer card clutter) ──
                    SlideTransition(
                      position: _formSlide,
                      child: FadeTransition(
                        opacity: _formFade,
                        child: AutofillGroup(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _MinimalCampusSwitch(
                                selectedCollege: widget.selectedCollege,
                                onSelect: (college) {
                                  if (college != widget.selectedCollege) {
                                    HapticFeedback.selectionClick();
                                    widget.onCollegeChanged(college);
                                  }
                                },
                              ),
                              const SizedBox(height: 14),

                              _ShakeBox(
                                controller: _rollShakeController,
                                child: _MinimalInputField(
                                  controller: widget.rollController,
                                  focusNode: _rollFocusNode,
                                  hintText: _isAus
                                      ? 'Roll number (e.g. 25B11XX000)'
                                      : 'Roll number (e.g. 24P31A0500)',
                                  prefixIcon: Icons.badge_outlined,
                                  textCapitalization:
                                      TextCapitalization.characters,
                                  textInputAction: TextInputAction.next,
                                  autofillHints: const [AutofillHints.username],
                                  inputFormatters: [
                                    FilteringTextInputFormatter.deny(
                                      RegExp(r'\s'),
                                    ),
                                  ],
                                  onSubmitted: (_) =>
                                      _passwordFocusNode.requestFocus(),
                                  suffix: _hasRoll
                                      ? IconButton(
                                          tooltip: 'Clear roll number',
                                          onPressed: () {
                                            HapticFeedback.selectionClick();
                                            widget.rollController.clear();
                                          },
                                          icon: Icon(
                                            Icons.close_rounded,
                                            size: 18,
                                            color: cs.onSurfaceVariant,
                                          ),
                                        )
                                      : null,
                                ),
                              ),
                              const SizedBox(height: 10),

                              _ShakeBox(
                                controller: _passwordShakeController,
                                child: _MinimalInputField(
                                  controller: widget.passwordController,
                                  focusNode: _passwordFocusNode,
                                  hintText: 'Portal password',
                                  prefixIcon: Icons.lock_outline_rounded,
                                  obscureText: _obscurePassword,
                                  textInputAction: TextInputAction.done,
                                  autofillHints: const [AutofillHints.password],
                                  onSubmitted: (_) => _handleSubmit(),
                                  suffix: IconButton(
                                    tooltip: _obscurePassword
                                        ? 'Show password'
                                        : 'Hide password',
                                    onPressed: () {
                                      HapticFeedback.selectionClick();
                                      setState(
                                        () => _obscurePassword =
                                            !_obscurePassword,
                                      );
                                    },
                                    icon: AnimatedSwitcher(
                                      duration: const Duration(
                                        milliseconds: 160,
                                      ),
                                      transitionBuilder: (child, anim) =>
                                          ScaleTransition(
                                            scale: anim,
                                            child: FadeTransition(
                                              opacity: anim,
                                              child: child,
                                            ),
                                          ),
                                      child: Icon(
                                        _obscurePassword
                                            ? Icons.visibility_outlined
                                            : Icons.visibility_off_outlined,
                                        key: ValueKey(_obscurePassword),
                                        size: 19,
                                        color: _passwordFocusNode.hasFocus
                                            ? cs.primary
                                            : cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 18),

                              _ConnectActionButton(
                                isReady: _isReady,
                                isLoading: widget.isLoading,
                                campusLabel: _isAus ? 'AUS' : 'ACET',
                                onTap: _handleSubmit,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 22),

                    // ── Quiet Footer ──
                    FadeTransition(
                      opacity: _footerFade,
                      child: Center(
                        child: Text(
                          'Encrypted locally • Direct portal sync',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: cs.outline,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MinimalCampusSwitch extends StatelessWidget {
  const _MinimalCampusSwitch({
    required this.selectedCollege,
    required this.onSelect,
  });

  final String selectedCollege;
  final ValueChanged<String> onSelect;

  bool get _isAus => selectedCollege == 'aus';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final thumbWidth = constraints.maxWidth / 2;
          return Stack(
            children: [
              AnimatedAlign(
                duration: const Duration(milliseconds: 280),
                curve: M3Motion.expressiveCurve,
                alignment: _isAus
                    ? Alignment.centerLeft
                    : Alignment.centerRight,
                child: Container(
                  width: thumbWidth,
                  height: double.infinity,
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: cs.primary.withValues(alpha: 0.45),
                      width: 1.0,
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: _CampusTab(
                      label: 'AUS',
                      selected: _isAus,
                      onTap: () => onSelect('aus'),
                    ),
                  ),
                  Expanded(
                    child: _CampusTab(
                      label: 'ACET',
                      selected: !_isAus,
                      onTap: () => onSelect('acet'),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CampusTab extends StatelessWidget {
  const _CampusTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              child: selected
                  ? Padding(
                      padding: const EdgeInsets.only(right: 7),
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: cs.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 180),
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? cs.onSurface : cs.onSurfaceVariant,
              ),
              child: Text(label),
            ),
          ],
        ),
      ),
    );
  }
}

class _MinimalInputField extends StatelessWidget {
  const _MinimalInputField({
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.prefixIcon,
    this.obscureText = false,
    this.textCapitalization = TextCapitalization.none,
    this.textInputAction,
    this.autofillHints,
    this.inputFormatters,
    this.onSubmitted,
    this.suffix,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final IconData prefixIcon;
  final bool obscureText;
  final TextCapitalization textCapitalization;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onSubmitted;
  final Widget? suffix;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final focused = focusNode.hasFocus;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: M3Motion.emphasizedDecelerate,
      decoration: BoxDecoration(
        color: focused
            ? Color.alphaBlend(
                cs.primary.withValues(alpha: 0.05),
                cs.surfaceContainer,
              )
            : cs.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: focused ? cs.primary : Colors.transparent,
          width: 1.5,
        ),
      ),
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        obscureText: obscureText,
        textCapitalization: textCapitalization,
        textInputAction: textInputAction,
        autofillHints: autofillHints,
        inputFormatters: inputFormatters,
        onSubmitted: onSubmitted,
        enableInteractiveSelection: true,
        enableSuggestions: !obscureText,
        autocorrect: false,
        scrollPadding: const EdgeInsets.only(bottom: 120),
        cursorColor: cs.primary,
        style: GoogleFonts.inter(
          color: cs.onSurface,
          fontSize: 15,
          fontWeight: FontWeight.w500,
          letterSpacing: obscureText ? 0.9 : -0.1,
        ),
        decoration: InputDecoration(
          hintText: hintText,
          hintStyle: GoogleFonts.inter(
            color: cs.onSurfaceVariant.withValues(alpha: 0.72),
            fontSize: 14.5,
            fontWeight: FontWeight.w400,
          ),
          prefixIcon: Icon(
            prefixIcon,
            size: 19,
            color: focused ? cs.primary : cs.onSurfaceVariant,
          ),
          suffixIcon: suffix,
          filled: false,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 16,
          ),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
        ),
      ),
    );
  }
}

class _ConnectActionButton extends StatelessWidget {
  const _ConnectActionButton({
    required this.isReady,
    required this.isLoading,
    required this.campusLabel,
    required this.onTap,
  });

  final bool isReady;
  final bool isLoading;
  final String campusLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = isReady ? cs.primary : cs.surfaceContainerHigh;
    final fg = isReady ? cs.onPrimary : cs.onSurfaceVariant;

    return Semantics(
      button: true,
      enabled: !isLoading,
      label: 'Connect $campusLabel',
      child: M3Pressable(
        onTap: isLoading ? null : onTap,
        scaleFactor: 0.975,
        enableHaptics: false,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 240),
          curve: M3Motion.emphasizedDecelerate,
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 200),
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.2,
                  color: fg,
                ),
                child: Text(isReady ? 'Connect $campusLabel' : 'Connect'),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: M3Motion.emphasizedDecelerate,
                child: isReady
                    ? Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Icon(
                          Icons.arrow_forward_rounded,
                          size: 18,
                          color: fg,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShakeBox extends StatelessWidget {
  const _ShakeBox({
    required this.controller,
    required this.child,
  });

  final AnimationController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) {
        final t = controller.value;
        final dx = (t == 0 || t == 1)
            ? 0.0
            : math.sin(t * math.pi * 4) * (1.0 - t) * 6.0;
        return Transform.translate(
          offset: Offset(dx, 0),
          child: child,
        );
      },
      child: child,
    );
  }
}

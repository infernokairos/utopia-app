import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../services/platform_support.dart';
import '../services/quick_auth_service.dart';
import '../widgets/app_motion.dart';
import '../widgets/m3_expressive_shape_loader.dart';

typedef GoogleSignInHandler = Future<void> Function();
typedef AdminSignInHandler = Future<void> Function(String email, String password);
typedef QuickSignInHandler = Future<void> Function(String username, String password);
typedef QuickJoinHandler = Future<void> Function(
  String username,
  String password,
  String? displayName,
);

/// Minimal, animated M3 sign-in screen aligned with UTOPIA's Interceptor aesthetic.
class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    this.onGoogleSignInOverride,
    this.onAdminSignInOverride,
    this.onQuickSignInOverride,
    this.onQuickJoinOverride,
    this.supportsGoogleSignInOverride,
    this.enableAmbientAnimations = true,
  });

  /// Optional test override for the Google sign-in action.
  final GoogleSignInHandler? onGoogleSignInOverride;

  /// Optional test override for the hidden admin email/password sign-in flow.
  final AdminSignInHandler? onAdminSignInOverride;

  /// Optional test override for username/password Quick Login.
  final QuickSignInHandler? onQuickSignInOverride;

  /// Optional test override for Quick Login account creation.
  final QuickJoinHandler? onQuickJoinOverride;

  /// Optional test override for [PlatformSupport.supportsGoogleSignIn].
  final bool? supportsGoogleSignInOverride;

  /// Allows widget tests using `pumpAndSettle` to disable continuous loops.
  final bool enableAmbientAnimations;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> with TickerProviderStateMixin {
  static const String _googleServerClientId =
      '402670858978-94eqn0qvvrtv59ijne3hn1g5flr4ahve.apps.googleusercontent.com';

  late final AnimationController _entranceController;
  late final AnimationController _dotBreathController;

  late final Animation<double> _iconOpacity;
  late final Animation<double> _iconScale;
  late final Animation<Offset> _wordmarkSlide;
  late final Animation<double> _wordmarkOpacity;
  late final Animation<Offset> _subtitleSlide;
  late final Animation<double> _subtitleOpacity;
  late final Animation<Offset> _ctaSlide;
  late final Animation<double> _ctaOpacity;
  late final Animation<double> _footerOpacity;

  bool _loading = false;
  String? _error;
  int _logoTapCount = 0;
  DateTime? _lastLogoTap;

  bool get _supportsGoogleSignIn =>
      widget.supportsGoogleSignInOverride ?? PlatformSupport.supportsGoogleSignIn;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 760),
    );

    _dotBreathController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    );

    _iconOpacity = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.0, 0.45, curve: Curves.easeOut),
    );
    _iconScale = Tween<double>(begin: 0.88, end: 1.0).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: const Interval(0.0, 0.55, curve: M3Motion.expressiveCurve),
      ),
    );

    _wordmarkSlide = Tween<Offset>(
      begin: const Offset(0, 0.85),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: const Interval(0.12, 0.62, curve: M3Motion.emphasizedDecelerate),
      ),
    );
    _wordmarkOpacity = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.12, 0.48, curve: Curves.easeOut),
    );

    _subtitleSlide = Tween<Offset>(
      begin: const Offset(0, 0.45),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: const Interval(0.24, 0.72, curve: M3Motion.emphasizedDecelerate),
      ),
    );
    _subtitleOpacity = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.24, 0.62, curve: Curves.easeOut),
    );

    _ctaSlide = Tween<Offset>(
      begin: const Offset(0, 0.24),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _entranceController,
        curve: const Interval(0.36, 0.90, curve: M3Motion.emphasizedDecelerate),
      ),
    );
    _ctaOpacity = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.36, 0.82, curve: Curves.easeOut),
    );

    _footerOpacity = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.55, 1.0, curve: Curves.easeOut),
    );

    _entranceController.forward();
    if (widget.enableAmbientAnimations) {
      _dotBreathController.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _entranceController.dispose();
    _dotBreathController.dispose();
    super.dispose();
  }

  void _handleBrandTap() {
    HapticFeedback.selectionClick();
    final now = DateTime.now();
    if (_lastLogoTap == null ||
        now.difference(_lastLogoTap!) < const Duration(seconds: 2)) {
      _logoTapCount++;
    } else {
      _logoTapCount = 1;
    }
    _lastLogoTap = now;

    if (_logoTapCount >= 5) {
      _logoTapCount = 0;
      _showAdminLoginSheet();
    }
  }

  Future<void> _signIn() async {
    if (!_supportsGoogleSignIn) {
      setState(() {
        _error =
            'Google sign-in is not available on Windows in this build. Add a desktop auth flow before shipping the Windows app.';
      });
      return;
    }

    HapticFeedback.lightImpact();
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      if (widget.onGoogleSignInOverride != null) {
        await widget.onGoogleSignInOverride!();
        if (mounted) {
          setState(() => _loading = false);
        }
        return;
      }

      if (kIsWeb) {
        final googleProvider = GoogleAuthProvider();
        final credential = await FirebaseAuth.instance.signInWithPopup(
          googleProvider,
        );
        await _syncSignedInUser(credential.user);
        return;
      }

      await GoogleSignIn.instance.initialize(
        clientId: null,
        serverClientId: _googleServerClientId,
      );
      final user = await GoogleSignIn.instance.authenticate();
      final auth = user.authentication;
      final cred = GoogleAuthProvider.credential(idToken: auth.idToken);
      final credential = await FirebaseAuth.instance.signInWithCredential(cred);
      await _syncSignedInUser(credential.user);
    } on GoogleSignInException catch (e) {
      if (!mounted) return;
      if (e.code == GoogleSignInExceptionCode.canceled ||
          e.code == GoogleSignInExceptionCode.interrupted) {
        setState(() => _loading = false);
        return;
      }
      setState(() {
        _error = e.description?.trim().isNotEmpty == true
            ? e.description!.trim()
            : 'Google sign-in failed (${e.code.name}). Please try again.';
        _loading = false;
      });
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      if (e.code == 'popup-closed-by-user' ||
          e.code == 'cancelled-popup-request') {
        setState(() => _loading = false);
        return;
      }
      setState(() {
        _error = e.message?.trim().isNotEmpty == true
            ? e.message!.trim()
            : 'Sign-in failed (${e.code}). Please try again.';
        _loading = false;
      });
    } catch (e) {
      debugPrint('Sign-in error: $e');
      if (!mounted) return;
      setState(() {
        _error = 'Sign-in error: $e';
        _loading = false;
      });
    }
  }

  Future<void> _syncSignedInUser(User? user) async {
    if (user == null) return;
    // Always write the real Firebase Auth creation time as createdAt.
    // This self-corrects anyone who previously got a wrong value written.
    final trueJoinDate = user.metadata.creationTime;
    await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
      'displayName': user.displayName ?? '',
      'email': user.email ?? '',
      'photoUrl': user.photoURL,
      'lastSeen': FieldValue.serverTimestamp(),
      if (trueJoinDate != null) 'createdAt': Timestamp.fromDate(trueJoinDate),
    }, SetOptions(merge: true));
    unawaited(QuickAuthService.instance.ensureCredentialsForCurrentUser());
  }

  void _showQuickLoginSheet() {
    HapticFeedback.lightImpact();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _QuickLoginSheet(
        onQuickSignIn: widget.onQuickSignInOverride ??
            (username, password) async {
              await QuickAuthService.instance.signInWithQuickCredentials(
                username: username,
                password: password,
              );
            },
        onQuickJoin: widget.onQuickJoinOverride ??
            (username, password, displayName) async {
              await QuickAuthService.instance.joinWithQuickCredentials(
                username: username,
                password: password,
                displayName: displayName,
              );
            },
        enableLiveAvailabilityCheck:
            widget.onQuickJoinOverride == null && widget.onQuickSignInOverride == null,
      ),
    );
  }

  void _showAdminLoginSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AdminLoginSheet(
        onAdminSignIn: widget.onAdminSignInOverride ?? _defaultAdminSignIn,
      ),
    );
  }

  Future<void> _defaultAdminSignIn(String email, String password) async {
    final credential = await FirebaseAuth.instance.signInWithEmailAndPassword(
      email: email,
      password: password,
    );
    await FirebaseFirestore.instance
        .collection('users')
        .doc(credential.user?.uid)
        .set({
      'displayName': credential.user?.displayName ?? email.split('@').first,
      'email': credential.user?.email ?? email,
      'photoUrl': credential.user?.photoURL,
      'lastSeen': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isCompact = constraints.maxHeight < 640;
            final topSpacer = isCompact
                ? 28.0
                : (constraints.maxHeight * 0.16).clamp(48.0, 128.0);

            return SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight,
                  minWidth: constraints.maxWidth,
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 32,
                    vertical: isCompact ? 20 : 28,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // ── Brand Header ──
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: SizedBox(
                          width: double.infinity,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(height: topSpacer),
                              FadeTransition(
                                opacity: _iconOpacity,
                                child: ScaleTransition(
                                  scale: _iconScale,
                                  child: M3Pressable(
                                    onTap: _handleBrandTap,
                                    scaleFactor: 0.92,
                                    enableHaptics: false,
                                    child: Container(
                                      width: 48,
                                      height: 48,
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(14),
                                        color: const Color(0xFF141218),
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: Image.asset(
                                        'assets/icon_cropped.png',
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 22),

                              // Masked baseline typography reveal
                              GestureDetector(
                                onTap: _handleBrandTap,
                                behavior: HitTestBehavior.opaque,
                                child: ClipRect(
                                  child: SlideTransition(
                                    position: _wordmarkSlide,
                                    child: FadeTransition(
                                      opacity: _wordmarkOpacity,
                                      child: AnimatedBuilder(
                                        animation: _dotBreathController,
                                        builder: (context, _) {
                                          final breath = widget
                                                  .enableAmbientAnimations
                                              ? 0.55 +
                                                  0.45 *
                                                      math.sin(
                                                        _dotBreathController
                                                                .value *
                                                            math.pi,
                                                      )
                                              : 1.0;
                                          return FittedBox(
                                            fit: BoxFit.scaleDown,
                                            alignment: Alignment.centerLeft,
                                            child: Text.rich(
                                              TextSpan(
                                                text: 'utopia',
                                                style: GoogleFonts.inter(
                                                  fontSize: isCompact ? 42 : 48,
                                                  fontWeight: FontWeight.w700,
                                                  letterSpacing: -1.9,
                                                  height: 1.05,
                                                  color: cs.onSurface,
                                                ),
                                                children: [
                                                  TextSpan(
                                                    text: '.',
                                                    style: TextStyle(
                                                      color: cs.primary
                                                          .withValues(
                                                            alpha: breath,
                                                          ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              maxLines: 1,
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              ),

                              const SizedBox(height: 8),

                              SlideTransition(
                                position: _subtitleSlide,
                                child: FadeTransition(
                                  opacity: _subtitleOpacity,
                                  child: Text(
                                    'The student companion',
                                    style: GoogleFonts.inter(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w400,
                                      letterSpacing: -0.1,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      // ── Sign-in Action & Footer ──
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Padding(
                          padding: EdgeInsets.only(top: isCompact ? 28 : 40),
                          child: SizedBox(
                            width: double.infinity,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                AnimatedSize(
                                  duration: const Duration(milliseconds: 240),
                                  curve: M3Motion.emphasizedDecelerate,
                                  alignment: Alignment.topCenter,
                                  child: _error == null
                                      ? const SizedBox.shrink()
                                      : Padding(
                                          padding:
                                              const EdgeInsets.only(bottom: 14),
                                          child: _ErrorBanner(
                                            message: _error!,
                                            colorScheme: cs,
                                            onDismiss: () {
                                              setState(() => _error = null);
                                            },
                                          )
                                              .animate(key: ValueKey(_error))
                                              .fadeIn(duration: 200.ms)
                                              .shakeX(
                                                hz: 3.0,
                                                amount: 3.5,
                                                duration: 300.ms,
                                              ),
                                        ),
                                ),

                                if (!_supportsGoogleSignIn) ...[
                                  Container(
                                    margin: const EdgeInsets.only(bottom: 12),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 11,
                                    ),
                                    decoration: BoxDecoration(
                                      color: cs.surfaceContainer,
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Text(
                                      'Google sign-in is available on Android, iOS, and Web.',
                                      style: GoogleFonts.inter(
                                        fontSize: 12.5,
                                        color: cs.onSurfaceVariant,
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                ],

                                SlideTransition(
                                  position: _ctaSlide,
                                  child: FadeTransition(
                                    opacity: _ctaOpacity,
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        _GoogleSignInButton(
                                          loading: _loading,
                                          enabled: _supportsGoogleSignIn,
                                          colorScheme: cs,
                                          onTap: _signIn,
                                        ),
                                        const SizedBox(height: 10),
                                        _QuickLoginButton(
                                          disabled: _loading,
                                          colorScheme: cs,
                                          onTap: _showQuickLoginSheet,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),

                                const SizedBox(height: 22),

                                FadeTransition(
                                  opacity: _footerOpacity,
                                  child: Center(
                                    child: Text(
                                      'INFERNO',
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w500,
                                        letterSpacing: 3.2,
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
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _GoogleSignInButton extends StatelessWidget {
  const _GoogleSignInButton({
    required this.loading,
    required this.enabled,
    required this.colorScheme,
    required this.onTap,
  });

  final bool loading;
  final bool enabled;
  final ColorScheme colorScheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bgColor = !enabled
        ? colorScheme.surfaceContainerHigh
        : (loading ? colorScheme.surfaceContainer : colorScheme.onSurface);
    final fgColor = !enabled
        ? colorScheme.onSurfaceVariant
        : (loading ? colorScheme.onSurface : colorScheme.surfaceContainerLowest);

    return Semantics(
      button: true,
      enabled: enabled && !loading,
      label: loading
          ? 'Signing in'
          : (enabled ? 'Continue with Google' : 'Google sign-in unavailable'),
      child: M3Pressable(
        onTap: (!enabled || loading) ? null : onTap,
        scaleFactor: 0.975,
        enableHaptics: false,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 240),
          curve: M3Motion.emphasizedDecelerate,
          width: double.infinity,
          height: 54,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(16),
          ),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            switchInCurve: M3Motion.emphasizedDecelerate,
            switchOutCurve: M3Motion.emphasizedAccelerate,
            child: loading
                ? Row(
                    key: const ValueKey<String>('loading'),
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      M3ExpressiveShapeLoader(
                        size: 18,
                        showContainer: false,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          'Signing in...',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.2,
                            color: fgColor,
                          ),
                        ),
                      ),
                    ],
                  )
                : Row(
                    key: const ValueKey<String>('idle'),
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Opacity(
                        opacity: enabled ? 1.0 : 0.45,
                        child: const _GoogleIcon(),
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          enabled
                              ? 'Continue with Google'
                              : 'Google sign-in unavailable',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.2,
                            color: enabled
                                ? fgColor
                                : fgColor.withValues(alpha: 0.65),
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

class _QuickLoginButton extends StatelessWidget {
  const _QuickLoginButton({
    required this.disabled,
    required this.colorScheme,
    required this.onTap,
  });

  final bool disabled;
  final ColorScheme colorScheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: !disabled,
      label: 'Quick Login',
      child: M3Pressable(
        onTap: disabled ? null : onTap,
        scaleFactor: 0.975,
        enableHaptics: false,
        child: Container(
          width: double.infinity,
          height: 50,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.key_rounded,
                size: 19,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  'Quick Login',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                    color: colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickLoginSheet extends StatefulWidget {
  const _QuickLoginSheet({
    required this.onQuickSignIn,
    required this.onQuickJoin,
    required this.enableLiveAvailabilityCheck,
  });

  final QuickSignInHandler onQuickSignIn;
  final QuickJoinHandler onQuickJoin;
  final bool enableLiveAvailabilityCheck;

  @override
  State<_QuickLoginSheet> createState() => _QuickLoginSheetState();
}

class _QuickLoginSheetState extends State<_QuickLoginSheet> {
  final _nameController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _passwordFocusNode = FocusNode();

  bool _isJoinMode = false;
  bool _loading = false;
  bool _obscurePassword = true;
  String? _error;

  Timer? _checkDebounce;
  bool _checkingUsername = false;
  bool? _usernameAvailable;
  String? _usernameHint;

  @override
  void initState() {
    super.initState();
    _usernameController.addListener(_onUsernameChanged);
  }

  @override
  void dispose() {
    _checkDebounce?.cancel();
    _usernameController.removeListener(_onUsernameChanged);
    _nameController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _passwordFocusNode.dispose();
    super.dispose();
  }

  void _onUsernameChanged() {
    if (!_isJoinMode || !widget.enableLiveAvailabilityCheck) {
      if (_usernameAvailable != null || _usernameHint != null) {
        setState(() {
          _checkingUsername = false;
          _usernameAvailable = null;
          _usernameHint = null;
        });
      }
      return;
    }

    _checkDebounce?.cancel();
    final raw = _usernameController.text;
    final normalized = QuickAuthService.normalizeUsername(raw);
    if (normalized.isEmpty) {
      setState(() {
        _checkingUsername = false;
        _usernameAvailable = null;
        _usernameHint = null;
      });
      return;
    }

    final formatErr = QuickAuthService.validateUsername(normalized);
    if (formatErr != null) {
      setState(() {
        _checkingUsername = false;
        _usernameAvailable = false;
        _usernameHint = formatErr;
      });
      return;
    }

    setState(() {
      _checkingUsername = true;
      _usernameAvailable = null;
      _usernameHint = 'Checking availability...';
    });

    _checkDebounce = Timer(const Duration(milliseconds: 350), () async {
      final res = await QuickAuthService.instance.checkUsernameAvailability(
        normalized,
      );
      if (!mounted) return;
      if (QuickAuthService.normalizeUsername(_usernameController.text) != normalized) {
        return;
      }
      setState(() {
        _checkingUsername = false;
        _usernameAvailable = res.available;
        _usernameHint = res.available
            ? '@$normalized is available'
            : (res.error ?? 'Username is already taken.');
      });
    });
  }

  Future<void> _submit() async {
    final username = QuickAuthService.normalizeUsername(_usernameController.text);
    final password = _passwordController.text;
    final displayName = _nameController.text.trim();

    final usernameErr = QuickAuthService.validateUsername(username);
    if (usernameErr != null) {
      HapticFeedback.lightImpact();
      setState(() => _error = usernameErr);
      return;
    }

    final passErr = QuickAuthService.validatePassword(password);
    if (passErr != null) {
      HapticFeedback.lightImpact();
      setState(() => _error = passErr);
      return;
    }

    if (_isJoinMode) {
      final confirmed = await _confirmTempQuickAccount();
      if (!confirmed || !mounted) return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      if (_isJoinMode) {
        await widget.onQuickJoin(
          username,
          password,
          displayName.isEmpty ? null : displayName,
        );
      } else {
        await widget.onQuickSignIn(username, password);
      }
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (!mounted) return;
      final clean = e is QuickAuthException
          ? e.message
          : e.toString().replaceFirst('Exception: ', '').trim();
      setState(() {
        _loading = false;
        _error = clean.isEmpty ? 'Authentication failed. Please try again.' : clean;
      });
    }
  }

  Future<bool> _confirmTempQuickAccount() async {
    final cs = Theme.of(context).colorScheme;
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cs.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Row(
          children: [
            Icon(Icons.timer_outlined, color: cs.error, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Temporary 24-hour account',
                style: GoogleFonts.inter(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          'New Quick Login accounts expire and are permanently deleted after 24 hours (including all saved data).\n\nLink a Google account inside Settings anytime before 24 hours to keep your account permanently.',
          style: GoogleFonts.inter(
            fontSize: 13.5,
            height: 1.45,
            color: cs.onSurfaceVariant,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              'Cancel',
              style: GoogleFonts.inter(fontWeight: FontWeight.w600),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: cs.primary,
              foregroundColor: cs.onPrimary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(
              'Create 24h account',
              style: GoogleFonts.inter(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    return res == true;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Container(
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: cs.outlineVariant.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _isJoinMode ? 'Join with username' : 'Quick login',
                                style: GoogleFonts.inter(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.4,
                                  color: cs.onSurface,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _isJoinMode
                                    ? 'Temporary 24-hour account · Deleted after 24h'
                                    : 'Sign in quickly from any browser',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  color: _isJoinMode ? cs.error : cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          onPressed: _loading
                              ? null
                              : () => Navigator.of(context).pop(),
                          icon: Icon(
                            Icons.close_rounded,
                            size: 20,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Segmented Login / Join Switch
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _ModeTab(
                              label: 'Login',
                              selected: !_isJoinMode,
                              onTap: _loading
                                  ? null
                                  : () {
                                      setState(() {
                                        _isJoinMode = false;
                                        _error = null;
                                        _usernameHint = null;
                                        _usernameAvailable = null;
                                      });
                                    },
                            ),
                          ),
                          Expanded(
                            child: _ModeTab(
                              label: 'Join',
                              selected: _isJoinMode,
                              onTap: _loading
                                  ? null
                                  : () {
                                      setState(() {
                                        _isJoinMode = true;
                                        _error = null;
                                      });
                                      _onUsernameChanged();
                                    },
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    if (_isJoinMode) ...[
                      TextField(
                        controller: _nameController,
                        enabled: !_loading,
                        textInputAction: TextInputAction.next,
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 14.5,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Your name (optional)',
                          filled: true,
                          fillColor: cs.surfaceContainer,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: cs.primary, width: 1.5),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],

                    TextField(
                      controller: _usernameController,
                      enabled: !_loading,
                      autocorrect: false,
                      textInputAction: TextInputAction.next,
                      onSubmitted: (_) => _passwordFocusNode.requestFocus(),
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontSize: 14.5,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Username',
                        prefixText: '@ ',
                        prefixStyle: GoogleFonts.inter(
                          color: cs.primary,
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                        ),
                        suffixIcon: _isJoinMode && _checkingUsername
                            ? const Padding(
                                padding: EdgeInsets.all(14),
                                child: SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                              )
                            : (_isJoinMode && _usernameAvailable != null
                                ? Icon(
                                    _usernameAvailable!
                                        ? Icons.check_circle_rounded
                                        : Icons.cancel_rounded,
                                    size: 19,
                                    color: _usernameAvailable!
                                        ? cs.primary
                                        : cs.error,
                                  )
                                : null),
                        filled: true,
                        fillColor: cs.surfaceContainer,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: cs.primary, width: 1.5),
                        ),
                      ),
                    ),

                    if (_isJoinMode && _usernameHint != null) ...[
                      const SizedBox(height: 6),
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Text(
                          _usernameHint!,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: _usernameAvailable == false
                                ? cs.error
                                : (_usernameAvailable == true
                                    ? cs.primary
                                    : cs.onSurfaceVariant),
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 10),
                    TextField(
                      controller: _passwordController,
                      focusNode: _passwordFocusNode,
                      enabled: !_loading,
                      obscureText: _obscurePassword,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _submit(),
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontSize: 14.5,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Password',
                        suffixIcon: IconButton(
                          tooltip: _obscurePassword
                              ? 'Show password'
                              : 'Hide password',
                          onPressed: () {
                            setState(() {
                              _obscurePassword = !_obscurePassword;
                            });
                          },
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            size: 19,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        filled: true,
                        fillColor: cs.surfaceContainer,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: cs.primary, width: 1.5),
                        ),
                      ),
                    ),

                    AnimatedSize(
                      duration: const Duration(milliseconds: 220),
                      curve: M3Motion.emphasizedDecelerate,
                      child: _error == null
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Text(
                                _error!,
                                style: GoogleFonts.inter(
                                  color: cs.error,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                    ),
                    if (_isJoinMode) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: cs.errorContainer.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: cs.error.withValues(alpha: 0.28),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 1),
                              child: Icon(
                                Icons.warning_amber_rounded,
                                size: 18,
                                color: cs.onErrorContainer,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Expires in 24 hours: New Quick Login accounts are permanently deleted after 24h. Link a Google account in Settings to keep your account.',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  height: 1.38,
                                  color: cs.onErrorContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 18),

                    FilledButton(
                      onPressed: _loading ? null : _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: cs.primary,
                        foregroundColor: cs.onPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: _loading
                          ? M3ExpressiveShapeLoader(
                              size: 18,
                              showContainer: false,
                              color: cs.onPrimary,
                            )
                          : Text(
                              _isJoinMode ? 'Join & Sign in' : 'Sign in',
                              style: GoogleFonts.inter(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                    ),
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

class _ModeTab extends StatelessWidget {
  const _ModeTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected ? cs.surfaceContainerHighest : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Center(
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 13.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? cs.onSurface : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({
    required this.message,
    required this.colorScheme,
    required this.onDismiss,
  });

  final String message;
  final ColorScheme colorScheme;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 11, 8, 11),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              Icons.error_outline_rounded,
              size: 18,
              color: colorScheme.onErrorContainer,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                height: 1.38,
                color: colorScheme.onErrorContainer,
              ),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            icon: Icon(
              Icons.close_rounded,
              size: 16,
              color: colorScheme.onErrorContainer.withValues(alpha: 0.8),
            ),
            tooltip: 'Dismiss error',
          ),
        ],
      ),
    );
  }
}

class _AdminLoginSheet extends StatefulWidget {
  const _AdminLoginSheet({required this.onAdminSignIn});

  final AdminSignInHandler onAdminSignIn;

  @override
  State<_AdminLoginSheet> createState() => _AdminLoginSheetState();
}

class _AdminLoginSheetState extends State<_AdminLoginSheet> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _passwordFocusNode = FocusNode();

  bool _loading = false;
  bool _obscurePassword = true;
  String? _error;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _passwordFocusNode.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text.trim();
    if (email.isEmpty || password.isEmpty) {
      HapticFeedback.lightImpact();
      setState(() {
        _error = 'Email and password cannot be empty.';
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      await widget.onAdminSignIn(email, password);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Login failed: ${e.toString().split(']').last.trim()}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Container(
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: cs.outlineVariant.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Admin login',
                        style: GoogleFonts.inter(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.4,
                          color: cs.onSurface,
                        ),
                      ),
                      IconButton(
                        onPressed:
                            _loading ? null : () => Navigator.of(context).pop(),
                        icon: Icon(
                          Icons.close_rounded,
                          size: 20,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _emailController,
                    enabled: !_loading,
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.next,
                    onSubmitted: (_) => _passwordFocusNode.requestFocus(),
                    style: GoogleFonts.inter(
                      color: cs.onSurface,
                      fontSize: 14.5,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Admin email',
                      filled: true,
                      fillColor: cs.surfaceContainer,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(color: cs.primary, width: 1.5),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _passwordController,
                    focusNode: _passwordFocusNode,
                    enabled: !_loading,
                    obscureText: _obscurePassword,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    style: GoogleFonts.inter(
                      color: cs.onSurface,
                      fontSize: 14.5,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Password',
                      suffixIcon: IconButton(
                        tooltip: _obscurePassword
                            ? 'Show password'
                            : 'Hide password',
                        onPressed: () {
                          setState(() {
                            _obscurePassword = !_obscurePassword;
                          });
                        },
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 19,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      filled: true,
                      fillColor: cs.surfaceContainer,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(color: cs.primary, width: 1.5),
                      ),
                    ),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: M3Motion.emphasizedDecelerate,
                    child: _error == null
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              _error!,
                              style: GoogleFonts.inter(
                                color: cs.error,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed:
                              _loading ? null : () => Navigator.of(context).pop(),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: cs.onSurface,
                            side: BorderSide(
                              color: cs.outlineVariant.withValues(alpha: 0.5),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          child: Text(
                            'Cancel',
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: _loading ? null : _submit,
                          style: FilledButton.styleFrom(
                            backgroundColor: cs.primary,
                            foregroundColor: cs.onPrimary,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          child: _loading
                              ? M3ExpressiveShapeLoader(
                                  size: 18,
                                  showContainer: false,
                                  color: cs.onPrimary,
                                )
                              : Text(
                                  'Sign in',
                                  style: GoogleFonts.inter(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GoogleIcon extends StatelessWidget {
  const _GoogleIcon();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 20,
      height: 20,
      child: CustomPaint(painter: _GoogleLogoPainter()),
    );
  }
}

class _GoogleLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;

    // Blue
    final bluePath = Path()
      ..moveTo(22.56 * s, 12.25 * s)
      ..cubicTo(22.56 * s, 11.47 * s, 22.49 * s, 10.72 * s, 22.36 * s, 10.0 * s)
      ..lineTo(12.0 * s, 10.0 * s)
      ..lineTo(12.0 * s, 14.26 * s)
      ..lineTo(17.92 * s, 14.26 * s)
      ..cubicTo(17.66 * s, 15.63 * s, 16.88 * s, 16.79 * s, 15.71 * s, 17.57 * s)
      ..lineTo(15.71 * s, 20.34 * s)
      ..lineTo(19.28 * s, 20.34 * s)
      ..cubicTo(21.36 * s, 18.42 * s, 22.56 * s, 15.6 * s, 22.56 * s, 12.25 * s)
      ..close();
    canvas.drawPath(bluePath, Paint()..color = const Color(0xFF4285F4));

    // Green
    final greenPath = Path()
      ..moveTo(12.0 * s, 23.0 * s)
      ..cubicTo(14.97 * s, 23.0 * s, 17.46 * s, 22.02 * s, 19.28 * s, 20.34 * s)
      ..lineTo(15.71 * s, 17.57 * s)
      ..cubicTo(14.73 * s, 18.23 * s, 13.48 * s, 18.63 * s, 12.0 * s, 18.63 * s)
      ..cubicTo(9.14 * s, 18.63 * s, 6.71 * s, 16.69 * s, 5.84 * s, 14.09 * s)
      ..lineTo(2.18 * s, 14.09 * s)
      ..lineTo(2.18 * s, 16.94 * s)
      ..cubicTo(3.99 * s, 20.53 * s, 7.7 * s, 23.0 * s, 12.0 * s, 23.0 * s)
      ..close();
    canvas.drawPath(greenPath, Paint()..color = const Color(0xFF34A853));

    // Yellow
    final yellowPath = Path()
      ..moveTo(5.84 * s, 14.09 * s)
      ..cubicTo(5.62 * s, 13.43 * s, 5.49 * s, 12.73 * s, 5.49 * s, 12.0 * s)
      ..cubicTo(5.49 * s, 11.27 * s, 5.62 * s, 10.57 * s, 5.84 * s, 9.91 * s)
      ..lineTo(5.84 * s, 7.06 * s)
      ..lineTo(2.18 * s, 7.06 * s)
      ..cubicTo(1.43 * s, 8.55 * s, 1.0 * s, 10.22 * s, 1.0 * s, 12.0 * s)
      ..cubicTo(1.0 * s, 13.78 * s, 1.43 * s, 15.45 * s, 2.18 * s, 16.94 * s)
      ..lineTo(5.84 * s, 14.09 * s)
      ..close();
    canvas.drawPath(yellowPath, Paint()..color = const Color(0xFFFBBC05));

    // Red
    final redPath = Path()
      ..moveTo(12.0 * s, 5.38 * s)
      ..cubicTo(13.62 * s, 5.38 * s, 15.06 * s, 5.94 * s, 16.21 * s, 7.02 * s)
      ..lineTo(19.36 * s, 3.87 * s)
      ..cubicTo(17.45 * s, 2.09 * s, 14.97 * s, 1.0 * s, 12.0 * s, 1.0 * s)
      ..cubicTo(7.7 * s, 1.0 * s, 3.99 * s, 3.47 * s, 2.18 * s, 7.06 * s)
      ..lineTo(5.84 * s, 9.91 * s)
      ..cubicTo(6.71 * s, 7.31 * s, 9.14 * s, 5.38 * s, 12.0 * s, 5.38 * s)
      ..close();
    canvas.drawPath(redPath, Paint()..color = const Color(0xFFEA4335));
  }

  @override
  bool shouldRepaint(_GoogleLogoPainter old) => false;
}

import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform, ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sensors_plus/sensors_plus.dart';
import '../main.dart';
import '../theme/attendance_colors.dart';
import '../theme/m3_expressive_theme.dart';
import 'app_motion.dart';
import '../utils/responsive_scale.dart';

/// Material 3 Expressive Dynamic Motion Attendance Card
///
/// Inspired by Android 15 Material You Expressive widgets (Weather pebble, Media player).
/// Features:
/// - Giant expressive typography (like the 65° M3 weather widget)
/// - Continuous organic liquid sine wave that ripples and rolls smoothly
/// - Dynamic physical fluid simulation stimulated by gyroscope and accelerometer sensors
/// - Clean, minimal layout with zero clutter (no targets, no criticals)
/// - Tactile squircle geometry and tonal surfaces
class DynamicMotionAttendanceCard extends StatefulWidget {
  const DynamicMotionAttendanceCard({
    super.key,
    required this.isConnected,
    required this.attendancePct,
    this.studentName = '',
    this.lastFetched,
    this.onTap,
  });

  final bool isConnected;
  final double? attendancePct;
  final String studentName;
  final DateTime? lastFetched;
  final VoidCallback? onTap;

  @override
  State<DynamicMotionAttendanceCard> createState() => _DynamicMotionAttendanceCardState();
}

class _DynamicMotionAttendanceCardState extends State<DynamicMotionAttendanceCard>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _waveController;

  StreamSubscription<AccelerometerEvent>? _accelSubscription;
  StreamSubscription<GyroscopeEvent>? _gyroSubscription;
  ValueListenable<TickerModeData>? _tickerModeNotifier;
  Timer? _sensorRecoveryTimer;

  // Fluid physics simulation state variables
  double _currentTilt = 0.0;
  double _tiltVelocity = 0.0;
  double _targetTilt = 0.0;
  double _sloshEnergy = 0.0;
  int _lastTickMicros = 0;

  bool _isTickerEnabled = true;
  bool _isAppResumed = true;
  bool _hasAccelInput = false;
  bool _hasGyroInput = false;
  bool _accelMissing = false;
  bool _gyroMissing = false;
  int _sensorGeneration = 0;
  int _lastAccelEventMicros = 0;
  int _lastGyroEventMicros = 0;
  int _lastSensorRestartMicros = 0;
  int _consecutiveEmptyRestarts = 0;

  // Ship lifecycle state: spawns on tilt, sails across, exits off-screen, loops
  double _shipX = 0.5;
  double _shipVelocity = 0.0;
  bool _shipVisible = false;
  double _shipOpacity = 0.0; // for smooth fade in/out
  double _shipCooldown = 0.0; // seconds until next spawn allowed
  double _shipBob = 0.0; // accumulated bob phase for gentle rocking
  static const double _tiltSpawnThreshold = 0.04; // lower threshold = appears more easily

  bool get _supportsMobileSensors =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  bool get _shouldListenToSensors =>
      mounted && _supportsMobileSensors && _isAppResumed && _isTickerEnabled;

  bool get _hasActiveSubscriptions =>
      _accelSubscription != null || _gyroSubscription != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _isAppResumed = lifecycle == null || lifecycle == AppLifecycleState.resumed;

    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    )..repeat();

    _waveController.addListener(_onFrame);
    _updateTickerModeObserver(syncSensors: false);
    _syncSensors(forceRestart: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateTickerModeObserver();
  }

  @override
  void activate() {
    super.activate();
    _updateTickerModeObserver();
  }

  void _updateTickerModeObserver({bool syncSensors = true}) {
    final nextNotifier = TickerMode.getValuesNotifier(context);
    if (nextNotifier != _tickerModeNotifier) {
      _tickerModeNotifier?.removeListener(_onTickerModeChanged);
      _tickerModeNotifier = nextNotifier;
      nextNotifier.addListener(_onTickerModeChanged);
    }
    final enabled = nextNotifier.value.enabled;
    if (_isTickerEnabled != enabled) {
      _isTickerEnabled = enabled;
      if (syncSensors) {
        if (enabled) {
          _consecutiveEmptyRestarts = 0;
          _syncSensors(forceRestart: true);
        } else {
          _stopSensors();
        }
      }
    } else if (syncSensors && enabled && !_hasActiveSubscriptions) {
      _syncSensors();
    }
  }

  void _onTickerModeChanged() {
    final enabled = _tickerModeNotifier?.value.enabled ?? true;
    if (_isTickerEnabled == enabled) return;
    _isTickerEnabled = enabled;
    if (enabled) {
      _consecutiveEmptyRestarts = 0;
      _syncSensors(forceRestart: true);
    } else {
      _stopSensors();
    }
  }

  void _onFrame() {
    final wallNow = DateTime.now().microsecondsSinceEpoch;
    final frameTickMicros =
        _waveController.lastElapsedDuration?.inMicroseconds ?? wallNow;
    if (_lastTickMicros != 0) {
      final elapsedSinceLastTick = frameTickMicros - _lastTickMicros;
      if (elapsedSinceLastTick <= 0 || elapsedSinceLastTick > 250000) {
        _lastTickMicros = frameTickMicros;
        return;
      }
      final dt = (elapsedSinceLastTick / 1000000.0).clamp(0.001, 0.050);
      if (!_currentTilt.isFinite ||
          !_tiltVelocity.isFinite ||
          !_targetTilt.isFinite ||
          !_sloshEnergy.isFinite) {
        _currentTilt = 0.0;
        _tiltVelocity = 0.0;
        _targetTilt = 0.0;
        _sloshEnergy = 0.0;
      }
      _stepPhysics(dt);

      if (_shouldListenToSensors && _lastSensorRestartMicros != 0) {
        final sinceRestart = wallNow - _lastSensorRestartMicros;
        final accelStalled =
            !_accelMissing &&
            _hasAccelInput &&
            _accelSubscription != null &&
            (wallNow - _lastAccelEventMicros) > 3000000;
        final gyroStalled =
            !_gyroMissing &&
            _hasGyroInput &&
            _gyroSubscription != null &&
            (wallNow - _lastGyroEventMicros) > 3000000;
        if (sinceRestart > 4000000 &&
            (accelStalled || gyroStalled) &&
            _consecutiveEmptyRestarts < 5 &&
            !(_sensorRecoveryTimer?.isActive ?? false)) {
          _consecutiveEmptyRestarts++;
          unawaited(_restartSensors());
        }
      }
    }
    _lastTickMicros = frameTickMicros;
  }

  void _stepPhysics(double dt) {
    // Damped spring-mass oscillator model for liquid surface tilt:
    // F_spring = -k * displacement
    // F_damping = -c * velocity
    final displacement = _targetTilt - _currentTilt;
    final springAcc = displacement * 36.0;
    final dampingAcc = -_tiltVelocity * 5.2;
    final totalAcc = springAcc + dampingAcc;

    _tiltVelocity += totalAcc * dt;
    _currentTilt += _tiltVelocity * dt;

    // Agitation / slosh turbulence builds with motion and decays back to calm
    final motionIntensity = (_tiltVelocity.abs() * 0.8 + displacement.abs() * 0.6);
    _sloshEnergy = (_sloshEnergy * math.exp(-3.2 * dt) + motionIntensity * 0.18).clamp(0.0, 1.0);

    // ── Ship lifecycle: spawn → sail across → exit off-screen → respawn ──
    if (_shipCooldown > 0) _shipCooldown = (_shipCooldown - dt).clamp(0.0, 10.0);

    if (!_shipVisible) {
      // Spawn condition: tilt exceeds threshold & cooldown expired
      if (_currentTilt.abs() > _tiltSpawnThreshold && _shipCooldown <= 0) {
        _shipVisible = true;
        _shipOpacity = 0.0;
        _shipVelocity = 0.0;
        _shipBob = 0.0;
        // Spawn just inside the HIGH side edge — it will sail downhill
        // tilt > 0 → water slopes right-to-left → ship enters from right
        // tilt < 0 → water slopes left-to-right → ship enters from left
        _shipX = _currentTilt > 0 ? 1.08 : -0.08;
      }
    }

    if (_shipVisible) {
      // Fade in as ship enters the visible area
      if (_shipX > 0.0 && _shipX < 1.0) {
        _shipOpacity = (_shipOpacity + dt * 2.5).clamp(0.0, 1.0);
      }

      // Accumulate bob phase for gentle rocking
      _shipBob += dt * 2.8;

      // Gravity slides ship downhill along tilted surface
      final shipGravity = -_currentTilt * 3.0;
      final shipDamping = -_shipVelocity * 1.4;
      _shipVelocity += (shipGravity + shipDamping) * dt;
      _shipX += _shipVelocity * dt;

      // Ship has fully sailed off-screen → despawn and allow quick respawn
      if (_shipX < -0.15 || _shipX > 1.15) {
        _shipVisible = false;
        _shipCooldown = 0.8; // short cooldown — feels continuous
        _shipX = 0.5;
        _shipVelocity = 0.0;
      } else if (_shipX <= 0.0 || _shipX >= 1.0) {
        // Ship is exiting — fade out as it sails off edge
        _shipOpacity = (_shipOpacity - dt * 2.5).clamp(0.0, 1.0);
      }

      // Allow ship to travel slightly off-screen for smooth exit
      _shipX = _shipX.clamp(-0.18, 1.18);
    }
  }

  void _syncSensors({bool forceRestart = false}) {
    if (!_shouldListenToSensors) {
      _stopSensors();
      return;
    }
    if (forceRestart || !_hasActiveSubscriptions) {
      unawaited(_restartSensors());
    }
  }

  Future<void> _restartSensors() async {
    final generation = ++_sensorGeneration;
    _sensorRecoveryTimer?.cancel();
    _sensorRecoveryTimer = null;
    await _cancelSubscriptions();
    if (!mounted || generation != _sensorGeneration || !_shouldListenToSensors) {
      return;
    }
    _lastSensorRestartMicros = DateTime.now().microsecondsSinceEpoch;
    _subscribeSensors(generation);
  }

  void _stopSensors() {
    ++_sensorGeneration;
    _sensorRecoveryTimer?.cancel();
    _sensorRecoveryTimer = null;
    unawaited(_cancelSubscriptions());
  }

  Future<void> _cancelSubscriptions() async {
    final accel = _accelSubscription;
    final gyro = _gyroSubscription;
    _accelSubscription = null;
    _gyroSubscription = null;
    if (accel == null && gyro == null) return;
    await Future.wait<void>([
      if (accel != null) accel.cancel().catchError((_) {}),
      if (gyro != null) gyro.cancel().catchError((_) {}),
    ]);
  }

  void _scheduleSensorRecovery() {
    if (!mounted || !_shouldListenToSensors) return;
    if (_sensorRecoveryTimer?.isActive ?? false) return;
    if (_consecutiveEmptyRestarts >= 5) return;
    _consecutiveEmptyRestarts++;
    final delayMs = 600 * _consecutiveEmptyRestarts;
    _sensorRecoveryTimer = Timer(Duration(milliseconds: delayMs), () {
      if (!mounted || !_shouldListenToSensors) return;
      unawaited(_restartSensors());
    });
  }

  void _subscribeSensors(int generation) {
    if (!mounted || generation != _sensorGeneration || !_shouldListenToSensors) {
      return;
    }

    if (!_accelMissing) {
      try {
        _accelSubscription = accelerometerEventStream().listen(
          (event) {
            if (!mounted || generation != _sensorGeneration) return;
            final ax = event.x;
            final ay = event.y;
            final az = event.z;
            if (!ax.isFinite || !ay.isFinite || !az.isFinite) return;

            _hasAccelInput = true;
            _lastAccelEventMicros = DateTime.now().microsecondsSinceEpoch;
            _consecutiveEmptyRestarts = 0;

            // Normal portrait phone orientation:
            if (ay > 1.2) {
              // Reduced to 40% intensity for a subtler, more refined fluid motion
              final rawAngle = -math.atan2(ax, ay) * 0.40;
              _targetTilt = rawAngle.clamp(-0.18, 0.18);
            } else if (ay < -2.0) {
              // Upside down: keep level to avoid jarring inversion
              _targetTilt = 0.0;
            } else {
              // Flat on desk or tilted towards horizontal: roll relative to screen normal
              final rollAngle = -math.atan2(ax, az.abs() + 0.1) * 0.40;
              _targetTilt = rollAngle.clamp(-0.18, 0.18);
            }
          },
          onError: (Object error) {
            if (!mounted || generation != _sensorGeneration) return;
            if (error is PlatformException && error.code == 'NO_SENSOR') {
              _accelMissing = true;
              unawaited(_accelSubscription?.cancel());
              _accelSubscription = null;
              return;
            }
            _scheduleSensorRecovery();
          },
          onDone: () {
            if (!mounted || generation != _sensorGeneration) return;
            _accelSubscription = null;
            if (!_accelMissing) {
              _scheduleSensorRecovery();
            }
          },
          cancelOnError: false,
        );
      } catch (_) {}
    }

    if (!_gyroMissing) {
      try {
        _gyroSubscription = gyroscopeEventStream().listen(
          (event) {
            if (!mounted || generation != _sensorGeneration) return;
            if (!event.z.isFinite) return;

            _hasGyroInput = true;
            _lastGyroEventMicros = DateTime.now().microsecondsSinceEpoch;
            _consecutiveEmptyRestarts = 0;

            // Gyroscope z-axis gives angular velocity around screen normal in rad/s.
            // Rapid rotation imparts an inertial slosh impulse to fluid velocity (scaled to 40%)
            final impulse = event.z * (0.32 * 0.40);
            if (impulse.abs() > 0.015) {
              _tiltVelocity = (_tiltVelocity + impulse).clamp(-2.0, 2.0);
              _sloshEnergy = (_sloshEnergy + impulse.abs() * 0.45).clamp(0.0, 1.0);
            }
          },
          onError: (Object error) {
            if (!mounted || generation != _sensorGeneration) return;
            if (error is PlatformException && error.code == 'NO_SENSOR') {
              _gyroMissing = true;
              unawaited(_gyroSubscription?.cancel());
              _gyroSubscription = null;
              return;
            }
            _scheduleSensorRecovery();
          },
          onDone: () {
            if (!mounted || generation != _sensorGeneration) return;
            _gyroSubscription = null;
            if (!_gyroMissing) {
              _scheduleSensorRecovery();
            }
          },
          cancelOnError: false,
        );
      } catch (_) {}
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (_isAppResumed == resumed && (!resumed || _hasActiveSubscriptions)) {
      return;
    }
    _isAppResumed = resumed;
    if (resumed) {
      _consecutiveEmptyRestarts = 0;
      _syncSensors(forceRestart: true);
    } else {
      _stopSensors();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tickerModeNotifier?.removeListener(_onTickerModeChanged);
    _tickerModeNotifier = null;
    _stopSensors();
    _waveController.removeListener(_onFrame);
    _waveController.dispose();
    super.dispose();
  }

  Color _getThemeColor(double? pct) {
    return U.primary;
  }

  String _formatLastFetchedDate(DateTime date) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sept',
      'Oct',
      'Nov',
      'Dec',
    ];
    final month = months[date.month - 1];
    return '${date.day} $month';
  }

  String get _pillLabel {
    if (!widget.isConnected) {
      return 'PORTAL SYNC';
    }
    if (widget.lastFetched != null) {
      return _formatLastFetchedDate(widget.lastFetched!);
    }
    return 'PORTAL SYNC';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rs = ResponsiveScale.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isAvailable = widget.isConnected &&
        widget.attendancePct != null &&
        widget.attendancePct! > 0;
    final accentColor = _getThemeColor(widget.attendancePct);
    final pct = isAvailable ? (widget.attendancePct! / 100).clamp(0.0, 1.0) : 0.20;
    final pctString = isAvailable ? widget.attendancePct!.toStringAsFixed(1) : '—';
    final parts = pctString.split('.');
    final intPart = parts[0];
    final decPart = parts.length > 1 ? '.${parts[1]}' : '';

    return M3Pressable(
      onTap: () {
        // Subtle tactile fluid disturbance on tap (subtle 40% intensity)
        _tiltVelocity = (_tiltVelocity + 0.15).clamp(-2.0, 2.0);
        _sloshEnergy = (_sloshEnergy + 0.15).clamp(0.0, 1.0);
        widget.onTap?.call();
      },
      scaleFactor: 0.98,
      borderRadius: M3Shapes.heroRadius,
      child: Container(
        decoration: BoxDecoration(
          color: AttendanceColors.cardSurface(
            cs,
            darkSurface: U.surfaceContainerHigh,
          ),
          borderRadius: M3Shapes.heroRadius,
          border: Border.all(
            color: AttendanceColors.cardBorderColor(
              cs,
              customBorder: U.outlineVariant,
            ),
            width: 0.8,
          ),
          boxShadow: AttendanceColors.cardShadow(cs),
        ),
        clipBehavior: Clip.antiAlias,
        child: AnimatedBuilder(
          animation: _waveController,
          builder: (context, child) {
            final waveProgress = _waveController.value;

            return Stack(
              children: [
                // ── LAYER 1: Dynamic Rolling Liquid Wave Canvas (Sensor & Gyro Stimulated) ──
                Positioned.fill(
                  child: CustomPaint(
                    painter: _LiquidWavePainter(
                      color: Theme.of(context).colorScheme.primary,
                      progress: waveProgress,
                      fillPercent: pct,
                      isDark: isDark,
                      tiltAngle: _currentTilt,
                      sloshEnergy: _sloshEnergy,
                      shipX: _shipX,
                      shipVisible: _shipVisible,
                      shipOpacity: _shipOpacity,
                      shipVelocity: _shipVelocity,
                      shipBob: _shipBob,
                    ),
                  ),
                ),

                // ── LAYER 2: Foreground Minimal Expressive Content ──
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: rs.s(22, min: 16, max: 26),
                    vertical: rs.vs(20, min: 14, max: 24),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Top Row: Status Pill & Forward Squircle Action
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          // Live Indicator Pill
                          Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: rs.s(12, min: 9, max: 15),
                              vertical: rs.s(6, min: 4.5, max: 8),
                            ),
                            decoration: BoxDecoration(
                              color: U.surfaceContainerLowest.withValues(alpha: 0.85),
                              borderRadius: M3Shapes.fullRadius,
                              border: Border.all(
                                color: U.outlineVariant.withValues(alpha: 0.35),
                                width: 0.8,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // Pulsing Live Dot
                                SizedBox(
                                  width: rs.s(8, min: 6, max: 10),
                                  height: rs.s(8, min: 6, max: 10),
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      Container(
                                        width: rs.s(8, min: 6, max: 10),
                                        height: rs.s(8, min: 6, max: 10),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: accentColor.withValues(
                                            alpha: (0.3 + 0.5 * math.sin(waveProgress * 2 * math.pi)).clamp(0.1, 0.8),
                                          ),
                                        ),
                                      ),
                                      Container(
                                        width: rs.s(5, min: 3.5, max: 6),
                                        height: rs.s(5, min: 3.5, max: 6),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: accentColor,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                SizedBox(width: rs.s(7, min: 5, max: 9)),
                                Text(
                                  _pillLabel,
                                  style: GoogleFonts.robotoFlex(
                                    fontSize: rs.font(10, min: 9, max: 12),
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.1,
                                    color: U.text,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Squircle Forward Arrow Button
                          Container(
                            width: rs.s(38, min: 32, max: 44),
                            height: rs.s(38, min: 32, max: 44),
                            decoration: BoxDecoration(
                              color: U.surfaceContainerLowest.withValues(alpha: 0.9),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: U.outlineVariant.withValues(alpha: 0.35),
                                width: 0.8,
                              ),
                            ),
                            child: Center(
                              child: Icon(
                                Icons.arrow_forward_rounded,
                                color: U.text,
                                size: rs.s(17, min: 14, max: 20),
                              ),
                            ),
                          ),
                        ],
                      ),

                      SizedBox(height: rs.vs(18, min: 12, max: 24)),

                      // Center Row: Title + Giant Expressive Percentage
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          // Left text block
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.isConnected ? 'Attendance' : 'Connect Portal',
                                  style: GoogleFonts.newsreader(
                                    fontSize: rs.font(28, min: 22, max: 34),
                                    fontWeight: FontWeight.bold,
                                    fontStyle: FontStyle.italic,
                                    color: U.text,
                                    letterSpacing: -0.5,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                if (!widget.isConnected)
                                  Text(
                                    'Tap to link college portal',
                                    style: GoogleFonts.robotoFlex(
                                      fontSize: rs.font(13, min: 11, max: 15),
                                      color: U.sub,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  )
                                else if (widget.attendancePct == null)
                                  Text(
                                    'Fetching latest data...',
                                    style: GoogleFonts.robotoFlex(
                                      fontSize: rs.font(13, min: 11, max: 15),
                                      color: U.sub,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  )
                                else
                                  Text(
                                    widget.studentName.isNotEmpty
                                        ? widget.studentName
                                        : 'Live Portal Sync',
                                    style: GoogleFonts.robotoFlex(
                                      fontSize: rs.font(13, min: 11, max: 15),
                                      color: U.sub,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                              ],
                            ),
                          ),

                          const SizedBox(width: 8),

                          // Right: M3 Expressive Number Display or Unavailable Dash
                          if (widget.isConnected && isAvailable)
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      crossAxisAlignment: CrossAxisAlignment.baseline,
                                      textBaseline: TextBaseline.alphabetic,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          intPart,
                                          style: GoogleFonts.robotoFlex(
                                            fontSize: rs.font(38, min: 28, max: 46),
                                            fontWeight: FontWeight.w900,
                                            height: 0.95,
                                            letterSpacing: -1.2,
                                            color: U.text,
                                          ),
                                        ),
                                        if (decPart.isNotEmpty)
                                          Text(
                                            decPart,
                                            style: GoogleFonts.robotoFlex(
                                              fontSize: rs.font(22, min: 16, max: 26),
                                              fontWeight: FontWeight.w800,
                                              height: 0.95,
                                              letterSpacing: -0.5,
                                              color: U.text,
                                            ),
                                          ),
                                      ],
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2, left: 2),
                                      child: Text(
                                        '%',
                                        style: GoogleFonts.robotoFlex(
                                          fontSize: rs.font(18, min: 14, max: 22),
                                          fontWeight: FontWeight.w800,
                                          color: accentColor,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          else if (widget.isConnected && !isAvailable)
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '—',
                                      style: GoogleFonts.robotoFlex(
                                        fontSize: rs.font(44, min: 36, max: 52),
                                        fontWeight: FontWeight.w900,
                                        height: 0.9,
                                        letterSpacing: -1,
                                        color: U.text,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Container(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: rs.s(8, min: 6, max: 12),
                                        vertical: rs.s(3, min: 2, max: 5),
                                      ),
                                      decoration: BoxDecoration(
                                        color: U.surfaceContainerLowest.withValues(alpha: 0.85),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: U.outlineVariant.withValues(alpha: 0.35),
                                          width: 0.7,
                                        ),
                                      ),
                                      child: Text(
                                        'Unavailable',
                                        style: GoogleFonts.outfit(
                                          fontSize: rs.font(11, min: 9.5, max: 13),
                                          fontWeight: FontWeight.w700,
                                          color: U.sub,
                                          letterSpacing: 0.2,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          else
                            Container(
                              width: rs.s(52, min: 42, max: 60),
                              height: rs.s(52, min: 42, max: 60),
                              decoration: BoxDecoration(
                                color: U.surfaceContainerLowest.withValues(alpha: 0.8),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.sync_lock_rounded,
                                color: U.sub,
                                size: rs.s(24, min: 20, max: 28),
                              ),
                            ),
                        ],
                      ),

                      SizedBox(height: rs.vs(16, min: 10, max: 20)),

                      // Bottom Chunky Stadium Wave Track
                      Container(
                        height: rs.vs(12, min: 9, max: 15),
                        decoration: BoxDecoration(
                          color: U.surfaceContainerLowest.withValues(alpha: 0.7),
                          borderRadius: M3Shapes.fullRadius,
                          border: Border.all(
                            color: U.outlineVariant.withValues(alpha: 0.25),
                            width: 0.6,
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: M3Shapes.fullRadius,
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final totalW = constraints.maxWidth;
                              final fillW = isAvailable ? totalW * pct : 0.0;

                              return Align(
                                alignment: Alignment.centerLeft,
                                child: Container(
                                  width: fillW,
                                  height: double.infinity,
                                  decoration: BoxDecoration(
                                    color: accentColor,
                                    borderRadius: M3Shapes.fullRadius,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Custom painter rendering an organic fluid liquid wave tank synced with the attendance percentage
/// and animated with physical fluid dynamics stimulated by phone gyro and accelerometer sensors.
/// Includes a detailed sailboat that spawns on tilt, drifts downhill, and vanishes at the edge.
class _LiquidWavePainter extends CustomPainter {
  _LiquidWavePainter({
    required this.color,
    required this.progress,
    required this.fillPercent,
    required this.isDark,
    required this.tiltAngle,
    required this.sloshEnergy,
    required this.shipX,
    required this.shipVisible,
    required this.shipOpacity,
    required this.shipVelocity,
    required this.shipBob,
  });

  final Color color;
  final double progress;
  final double fillPercent;
  final bool isDark;
  final double tiltAngle;
  final double sloshEnergy;
  final double shipX;
  final bool shipVisible;
  final double shipOpacity;
  final double shipVelocity;
  final double shipBob;

  static const double _edgePad = 4.0;

  /// Compute wave Y at a given x position.
  double _waveY(
    double x,
    double w,
    double h,
    double baseHeight,
    double slope,
    double waveAmplitude,
    double phase,
  ) {
    final dx = x - w / 2;
    final waveOffset = math.sin((x / w * 2 * math.pi) + phase) * waveAmplitude;
    return (h - baseHeight - dx * slope + waveOffset).clamp(-24.0, h + _edgePad);
  }

  void _traceWaveCrest(
    Path path,
    double w,
    double h,
    double baseHeight,
    double slope,
    double waveAmplitude,
    double phase, {
    required bool moveToStart,
  }) {
    const step = 3.0;
    const startX = -_edgePad;
    final endX = w + _edgePad;
    final yStart = _waveY(startX, w, h, baseHeight, slope, waveAmplitude, phase);
    if (moveToStart) {
      path.moveTo(startX, yStart);
    } else {
      path.lineTo(startX, yStart);
    }
    for (double x = startX + step; x < endX; x += step) {
      path.lineTo(x, _waveY(x, w, h, baseHeight, slope, waveAmplitude, phase));
    }
    path.lineTo(endX, _waveY(endX, w, h, baseHeight, slope, waveAmplitude, phase));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final clampedFill = fillPercent.clamp(0.0, 1.0);
    if (clampedFill <= 0.0) return;

    final baseHeight = h * clampedFill;
    final baseAmplitude = clampedFill >= 0.98 ? 2.5 : (clampedFill <= 0.04 ? 2.0 : 4.5);
    final waveAmplitude = baseAmplitude + (sloshEnergy * 5.5);
    final phase = progress * 2 * math.pi;

    final frontSlope = math.tan(tiltAngle);
    final backSlope = math.tan(tiltAngle * 0.82);

    canvas.save();
    canvas.clipRect(Offset.zero & size);

    // ── WAVE 1 (Back wave) ──
    final backPath = Path()..moveTo(-_edgePad, h + _edgePad);
    _traceWaveCrest(
      backPath,
      w,
      h,
      baseHeight,
      backSlope,
      waveAmplitude * 0.75,
      phase + 1.2,
      moveToStart: false,
    );
    backPath
      ..lineTo(w + _edgePad, h + _edgePad)
      ..close();

    final backPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          color.withValues(alpha: isDark ? 0.09 : 0.07),
          color.withValues(alpha: isDark ? 0.03 : 0.02),
        ],
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawPath(backPath, backPaint);

    // ── WAVE 2 (Front wave) ──
    final frontPath = Path()..moveTo(-_edgePad, h + _edgePad);
    _traceWaveCrest(
      frontPath,
      w,
      h,
      baseHeight,
      frontSlope,
      waveAmplitude,
      phase,
      moveToStart: false,
    );
    frontPath
      ..lineTo(w + _edgePad, h + _edgePad)
      ..close();

    final frontPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          color.withValues(alpha: isDark ? 0.16 : 0.12),
          color.withValues(alpha: isDark ? 0.05 : 0.03),
        ],
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawPath(frontPath, frontPaint);

    // ── WAVE 3: Surface Shimmer ──
    final surfacePath = Path();
    _traceWaveCrest(
      surfacePath,
      w,
      h,
      baseHeight,
      frontSlope,
      waveAmplitude,
      phase,
      moveToStart: true,
    );

    final surfacePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [
          color.withValues(alpha: isDark ? 0.12 : 0.08),
          color.withValues(alpha: isDark ? 0.28 : 0.20),
          color.withValues(alpha: isDark ? 0.12 : 0.08),
        ],
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawPath(surfacePath, surfacePaint);

    // ── LAYER 4: Sailboat (only when visible & enough water) ──
    if (shipVisible && shipOpacity > 0.01 && clampedFill > 0.08) {
      // Allow ship to render slightly off-screen for smooth enter/exit
      final sx = shipX * w;
      final clampedSxForWave = sx.clamp(0.0, w);
      final sy = _waveY(clampedSxForWave, w, h, baseHeight, frontSlope, waveAmplitude, phase);

      // Local wave slope for rotation (gentle bobbing)
      final sxL = (clampedSxForWave - 3.0).clamp(0.0, w);
      final sxR = (clampedSxForWave + 3.0).clamp(0.0, w);
      final yL = _waveY(sxL, w, h, baseHeight, frontSlope, waveAmplitude, phase);
      final yR = _waveY(sxR, w, h, baseHeight, frontSlope, waveAmplitude, phase);
      final waveSlopeAngle = math.atan2(yR - yL, sxR - sxL);

      // Extra gentle rocking bob
      final bobAngle = math.sin(shipBob) * 0.04;
      final slopeAngle = waveSlopeAngle + bobAngle;

      final s = (w * 0.032).clamp(5.0, 14.0); // ship scale
      final alpha = shipOpacity;

      // Wind/sail billow factor: sails curve based on velocity direction & speed
      // Positive velocity → moving right → wind blows sails left (negative billow)
      // The faster the ship moves, the more the sails billow
      final speedFactor = shipVelocity.abs().clamp(0.0, 1.5);
      final windDir = shipVelocity > 0 ? -1.0 : 1.0; // sails billow opposite to travel
      final billowAmount = windDir * (0.6 + speedFactor * 0.8);
      // Gentle sail flutter
      final sailFlutter = math.sin(shipBob * 3.2) * 0.12;

      canvas.save();
      canvas.translate(sx, sy);
      canvas.rotate(slopeAngle);

      // ── Wake trail (V-shaped ripples trailing behind the ship) ──
      final wakeDir = shipVelocity > 0 ? -1.0 : 1.0; // wake behind movement
      final wakeIntensity = speedFactor.clamp(0.1, 1.0);
      for (int i = 1; i <= 4; i++) {
        final wakeDist = s * 0.9 * i * wakeDir;
        final wakeSpread = s * 0.22 * i;
        final wakeAlpha = (alpha * wakeIntensity * (0.35 - i * 0.07)).clamp(0.0, 1.0);
        final wakePaint = Paint()
          ..color = color.withValues(alpha: wakeAlpha * (isDark ? 0.45 : 0.35))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.6;
        canvas.drawLine(
          Offset(wakeDist, 0),
          Offset(wakeDist + s * 0.35 * wakeDir, -wakeSpread),
          wakePaint,
        );
        canvas.drawLine(
          Offset(wakeDist, 0),
          Offset(wakeDist + s * 0.35 * wakeDir, wakeSpread),
          wakePaint,
        );
      }

      // ── Hull (deeper, refined boat shape with raised bow) ──
      final hullPath = Path();
      hullPath.moveTo(-s * 1.6, -s * 0.1);
      hullPath.cubicTo(
        -s * 1.2, s * 1.1,
        s * 0.8, s * 1.1,
        s * 2.0, -s * 0.3,
      );
      hullPath.lineTo(s * 1.8, -s * 0.15);
      hullPath.lineTo(-s * 1.6, -s * 0.1);
      hullPath.close();

      canvas.drawPath(hullPath, Paint()
        ..color = color.withValues(alpha: alpha * (isDark ? 0.6 : 0.5))
        ..style = PaintingStyle.fill);
      canvas.drawPath(hullPath, Paint()
        ..color = color.withValues(alpha: alpha * (isDark ? 0.8 : 0.65))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..strokeCap = StrokeCap.round);

      // ── Hull stripe (waterline detail) ──
      final stripePath = Path();
      stripePath.moveTo(-s * 1.3, s * 0.15);
      stripePath.quadraticBezierTo(0, s * 0.55, s * 1.6, -s * 0.05);
      canvas.drawPath(stripePath, Paint()
        ..color = color.withValues(alpha: alpha * (isDark ? 0.3 : 0.2))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5);

      // ── Cabin (small rectangle on deck) ──
      final cabinRect = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(-s * 0.4, -s * 0.35), width: s * 0.9, height: s * 0.45),
        Radius.circular(s * 0.1),
      );
      canvas.drawRRect(cabinRect, Paint()
        ..color = color.withValues(alpha: alpha * (isDark ? 0.4 : 0.3))
        ..style = PaintingStyle.fill);
      canvas.drawRRect(cabinRect, Paint()
        ..color = color.withValues(alpha: alpha * (isDark ? 0.55 : 0.4))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5);

      // ── Main mast ──
      canvas.drawLine(
        Offset(s * 0.3, -s * 0.15),
        Offset(s * 0.3, -s * 3.2),
        Paint()
          ..color = color.withValues(alpha: alpha * (isDark ? 0.65 : 0.55))
          ..strokeWidth = 1.2
          ..strokeCap = StrokeCap.round,
      );

      // ── Main sail (large, curved — billows dynamically with wind) ──
      final mainBillow = billowAmount + sailFlutter;
      final mainSailPath = Path();
      mainSailPath.moveTo(s * 0.3, -s * 3.0);
      mainSailPath.quadraticBezierTo(
        s * (0.3 + 1.5 * mainBillow), -s * 1.8,  // billow curves with velocity
        s * 0.3, -s * 0.4,
      );
      mainSailPath.close();
      canvas.drawPath(mainSailPath, Paint()
        ..color = color.withValues(alpha: alpha * (isDark ? 0.3 : 0.22))
        ..style = PaintingStyle.fill);
      canvas.drawPath(mainSailPath, Paint()
        ..color = color.withValues(alpha: alpha * (isDark ? 0.5 : 0.38))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7);

      // ── Jib sail (front, smaller — also billows) ──
      final jibBillow = billowAmount * 0.7 + sailFlutter * 0.8;
      final jibPath = Path();
      jibPath.moveTo(s * 0.3, -s * 2.6);
      jibPath.quadraticBezierTo(
        s * (0.3 + 1.0 * jibBillow), -s * 1.5,
        s * 1.6, -s * 0.2,
      );
      jibPath.lineTo(s * 0.3, -s * 0.3);
      jibPath.close();
      canvas.drawPath(jibPath, Paint()
        ..color = color.withValues(alpha: alpha * (isDark ? 0.2 : 0.15))
        ..style = PaintingStyle.fill);
      canvas.drawPath(jibPath, Paint()
        ..color = color.withValues(alpha: alpha * (isDark ? 0.4 : 0.3))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5);

      // ── Flag at mast top (flutters with wind direction) ──
      final flagFlutter = math.sin(progress * 4 * math.pi) * s * 0.15;
      final flagDir = windDir; // flag blows same direction as sails
      final flagPath = Path();
      flagPath.moveTo(s * 0.3, -s * 3.2);
      flagPath.quadraticBezierTo(
        s * (0.3 + 0.5 * flagDir), -s * 3.1 + flagFlutter,
        s * (0.3 + 0.8 * flagDir), -s * 3.0,
      );
      flagPath.lineTo(s * 0.3, -s * 2.85);
      flagPath.close();
      canvas.drawPath(flagPath, Paint()
        ..color = color.withValues(alpha: alpha * (isDark ? 0.55 : 0.45))
        ..style = PaintingStyle.fill);

      canvas.restore();
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LiquidWavePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.fillPercent != fillPercent ||
        oldDelegate.tiltAngle != tiltAngle ||
        oldDelegate.sloshEnergy != sloshEnergy ||
        oldDelegate.shipX != shipX ||
        oldDelegate.shipVisible != shipVisible ||
        oldDelegate.shipOpacity != shipOpacity ||
        oldDelegate.shipVelocity != shipVelocity ||
        oldDelegate.shipBob != shipBob;
  }
}

// attendance_rive_project/flutter_integration/rive_attendance_hero.dart
import 'package:flutter/material.dart';
import 'package:rive/rive.dart';

/// Utopia Attendance Interactive Rive Hero Card
/// 
/// Integrates the minimal liquid vessel Rive artboard with Utopia's
/// college portal attendance streams and target threshold preferences.
class RiveAttendanceHeroCard extends StatefulWidget {
  const RiveAttendanceHeroCard({
    super.key,
    required this.attendancePct,
    this.targetPct = 75.0,
    this.isSyncing = false,
    this.portalDown = false,
    this.studentName = '',
    this.onTap,
  });

  /// Real-time overall percentage calculated from portal subjects
  final double attendancePct;

  /// Target threshold (75% standard or 65% relaxed)
  final double targetPct;

  /// Whether Utopia is currently fetching live data from university portal
  final bool isSyncing;

  /// Whether the university portal is down / offline
  final bool portalDown;

  /// Optional student name displayed in header
  final String studentName;

  /// Tap callback triggering ripple burst
  final VoidCallback? onTap;

  @override
  State<RiveAttendanceHeroCard> createState() => _RiveAttendanceHeroCardState();
}

class _RiveAttendanceHeroCardState extends State<RiveAttendanceHeroCard> {
  Artboard? _artboard;
  StateMachineController? _controller;

  // Rive State Machine Inputs
  SMINumber? _attendancePctInput;
  SMINumber? _targetPctInput;
  SMIBool? _isSyncingInput;
  SMIBool? _portalDownInput;
  SMITrigger? _tapTrigger;

  void _onRiveInit(Artboard artboard) {
    _artboard = artboard;
    final controller = StateMachineController.fromArtboard(
      artboard,
      'SM_AttendanceHero',
    );
    if (controller != null) {
      artboard.addController(controller);
      _controller = controller;

      _attendancePctInput = controller.findInput<double>('AttendancePct') as SMINumber?;
      _targetPctInput = controller.findInput<double>('TargetPct') as SMINumber?;
      _isSyncingInput = controller.findInput<bool>('IsSyncing') as SMIBool?;
      _portalDownInput = controller.findInput<bool>('PortalDown') as SMIBool?;
      _tapTrigger = controller.findInput<bool>('TriggerTap') as SMITrigger?;

      _syncInputs();
    }
  }

  void _syncInputs() {
    _attendancePctInput?.value = widget.attendancePct;
    _targetPctInput?.value = widget.targetPct;
    _isSyncingInput?.value = widget.isSyncing;
    _portalDownInput?.value = widget.portalDown;
  }

  @override
  void didUpdateWidget(covariant RiveAttendanceHeroCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attendancePct != widget.attendancePct ||
        oldWidget.targetPct != widget.targetPct ||
        oldWidget.isSyncing != widget.isSyncing ||
        oldWidget.portalDown != widget.portalDown) {
      _syncInputs();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        _tapTrigger?.fire();
        widget.onTap?.call();
      },
      child: Container(
        height: 270,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.18),
              blurRadius: 28,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: RiveAnimation.asset(
            'assets/rive/attendance_hero.riv',
            artboard: 'AttendanceHeroVessel',
            fit: BoxFit.cover,
            onInit: _onRiveInit,
            placeHolder: Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: widget.attendancePct >= widget.targetPct
                    ? const Color(0xFF10B981)
                    : const Color(0xFFEF4444),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

/// Viewport width threshold above which the dedicated PC desktop layout is active.
/// Mobile viewports (< 900dp) retain the standard mobile layout unchanged.
const double kDesktopBreakpoint = 900.0;

/// Returns true when the current viewport should use the PC-only desktop layout.
bool isDesktopLayout(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= kDesktopBreakpoint;

/// Primary workspace destinations available in the PC desktop sidebar.
enum DesktopTab {
  home,
  attendance,
  timetable,
  campusChat,
  savedFiles,
  academics,
  friends,
  projects,
  people,
  notifications,
  profile,
}

/// Provides PC desktop shell navigation callbacks to descendant screens.
/// Returns `null` on mobile so mobile navigation remains completely untouched.
class DesktopShellScope extends InheritedWidget {
  const DesktopShellScope({
    super.key,
    required this.activeTab,
    required this.onSelectTab,
    required super.child,
  });

  final DesktopTab activeTab;
  final ValueChanged<DesktopTab> onSelectTab;

  static DesktopShellScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<DesktopShellScope>();
  }

  @override
  bool updateShouldNotify(DesktopShellScope oldWidget) {
    return activeTab != oldWidget.activeTab;
  }
}

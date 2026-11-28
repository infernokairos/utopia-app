import 'package:flutter/material.dart';

import 'developer_panel_screen.dart';

/// Admin Controls screen — replica of Super Controls scoped exclusively to
/// Verification & Access and Community Moderation features.
/// Accessible to Level 2 Admins and Level 1 Superusers (for testing).
class AdminControlsScreen extends StatelessWidget {
  const AdminControlsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const DeveloperPanelScreen(adminOnlyMode: true);
  }
}

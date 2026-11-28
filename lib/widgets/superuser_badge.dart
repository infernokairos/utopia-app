import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../services/role_service.dart';
import '../theme/m3_expressive_theme.dart';

/// 3-tier role badge:
/// - Level 1 ([AppUserRole.superuser]): Gold-Yellow & Blue gradient verified badge
/// - Level 2 ([AppUserRole.admin]): Crisp White tick badge
/// - Level 3 ([AppUserRole.moderator]): Minimal grey shield badge (while verified & active)
///
/// Tapping any badge opens a minimal bottom sheet explaining the role.
class RoleBadge extends StatelessWidget {
  const RoleBadge({
    super.key,
    required this.role,
    this.size = 14,
  });

  final AppUserRole role;
  final double size;

  static Widget fromUserData(
    Map<String, dynamic>? data, {
    double size = 14,
  }) {
    final role = RoleService.parseRoleFromUserData(data);
    if (role == AppUserRole.user) {
      return const SizedBox.shrink();
    }
    return RoleBadge(role: role, size: size);
  }

  static void showRoleSheet(BuildContext context, AppUserRole role) {
    if (role == AppUserRole.user) return;
    HapticFeedback.selectionClick();
    final cs = Theme.of(context).colorScheme;

    final (title, levelTag, String? desc) = switch (role) {
      AppUserRole.superuser => (
          'superuser',
          'Level 1',
          null,
        ),
      AppUserRole.admin => (
          'admin',
          'Level 2',
          null,
        ),
      AppUserRole.moderator => (
          'moderator',
          'Level 3',
          'Verified student with Academics upload access.',
        ),
      AppUserRole.user => ('student', '', null),
    };

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: cs.surfaceContainerLowest,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant,
                    borderRadius: M3Shapes.fullRadius,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  _BadgeIcon(role: role, size: 26),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        text: title,
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.8,
                        ),
                        children: [
                          TextSpan(
                            text: '.',
                            style: TextStyle(color: cs.primary),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainer,
                      borderRadius: M3Shapes.fullRadius,
                    ),
                    child: Text(
                      levelTag,
                      style: GoogleFonts.inter(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              if (desc != null && desc.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  desc,
                  style: GoogleFonts.inter(
                    color: cs.onSurfaceVariant,
                    fontSize: 13.5,
                    height: 1.4,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (role == AppUserRole.user) {
      return const SizedBox.shrink();
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => showRoleSheet(context, role),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: _BadgeIcon(role: role, size: size),
      ),
    );
  }
}

class _BadgeIcon extends StatelessWidget {
  const _BadgeIcon({
    required this.role,
    required this.size,
  });

  final AppUserRole role;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (role == AppUserRole.superuser) {
      return ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (bounds) => const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFFFD54F), // Gold Yellow
            Color(0xFF38BDF8), // Sky Blue
            Color(0xFF2563EB), // Deep Blue
          ],
          stops: [0.0, 0.55, 1.0],
        ).createShader(bounds),
        child: Icon(
          Icons.verified_rounded,
          size: size,
          color: Colors.white,
        ),
      );
    }

    if (role == AppUserRole.admin) {
      final isDark = Theme.of(context).brightness == Brightness.dark;
      return Container(
        width: size + 2,
        height: size + 2,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: isDark ? Colors.transparent : const Color(0xFF1F2937),
        ),
        alignment: Alignment.center,
        child: Icon(
          Icons.verified_rounded,
          color: Colors.white,
          size: isDark ? size : size * 0.92,
        ),
      );
    }

    return Icon(
      Icons.shield_rounded,
      color: const Color(0xFF9CA3AF),
      size: size,
    );
  }
}

/// Legacy alias kept for Level 1 Superuser badge call sites.
class SuperUserBadge extends StatelessWidget {
  const SuperUserBadge({
    super.key,
    this.size = 14,
    this.color,
  });

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    if (color != null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => RoleBadge.showRoleSheet(context, AppUserRole.superuser),
        child: Icon(
          Icons.verified_rounded,
          color: color,
          size: size,
        ),
      );
    }
    return RoleBadge(role: AppUserRole.superuser, size: size);
  }
}

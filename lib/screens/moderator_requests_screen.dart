import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../services/moderator_verification_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/utopia_snackbar.dart';

class ModeratorRequestsScreen extends StatefulWidget {
  const ModeratorRequestsScreen({super.key});

  @override
  State<ModeratorRequestsScreen> createState() =>
      _ModeratorRequestsScreenState();
}

class _ModeratorRequestsScreenState extends State<ModeratorRequestsScreen> {
  final _service = ModeratorVerificationService.instance;
  String _statusFilter = 'pending';
  final Set<String> _processingIds = {};

  Future<void> _approve(ModeratorRequestItem item) async {
    if (_processingIds.contains(item.id)) return;
    setState(() => _processingIds.add(item.id));
    try {
      await _service.approveRequest(item.id);
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: '${item.name} approved as Moderator',
          tone: UtopiaSnackBarTone.success,
        );
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: e.toString().replaceFirst('Exception: ', ''),
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _processingIds.remove(item.id));
    }
  }

  Future<void> _reject(ModeratorRequestItem item) async {
    final cs = Theme.of(context).colorScheme;
    final reasonController = TextEditingController();
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: cs.surfaceContainerLowest,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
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
              const SizedBox(height: 14),
              Text(
                'Reject ${item.name}',
                style: GoogleFonts.inter(
                  color: cs.onSurface,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainer,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: TextField(
                  controller: reasonController,
                  maxLines: 2,
                  style: GoogleFonts.inter(color: cs.onSurface, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'Reason (e.g. blurry ID card)',
                    hintStyle: GoogleFonts.inter(
                      color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    border: InputBorder.none,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 48,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.error,
                    foregroundColor: cs.onError,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(
                    'Reject Application',
                    style: GoogleFonts.inter(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final reason = reasonController.text.trim();
    reasonController.dispose();

    if (confirmed != true || _processingIds.contains(item.id)) return;
    setState(() => _processingIds.add(item.id));
    try {
      await _service.rejectRequest(
        item.id,
        reason.isNotEmpty ? reason : 'ID card proof could not be verified.',
      );
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Application rejected',
          tone: UtopiaSnackBarTone.info,
        );
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: e.toString().replaceFirst('Exception: ', ''),
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _processingIds.remove(item.id));
    }
  }

  void _viewIdCard(String url, String name) {
    final cs = Theme.of(context).colorScheme;
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: cs.surfaceContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '$name · ID Proof',
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            ClipRRect(
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(24),
              ),
              child: InteractiveViewer(
                child: CachedNetworkImage(
                  imageUrl: url,
                  fit: BoxFit.contain,
                  placeholder: (_, _) => const SizedBox(
                    height: 220,
                    child: Center(child: M3ExpressiveShapeLoader(size: 56)),
                  ),
                  errorWidget: (_, _, _) => const SizedBox(
                    height: 180,
                    child: Center(child: Icon(Icons.broken_image_outlined)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 20, 12),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.arrow_back_rounded),
                        color: cs.onSurface,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                      const SizedBox(width: 12),
                      Text.rich(
                        TextSpan(
                          text: 'requests',
                          style: GoogleFonts.inter(
                            color: cs.onSurface,
                            fontSize: 30,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -1.1,
                          ),
                          children: [
                            TextSpan(
                              text: '.',
                              style: TextStyle(color: cs.primary),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainer,
                      borderRadius: M3Shapes.fullRadius,
                    ),
                    child: Row(
                      children: [
                        for (final tab in [
                          ('pending', 'Pending'),
                          ('approved', 'Approved'),
                          ('rejected', 'Rejected'),
                        ])
                          Expanded(
                            child: GestureDetector(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _statusFilter = tab.$1);
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 9),
                                decoration: BoxDecoration(
                                  color: _statusFilter == tab.$1
                                      ? cs.primaryContainer
                                      : Colors.transparent,
                                  borderRadius: M3Shapes.fullRadius,
                                ),
                                child: Center(
                                  child: Text(
                                    tab.$2,
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      fontWeight: _statusFilter == tab.$1
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: _statusFilter == tab.$1
                                          ? cs.onPrimaryContainer
                                          : cs.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: StreamBuilder<List<ModeratorRequestItem>>(
                    stream: _service.streamRequests(status: _statusFilter),
                    builder: (context, snap) {
                      if (snap.connectionState == ConnectionState.waiting &&
                          !snap.hasData) {
                        return Center(
                          child: M3ExpressiveShapeLoader(
                            size: 64,
                            color: cs.primary,
                          ),
                        );
                      }
                      final items = snap.data ?? const [];
                      if (items.isEmpty) {
                        return Center(
                          child: Text(
                            'No $_statusFilter applications',
                            style: GoogleFonts.inter(
                              color: cs.onSurfaceVariant,
                              fontSize: 14,
                            ),
                          ),
                        );
                      }

                      return ListView.builder(
                        physics: const BouncingScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                        itemCount: items.length,
                        itemBuilder: (ctx, i) => _buildCard(cs, items[i]),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCard(ColorScheme cs, ModeratorRequestItem item) {
    final busy = _processingIds.contains(item.id);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.name,
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (item.createdAt != null)
                Text(
                  DateFormat('MMM d').format(item.createdAt!.toLocal()),
                  style: GoogleFonts.inter(
                    color: cs.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            '${item.universityName} · ${item.rollNo}${item.branch.isNotEmpty ? ' · ${item.branch}' : ''}',
            style: GoogleFonts.inter(
              color: cs.onSurfaceVariant,
              fontSize: 12.5,
            ),
          ),
          if (item.reason.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              item.reason,
              style: GoogleFonts.inter(
                color: cs.onSurface,
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ],
          if (item.idCardUrl.isNotEmpty) ...[
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: () => _viewIdCard(item.idCardUrl, item.name),
              icon: const Icon(Icons.badge_outlined, size: 17),
              label: const Text('View College ID'),
              style: FilledButton.styleFrom(shape: const StadiumBorder()),
            ),
          ],
          if (item.status == 'pending') ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: busy ? null : () => _reject(item),
                    style: FilledButton.styleFrom(
                      backgroundColor: cs.errorContainer.withValues(alpha: 0.7),
                      foregroundColor: cs.onErrorContainer,
                      shape: const StadiumBorder(),
                    ),
                    child: const Text('Reject'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: busy ? null : () => _approve(item),
                    style: FilledButton.styleFrom(shape: const StadiumBorder()),
                    child: busy
                        ? const M3ExpressiveShapeLoader(
                            size: 16,
                            showContainer: false,
                            color: Colors.white,
                          )
                        : const Text('Approve'),
                  ),
                ),
              ],
            ),
          ] else if (item.status == 'rejected' &&
              item.rejectionReason.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Rejected: ${item.rejectionReason}',
              style: GoogleFonts.inter(color: cs.error, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

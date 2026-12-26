import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/delve_models.dart';
import '../../providers/delve_controller.dart';
import '../../services/platform_support.dart';
import '../../theme/m3_expressive_theme.dart';
import '../../widgets/utopia_snackbar.dart';

/// Opens a Material 3 bottom sheet to configure Delve vocabulary reminder notifications & times.
Future<void> showDelveRemindersSheet(
  BuildContext context, {
  DelveController? controller,
}) {
  final ctrl = controller ?? DelveController.instance;
  final cs = Theme.of(context).colorScheme;

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: cs.surfaceContainer,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(ctx).bottom,
      ),
      child: SafeArea(
        bottom: false,
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          minChildSize: 0.48,
          maxChildSize: 0.92,
          builder: (_, scrollController) => SingleChildScrollView(
            controller: scrollController,
            padding: EdgeInsets.fromLTRB(
              24,
              14,
              24,
              32 + MediaQuery.paddingOf(ctx).bottom,
            ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.onSurfaceVariant.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Study Reminders',
                style: GoogleFonts.inter(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.6,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Pick the daily times you want a gentle nudge to review your Delve slips.',
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  color: cs.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 20),
              DelveRemindersContent(controller: ctrl),
            ],
          ),
        ),
      ),
    ),
    ),
  );
}

/// Reusable reminder configuration card (embedded in Delve Settings & Reminders Sheet).
class DelveRemindersContent extends StatefulWidget {
  final DelveController controller;

  const DelveRemindersContent({
    super.key,
    required this.controller,
  });

  @override
  State<DelveRemindersContent> createState() => _DelveRemindersContentState();
}

class _DelveRemindersContentState extends State<DelveRemindersContent>
    with WidgetsBindingObserver {
  bool _systemPermissionsGranted = true;
  bool _sendingTest = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkSystemPermissions();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkSystemPermissions();
    }
  }

  Future<void> _checkSystemPermissions() async {
    final checker = DelveController.onCheckNotificationPermissions;
    final granted = checker != null ? await checker() : true;
    if (mounted && granted != _systemPermissionsGranted) {
      setState(() => _systemPermissionsGranted = granted);
    }
  }

  Future<TimeOfDay?> _pickTime(TimeOfDay initial) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return showTimePicker(
      context: context,
      initialTime: initial,
      builder: (ctx, child) {
        return Theme(
          data: theme.copyWith(
            colorScheme: cs,
            timePickerTheme: TimePickerThemeData(
              backgroundColor: cs.surfaceContainerHigh,
              dialBackgroundColor: cs.surfaceContainer,
              dialHandColor: cs.primary,
              hourMinuteColor: cs.surfaceContainer,
              hourMinuteTextColor: cs.onSurface,
              entryModeIconColor: cs.primary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
            ),
          ),
          child: child!,
        );
      },
    );
  }

  Future<void> _toggleMaster(bool value) async {
    HapticFeedback.selectionClick();
    if (value && PlatformSupport.supportsNotifications) {
      await DelveController.onRequestNotificationPermissions?.call();
      await _checkSystemPermissions();
    }
    await widget.controller.setRemindersEnabled(value);
  }

  Future<void> _editSlotTime(int index, DelveReminderSlot slot) async {
    final picked = await _pickTime(slot.timeOfDay);
    if (picked == null || !mounted) return;
    HapticFeedback.selectionClick();
    await widget.controller.updateReminderSlotTime(
      index,
      picked.hour,
      picked.minute,
    );
  }

  Future<void> _addCustomTime() async {
    if (widget.controller.reminderPrefs.slots.length >=
        DelveController.maxReminderSlots) {
      showUtopiaSnackBar(
        context,
        message: 'Up to ${DelveController.maxReminderSlots} daily reminder times are supported.',
        tone: UtopiaSnackBarTone.info,
      );
      return;
    }
    final picked = await _pickTime(const TimeOfDay(hour: 19, minute: 30));
    if (picked == null || !mounted) return;
    HapticFeedback.selectionClick();
    if (PlatformSupport.supportsNotifications) {
      await DelveController.onRequestNotificationPermissions?.call();
      await _checkSystemPermissions();
    }
    await widget.controller.addReminderTime(picked.hour, picked.minute);
  }

  Future<void> _applyPreset(List<DelveReminderSlot> slots) async {
    HapticFeedback.selectionClick();
    if (PlatformSupport.supportsNotifications) {
      await DelveController.onRequestNotificationPermissions?.call();
      await _checkSystemPermissions();
    }
    await widget.controller.applyReminderPreset(slots);
  }

  Future<void> _sendTestReminder() async {
    if (_sendingTest) return;
    setState(() => _sendingTest = true);
    try {
      if (!PlatformSupport.supportsNotifications) {
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Reminder times saved. Local alerts fire on Android & iOS devices.',
            tone: UtopiaSnackBarTone.info,
          );
        }
        return;
      }
      final sender = DelveController.onSendTestReminder;
      final sent = sender != null ? await sender() : false;
      await _checkSystemPermissions();
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: sent
              ? 'Test reminder sent! Tap it to jump into Delve.'
              : 'Could not trigger test notification. Check notification permissions.',
          tone: sent ? UtopiaSnackBarTone.success : UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _sendingTest = false);
    }
  }

  bool _matchesPreset(
    DelveReminderPrefs prefs,
    List<DelveReminderSlot> preset,
  ) {
    if (!prefs.enabled || prefs.slots.length != preset.length) return false;
    for (int i = 0; i < preset.length; i++) {
      final a = prefs.slots[i];
      final b = preset[i];
      if (a.hour != b.hour || a.minute != b.minute || !a.enabled) {
        return false;
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    const preset1x = [DelveReminderSlot(hour: 9, minute: 0)];
    const preset2x = [
      DelveReminderSlot(hour: 9, minute: 0),
      DelveReminderSlot(hour: 20, minute: 0),
    ];
    const preset3x = [
      DelveReminderSlot(hour: 9, minute: 0),
      DelveReminderSlot(hour: 14, minute: 0),
      DelveReminderSlot(hour: 20, minute: 0),
    ];

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final prefs = widget.controller.reminderPrefs;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!_systemPermissionsGranted &&
                PlatformSupport.supportsNotifications) ...[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: cs.errorContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Icon(Icons.notifications_off_outlined,
                        color: cs.error, size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Device notifications are off. Enable permissions so reminders arrive on time.',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          color: cs.onSurface,
                          height: 1.35,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: () async {
                        await DelveController.onRequestNotificationPermissions
                            ?.call();
                        await _checkSystemPermissions();
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: cs.error.withValues(alpha: 0.14),
                        foregroundColor: cs.error,
                        minimumSize: const Size(0, 34),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: M3Shapes.fullRadius,
                        ),
                      ),
                      child: const Text('Enable'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],

            // Master Toggle Card
            Material(
              color: cs.surfaceContainerHigh.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: SwitchListTile.adaptive(
                secondary: Icon(
                  prefs.enabled
                      ? Icons.notifications_active_rounded
                      : Icons.notifications_none_rounded,
                  color: prefs.enabled ? cs.primary : cs.onSurfaceVariant,
                ),
                title: Text(
                  'Daily study reminders',
                  style: GoogleFonts.inter(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
                subtitle: Text(
                  prefs.summaryText(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                value: prefs.enabled,
                activeTrackColor: cs.primary,
                onChanged: _toggleMaster,
              ),
            ),

            const SizedBox(height: 16),

            // Quick Cadence Presets
            Text(
              'QUICK PRESETS',
              style: GoogleFonts.robotoMono(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.0,
                color: cs.onSurfaceVariant.withValues(alpha: 0.72),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _PresetChip(
                  label: '1× Daily · 9 AM',
                  selected: _matchesPreset(prefs, preset1x),
                  onTap: () => _applyPreset(preset1x),
                ),
                _PresetChip(
                  label: '2× Daily · 9 AM & 8 PM',
                  selected: _matchesPreset(prefs, preset2x),
                  onTap: () => _applyPreset(preset2x),
                ),
                _PresetChip(
                  label: '3× Daily · 9 AM, 2 PM, 8 PM',
                  selected: _matchesPreset(prefs, preset3x),
                  onTap: () => _applyPreset(preset3x),
                ),
              ],
            ),

            const SizedBox(height: 18),

            // Individual Reminder Times
            Row(
              children: [
                Text(
                  'REMINDER TIMES',
                  style: GoogleFonts.robotoMono(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.0,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: _addCustomTime,
                  icon: const Icon(Icons.add_alarm_rounded, size: 17),
                  label: const Text('Add time'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),

            if (prefs.slots.isEmpty)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  'No reminder times yet. Tap "Add time" or pick a preset above.',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              )
            else
              Material(
                color: cs.surfaceContainerHigh.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (int i = 0; i < prefs.slots.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 1,
                          indent: 16,
                          endIndent: 16,
                          color: cs.outlineVariant.withValues(alpha: 0.25),
                        ),
                      _ReminderSlotTile(
                        slot: prefs.slots[i],
                        masterEnabled: prefs.enabled,
                        canDelete: prefs.slots.length > 1,
                        onTapTime: () => _editSlotTime(i, prefs.slots[i]),
                        onToggle: (val) {
                          HapticFeedback.selectionClick();
                          widget.controller.toggleReminderSlot(i, val);
                        },
                        onDelete: () {
                          HapticFeedback.selectionClick();
                          widget.controller.removeReminderSlot(i);
                        },
                      ),
                    ],
                  ],
                ),
              ),

            const SizedBox(height: 16),

            // Footer Actions (Test notification + platform note)
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _sendingTest ? null : _sendTestReminder,
                    icon: _sendingTest
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.notifications_outlined, size: 18),
                    label: Text(
                      _sendingTest ? 'Sending...' : 'Send test reminder',
                    ),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (!PlatformSupport.supportsNotifications) ...[
              const SizedBox(height: 10),
              Text(
                'Note: Scheduled push reminders run natively on Android and iOS. Your chosen times are saved.',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.78),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _PresetChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _PresetChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? cs.primaryContainer
                : cs.surfaceContainerHigh.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _ReminderSlotTile extends StatelessWidget {
  final DelveReminderSlot slot;
  final bool masterEnabled;
  final bool canDelete;
  final VoidCallback onTapTime;
  final ValueChanged<bool> onToggle;
  final VoidCallback onDelete;

  const _ReminderSlotTile({
    required this.slot,
    required this.masterEnabled,
    required this.canDelete,
    required this.onTapTime,
    required this.onToggle,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = masterEnabled && slot.enabled;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          InkWell(
            onTap: onTapTime,
            borderRadius: BorderRadius.circular(12),
            child: Ink(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: active
                    ? cs.primaryContainer.withValues(alpha: 0.72)
                    : cs.surfaceContainerHighest.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.schedule_rounded,
                    size: 16,
                    color: active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    slot.format12Hour(),
                    style: GoogleFonts.robotoMono(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: active
                          ? cs.onPrimaryContainer
                          : cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: GestureDetector(
              onTap: onTapTime,
              behavior: HitTestBehavior.opaque,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${slot.periodLabel} reminder',
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                  Text(
                    'Tap time to change',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (canDelete)
            IconButton(
              tooltip: 'Remove time',
              onPressed: onDelete,
              icon: Icon(
                Icons.close_rounded,
                size: 18,
                color: cs.onSurfaceVariant,
              ),
              visualDensity: VisualDensity.compact,
            ),
          Switch.adaptive(
            value: slot.enabled,
            activeTrackColor: cs.primary,
            onChanged: masterEnabled ? onToggle : null,
          ),
        ],
      ),
    );
  }
}

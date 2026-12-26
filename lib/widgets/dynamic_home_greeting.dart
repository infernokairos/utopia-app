import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/appearance_prefs.dart';

enum _NameSlot { start, middle, end }

class _GreetingSpec {
  final String id;
  final String withName;
  final String withoutName;
  final _NameSlot slot;

  const _GreetingSpec({
    required this.id,
    required this.withName,
    required this.withoutName,
    required this.slot,
  });
}

/// Generated greeting state rendered beneath the Home Utopia header.
class HomeGreetingData {
  final String id;
  final String template;
  final String name;
  final String dateLabel;

  const HomeGreetingData({
    required this.id,
    required this.template,
    required this.name,
    required this.dateLabel,
  });

  String get plainText =>
      name.isEmpty ? template : template.replaceAll('{name}', name);
}

/// Builds varied, context-aware non-AI greetings with natural name placement.
class HomeGreetingComposer {
  HomeGreetingComposer._();

  static const String _token = '{name}';

  static const List<String> _weekdays = <String>[
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  static const List<String> _shortWeekdays = <String>[
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  static const List<String> _shortMonths = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static String extractFirstName(String? rawName) {
    final trimmed = (rawName ?? '').trim();
    if (trimmed.isEmpty) return '';
    final first = trimmed.split(RegExp(r'\s+')).first;
    final cleaned = first.replaceAll(RegExp(r'^[^A-Za-z0-9]+|[^A-Za-z0-9]+$'), '');
    if (cleaned.isEmpty) return '';
    if (cleaned.length == 1) return cleaned.toUpperCase();
    return cleaned[0].toUpperCase() + cleaned.substring(1);
  }

  static String formatDateLabel(DateTime now) {
    final day = _shortWeekdays[now.weekday - 1];
    final month = _shortMonths[now.month - 1];
    return '$day, $month ${now.day}';
  }

  static HomeGreetingData generate({
    DateTime? now,
    String? rawName,
    List<String> recentIds = const <String>[],
    bool isAttendanceConnected = false,
    double? attendancePct,
    double attendanceTarget = 0.75,
    math.Random? random,
  }) {
    final current = now ?? DateTime.now();
    final rng = random ?? math.Random();
    final name = extractFirstName(rawName);
    final weekday = _weekdays[current.weekday - 1];
    final specs = _buildPool(
      hour: current.hour,
      weekdayIndex: current.weekday,
      weekday: weekday,
      isAttendanceConnected: isAttendanceConnected,
      attendancePct: attendancePct,
      attendanceTarget: attendanceTarget,
    );

    final recentSet = recentIds.toSet();
    var candidates = specs.where((s) => !recentSet.contains(s.id)).toList();
    if (candidates.isEmpty) {
      final lastId = recentIds.isNotEmpty ? recentIds.last : null;
      candidates = specs.where((s) => s.id != lastId).toList();
    }
    if (candidates.isEmpty) {
      candidates = specs;
    }

    // Prefer rotating sentence structure (start/middle/end) vs the last greeting.
    if (recentIds.isNotEmpty && name.isNotEmpty) {
      final lastId = recentIds.last;
      final lastSpec = specs.where((s) => s.id == lastId).firstOrNull;
      if (lastSpec != null) {
        final variedSlot =
            candidates.where((s) => s.slot != lastSpec.slot).toList();
        if (variedSlot.isNotEmpty) {
          candidates = variedSlot;
        }
      }
    }

    final chosen = candidates[rng.nextInt(candidates.length)];
    final rawTemplate = name.isNotEmpty ? chosen.withName : chosen.withoutName;
    final resolvedTemplate = rawTemplate.replaceAll('{weekday}', weekday);

    return HomeGreetingData(
      id: chosen.id,
      template: resolvedTemplate,
      name: name,
      dateLabel: formatDateLabel(current),
    );
  }

  static List<_GreetingSpec> _buildPool({
    required int hour,
    required int weekdayIndex,
    required String weekday,
    required bool isAttendanceConnected,
    required double? attendancePct,
    required double attendanceTarget,
  }) {
    final pool = <_GreetingSpec>[];
    final isWeekday = weekdayIndex <= DateTime.friday;

    // ── Time-of-day pools ──
    if (hour >= 5 && hour <= 7) {
      pool.addAll(const [
        _GreetingSpec(
          id: 'dawn_early_start',
          withName: '{name}, early start today.',
          withoutName: 'Early start today.',
          slot: _NameSlot.start,
        ),
        _GreetingSpec(
          id: 'dawn_quiet_hours',
          withName: 'Quiet morning hours, {name} — ease into it.',
          withoutName: 'Quiet morning hours — ease into it.',
          slot: _NameSlot.middle,
        ),
        _GreetingSpec(
          id: 'dawn_before_campus',
          withName: 'Up before the campus wakes, {name}.',
          withoutName: 'Up before the campus wakes.',
          slot: _NameSlot.end,
        ),
        _GreetingSpec(
          id: 'dawn_fresh_morning',
          withName: 'Hey {name}, fresh morning ahead.',
          withoutName: 'Fresh morning ahead.',
          slot: _NameSlot.middle,
        ),
        _GreetingSpec(
          id: 'dawn_riser',
          withName: 'Early riser mode this {weekday}, {name}?',
          withoutName: 'Early riser mode this {weekday}?',
          slot: _NameSlot.end,
        ),
      ]);
    } else if (hour >= 8 && hour <= 11) {
      pool.addAll(const [
        _GreetingSpec(
          id: 'morn_fresh_slate',
          withName: 'Fresh slate this {weekday}, {name}.',
          withoutName: 'Fresh slate this {weekday}.',
          slot: _NameSlot.end,
        ),
        _GreetingSpec(
          id: 'morn_set_pace',
          withName: '{name}, ready to set the pace?',
          withoutName: 'Ready to set the pace?',
          slot: _NameSlot.start,
        ),
        _GreetingSpec(
          id: 'morn_one_thing',
          withName: 'Morning, {name} — one solid thing first.',
          withoutName: 'Morning — one solid thing first.',
          slot: _NameSlot.middle,
        ),
        _GreetingSpec(
          id: 'morn_coffee',
          withName: 'Hey {name}, hope the morning started light.',
          withoutName: 'Hope the morning started light.',
          slot: _NameSlot.middle,
        ),
        _GreetingSpec(
          id: 'morn_make_yours',
          withName: 'Another {weekday} morning, {name} — make it yours.',
          withoutName: 'Another {weekday} morning — make it yours.',
          slot: _NameSlot.middle,
        ),
        _GreetingSpec(
          id: 'morn_steady',
          withName: 'No rush today, {name}, just steady progress.',
          withoutName: 'No rush today — just steady progress.',
          slot: _NameSlot.middle,
        ),
        _GreetingSpec(
          id: 'morn_clean_start',
          withName: 'Clean start ahead, {name}.',
          withoutName: 'Clean start ahead.',
          slot: _NameSlot.end,
        ),
      ]);
    } else if (hour >= 12 && hour <= 13) {
      pool.addAll(const [
        _GreetingSpec(
          id: 'noon_halfway',
          withName: 'Halfway through {weekday}, {name}.',
          withoutName: 'Halfway through {weekday}.',
          slot: _NameSlot.end,
        ),
        _GreetingSpec(
          id: 'noon_breather',
          withName: '{name}, take a breather before the next push.',
          withoutName: 'Take a breather before the next push.',
          slot: _NameSlot.start,
        ),
        _GreetingSpec(
          id: 'noon_checkin',
          withName: 'Midday check-in — how’s {weekday}, {name}?',
          withoutName: 'Midday check-in — how’s {weekday} going?',
          slot: _NameSlot.end,
        ),
        _GreetingSpec(
          id: 'noon_momentum',
          withName: 'Hey {name}, keeping momentum through noon?',
          withoutName: 'Keeping momentum through noon?',
          slot: _NameSlot.middle,
        ),
        _GreetingSpec(
          id: 'noon_solid',
          withName: 'Solid morning behind you, {name}.',
          withoutName: 'Solid morning behind you.',
          slot: _NameSlot.end,
        ),
      ]);
    } else if (hour >= 14 && hour <= 16) {
      pool.addAll(const [
        _GreetingSpec(
          id: 'aft_steady',
          withName: 'Steady through the afternoon, {name}.',
          withoutName: 'Steady through the afternoon.',
          slot: _NameSlot.end,
        ),
        _GreetingSpec(
          id: 'aft_lock_in',
          withName: '{name}, lock in for the home stretch.',
          withoutName: 'Lock in for the home stretch.',
          slot: _NameSlot.start,
        ),
        _GreetingSpec(
          id: 'aft_pace_check',
          withName: 'Afternoon check-in — doing alright, {name}?',
          withoutName: 'Afternoon check-in — doing alright?',
          slot: _NameSlot.end,
        ),
        _GreetingSpec(
          id: 'aft_smooth',
          withName: 'Hey {name}, smooth sailing from here.',
          withoutName: 'Smooth sailing from here.',
          slot: _NameSlot.middle,
        ),
        _GreetingSpec(
          id: 'aft_rhythm',
          withName: 'Keep the rhythm going this {weekday}, {name}.',
          withoutName: 'Keep the rhythm going this {weekday}.',
          slot: _NameSlot.end,
        ),
        _GreetingSpec(
          id: 'aft_finish_clean',
          withName: '{name}, finish the afternoon clean.',
          withoutName: 'Finish the afternoon clean.',
          slot: _NameSlot.start,
        ),
      ]);
    } else if (hour >= 17 && hour <= 19) {
      if (hour == 17) {
        pool.add(
          const _GreetingSpec(
            id: 'eve_golden',
            withName: 'Golden hour check-in, {name}.',
            withoutName: 'Golden hour check-in.',
            slot: _NameSlot.end,
          ),
        );
      }
      pool.addAll(const [
        _GreetingSpec(
          id: 'eve_quiet',
          withName: '{name}, quiet {weekday} evening ahead.',
          withoutName: 'Quiet {weekday} evening ahead.',
          slot: _NameSlot.start,
        ),
        _GreetingSpec(
          id: 'eve_wrapping_up',
          withName: 'Wrapping up {weekday} strong, {name}?',
          withoutName: 'Wrapping up {weekday} strong?',
          slot: _NameSlot.end,
        ),
        _GreetingSpec(
          id: 'eve_shift_gears',
          withName: 'Hey {name}, time to shift gears.',
          withoutName: 'Time to shift gears.',
          slot: _NameSlot.middle,
        ),
        _GreetingSpec(
          id: 'eve_winding_down',
          withName: 'Day’s winding down nicely, {name}.',
          withoutName: 'Day’s winding down nicely.',
          slot: _NameSlot.end,
        ),
        _GreetingSpec(
          id: 'eve_ease_in',
          withName: 'Ease into the evening, {name}.',
          withoutName: 'Ease into the evening.',
          slot: _NameSlot.end,
        ),
        _GreetingSpec(
          id: 'eve_earned_slow',
          withName: '{name}, you earned a slower evening.',
          withoutName: 'You earned a slower evening.',
          slot: _NameSlot.start,
        ),
      ]);
    } else {
      // Night (20:00 – 04:59)
      if (hour >= 20 && hour <= 23) {
        pool.addAll(const [
          _GreetingSpec(
            id: 'night_hope_good_day',
            withName: '{name}, hope {weekday} treated you well.',
            withoutName: 'Hope {weekday} treated you well.',
            slot: _NameSlot.start,
          ),
          _GreetingSpec(
            id: 'night_unwinding',
            withName: 'Unwinding for the night, {name}?',
            withoutName: 'Unwinding for the night?',
            slot: _NameSlot.end,
          ),
          _GreetingSpec(
            id: 'night_calm_end',
            withName: 'Calm end to {weekday}, {name}.',
            withoutName: 'Calm end to {weekday}.',
            slot: _NameSlot.end,
          ),
        ]);
      } else {
        pool.addAll(const [
          _GreetingSpec(
            id: 'night_late_focus',
            withName: 'Late-night focus, {name}, or calling it a day?',
            withoutName: 'Late-night focus, or calling it a day?',
            slot: _NameSlot.middle,
          ),
          _GreetingSpec(
            id: 'night_owl',
            withName: 'Night owl mode, {name}.',
            withoutName: 'Night owl mode.',
            slot: _NameSlot.end,
          ),
        ]);
      }
      pool.addAll(const [
        _GreetingSpec(
          id: 'night_quiet_hours',
          withName: 'Quiet hours suit you, {name}.',
          withoutName: 'Quiet hours suit you.',
          slot: _NameSlot.end,
        ),
        _GreetingSpec(
          id: 'night_rest_too',
          withName: '{name}, don’t forget to rest too.',
          withoutName: 'Don’t forget to rest too.',
          slot: _NameSlot.start,
        ),
        _GreetingSpec(
          id: 'night_wrap_when_ready',
          withName: 'Hey {name}, wrap it up when you’re ready.',
          withoutName: 'Wrap it up when you’re ready.',
          slot: _NameSlot.middle,
        ),
      ]);
    }

    // ── Day-of-week flavor (only at natural hours) ──
    if (weekdayIndex == DateTime.monday && hour >= 6 && hour <= 15) {
      pool.addAll(const [
        _GreetingSpec(
          id: 'day_mon_clock',
          withName: 'New week on the clock, {name}.',
          withoutName: 'New week on the clock.',
          slot: _NameSlot.end,
        ),
        _GreetingSpec(
          id: 'day_mon_tone',
          withName: '{name}, set a calm tone for Monday.',
          withoutName: 'Set a calm tone for Monday.',
          slot: _NameSlot.start,
        ),
      ]);
    } else if (weekdayIndex >= DateTime.tuesday &&
        weekdayIndex <= DateTime.thursday &&
        hour >= 7 &&
        hour <= 19) {
      pool.addAll(const [
        _GreetingSpec(
          id: 'day_mid_rhythm',
          withName: 'Midweek rhythm looks steady, {name}.',
          withoutName: 'Midweek rhythm looks steady.',
          slot: _NameSlot.end,
        ),
        _GreetingSpec(
          id: 'day_mid_flow',
          withName: '{name}, keeping a clean {weekday} flow.',
          withoutName: 'Keeping a clean {weekday} flow.',
          slot: _NameSlot.start,
        ),
      ]);
    } else if (weekdayIndex == DateTime.friday && hour >= 7 && hour <= 21) {
      pool.add(
        const _GreetingSpec(
          id: 'day_fri_made_it',
          withName: 'Made it to Friday, {name}.',
          withoutName: 'Made it to Friday.',
          slot: _NameSlot.end,
        ),
      );
      if (hour <= 18) {
        pool.add(
          const _GreetingSpec(
            id: 'day_fri_stretch',
            withName: '{name}, one last stretch to the weekend.',
            withoutName: 'One last stretch to the weekend.',
            slot: _NameSlot.start,
          ),
        );
      }
    } else if (!isWeekday && hour >= 7 && hour <= 21) {
      pool.addAll(const [
        _GreetingSpec(
          id: 'day_wknd_zero_rush',
          withName: 'Zero rush this {weekday}, {name}.',
          withoutName: 'Zero rush this {weekday}.',
          slot: _NameSlot.end,
        ),
        _GreetingSpec(
          id: 'day_wknd_own_speed',
          withName: '{name}, take {weekday} at your own speed.',
          withoutName: 'Take {weekday} at your own speed.',
          slot: _NameSlot.start,
        ),
      ]);
    }

    // ── Subtle attendance-aware lines (only when sensible for time & day) ──
    if (isAttendanceConnected && attendancePct != null) {
      final pctText = attendancePct.toStringAsFixed(0);
      final targetPct = (attendanceTarget * 100).round();
      if (attendancePct >= targetPct + 5 && hour >= 6 && hour <= 21) {
        pool.addAll([
          _GreetingSpec(
            id: 'att_cushion',
            withName: 'Sitting comfortable at $pctText%, {name}.',
            withoutName: 'Sitting comfortable at $pctText%.',
            slot: _NameSlot.end,
          ),
          _GreetingSpec(
            id: 'att_room',
            withName: '{name}, $pctText% gives you easy breathing room.',
            withoutName: '$pctText% gives you easy breathing room.',
            slot: _NameSlot.start,
          ),
        ]);
      } else if (attendancePct >= targetPct && hour >= 6 && hour <= 21) {
        pool.add(
          _GreetingSpec(
            id: 'att_above',
            withName: 'Right above target at $pctText%, {name}.',
            withoutName: 'Right above target at $pctText%.',
            slot: _NameSlot.end,
          ),
        );
      } else if (attendancePct < targetPct &&
          isWeekday &&
          hour >= 6 &&
          hour <= 15) {
        pool.add(
          const _GreetingSpec(
            id: 'att_watch',
            withName: 'Hey {name}, keep an eye on classes today.',
            withoutName: 'Keep an eye on classes today.',
            slot: _NameSlot.middle,
          ),
        );
      }
    }

    return pool;
  }

  /// Splits [data.template] around `{name}` so the user's name can be styled distinctly.
  static List<InlineSpan> buildSpans(
    HomeGreetingData data, {
    required TextStyle baseStyle,
    required TextStyle nameStyle,
  }) {
    if (data.name.isEmpty || !data.template.contains(_token)) {
      return <InlineSpan>[TextSpan(text: data.plainText, style: baseStyle)];
    }

    final parts = data.template.split(_token);
    final spans = <InlineSpan>[];
    for (int i = 0; i < parts.length; i++) {
      if (parts[i].isNotEmpty) {
        spans.add(TextSpan(text: parts[i], style: baseStyle));
      }
      if (i < parts.length - 1) {
        spans.add(TextSpan(text: data.name, style: nameStyle));
      }
    }
    return spans;
  }
}

/// Minimal two-weight dynamic greeting block shown below the Utopia header.
class DynamicHomeGreeting extends StatelessWidget {
  final HomeGreetingData data;
  final VoidCallback? onTap;

  const DynamicHomeGreeting({
    super.key,
    required this.data,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppearancePrefs.revisionNotifier,
      builder: (context, _) {
        final greetingStyle = AppearancePrefs.greetingStyleNotifier.value;
        if (greetingStyle == HomeGreetingStyle.hidden) {
          return const SizedBox.shrink();
        }

        final cs = Theme.of(context).colorScheme;
        final baseStyle = AppearancePrefs.uiStyle(
          fontSize: 17.5,
          fontWeight: FontWeight.w400,
          letterSpacing: -0.25,
          height: 1.32,
          color: cs.onSurfaceVariant,
        );
        final nameStyle = AppearancePrefs.uiStyle(
          fontSize: 17.5,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          height: 1.32,
          color: cs.onSurface,
        );

        final effectiveData = switch (greetingStyle) {
          HomeGreetingStyle.dynamic => data,
          HomeGreetingStyle.minimal => HomeGreetingData(
            id: 'minimal_${data.name}',
            template: data.name.isNotEmpty ? 'Hey {name}.' : 'Ready.',
            name: data.name,
            dateLabel: data.dateLabel,
          ),
          HomeGreetingStyle.custom => () {
            final customText =
                AppearancePrefs.customGreetingTextNotifier.value.trim();
            return HomeGreetingData(
              id: 'custom_$customText',
              template: customText.isNotEmpty
                  ? customText
                  : kCuratedPersonalLines.first,
              name: '',
              dateLabel: data.dateLabel,
            );
          }(),
          HomeGreetingStyle.hidden => data,
        };

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: greetingStyle == HomeGreetingStyle.dynamic ? onTap : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                effectiveData.dateLabel,
                style: AppearancePrefs.uiStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.2,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.72),
                ),
              ),
              const SizedBox(height: 3),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) {
                  return FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.08),
                        end: Offset.zero,
                      ).animate(anim),
                      child: child,
                    ),
                  );
                },
                child: Align(
                  key: ValueKey<String>(
                    '${effectiveData.id}:${effectiveData.name}',
                  ),
                  alignment: Alignment.centerLeft,
                  child: Text.rich(
                    TextSpan(
                      children: HomeGreetingComposer.buildSpans(
                        effectiveData,
                        baseStyle: baseStyle,
                        nameStyle: nameStyle,
                      ),
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

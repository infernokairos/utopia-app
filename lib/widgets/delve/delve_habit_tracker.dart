import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/delve_models.dart';
import '../../providers/delve_controller.dart';

/// Weekly Deck Completion Habit Tracker; tapping opens the full monthly calendar.
class DelveHabitTrackerSection extends StatelessWidget {
  final DelveController controller;

  const DelveHabitTrackerSection({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final state = controller.state;
    final achievedDates = state.achievedDates;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final monday = today.subtract(Duration(days: today.weekday - 1));
    const dayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    final doneToday = achievedDates.contains(ActiveStudySession.dateKey(today));

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => showDelveHabitCalendarDialog(
          context,
          controller: controller,
        ),
        borderRadius: BorderRadius.circular(22),
        child: Ink(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: colorScheme.delveToneSecondary(0.24),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    doneToday
                        ? Icons.verified_rounded
                        : Icons.local_fire_department_rounded,
                    size: 20,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Deck Habit',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${state.streakDays}d streak • ${achievedDates.length} achieved',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    Icons.calendar_month_outlined,
                    size: 18,
                    color: colorScheme.primary,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: List.generate(7, (idx) {
                  final d = monday.add(Duration(days: idx));
                  final k = ActiveStudySession.dateKey(d);
                  final done = achievedDates.contains(k);
                  final isToday = idx == today.weekday - 1;
                  final isFuture = d.isAfter(today);

                  return Expanded(
                    child: Container(
                      height: 32,
                      margin: EdgeInsets.only(right: idx < 6 ? 6 : 0),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: done
                            ? colorScheme.primary
                            : colorScheme.surfaceContainerHighest
                                .withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(10),
                        border: isToday && !done
                            ? Border.all(
                                color: colorScheme.primary,
                                width: 1.3,
                              )
                            : null,
                      ),
                      child: Text(
                        dayLetters[idx],
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: done
                              ? colorScheme.onPrimary
                              : (isFuture
                                  ? colorScheme.onSurfaceVariant
                                      .withValues(alpha: 0.4)
                                  : colorScheme.onSurfaceVariant),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void showDelveHabitCalendarDialog(
  BuildContext context, {
  required DelveController controller,
}) {
  showDialog(
    context: context,
    builder: (ctx) => _DelveHabitCalendarDialog(controller: controller),
  );
}

class _DelveHabitCalendarDialog extends StatefulWidget {
  final DelveController controller;

  const _DelveHabitCalendarDialog({required this.controller});

  @override
  State<_DelveHabitCalendarDialog> createState() =>
      _DelveHabitCalendarDialogState();
}

class _DelveHabitCalendarDialogState extends State<_DelveHabitCalendarDialog> {
  late DateTime _selectedMonth;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedMonth = DateTime(now.year, now.month);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final state = widget.controller.state;
    final achievedDates = state.achievedDates;
    final accent = colorScheme.primary;
    final totalAchieved = achievedDates.length;

    return Dialog(
      backgroundColor: colorScheme.delveToneSurface(0.08),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    margin: const EdgeInsets.only(right: 10),
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      'Deck Completion',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _monthYearLabel(_selectedMonth),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded, size: 20),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() {
                      _selectedMonth = DateTime(
                        _selectedMonth.year,
                        _selectedMonth.month - 1,
                      );
                    }),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right_rounded, size: 20),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() {
                      _selectedMonth = DateTime(
                        _selectedMonth.year,
                        _selectedMonth.month + 1,
                      );
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _buildCalendarGrid(context, achievedDates, accent),
              const SizedBox(height: 18),
              Row(
                children: [
                  Icon(Icons.verified_outlined, size: 16, color: accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '$totalAchieved ${totalAchieved == 1 ? 'day' : 'days'} achieved • ${state.streakDays}d streak',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: accent,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCalendarGrid(
      BuildContext context, Set<String> achievedDates, Color accent) {
    final colorScheme = Theme.of(context).colorScheme;
    final daysInMonth =
        DateTime(_selectedMonth.year, _selectedMonth.month + 1, 0).day;
    final firstWeekday =
        DateTime(_selectedMonth.year, _selectedMonth.month, 1).weekday;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    const weekdays = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

    return Column(
      children: [
        Row(
          children: [
            for (final w in weekdays)
              Expanded(
                child: Center(
                  child: Text(
                    w,
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: 42,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            mainAxisSpacing: 5,
            crossAxisSpacing: 5,
            childAspectRatio: 1.0,
          ),
          itemBuilder: (context, index) {
            final dayOffset = index - (firstWeekday - 1);
            if (dayOffset < 0 || dayOffset >= daysInMonth) {
              return const SizedBox.shrink();
            }

            final dayNumber = dayOffset + 1;
            final date =
                DateTime(_selectedMonth.year, _selectedMonth.month, dayNumber);
            final key = ActiveStudySession.dateKey(date);
            final isDone = achievedDates.contains(key);
            final isToday = date.isAtSameMomentAs(today);
            final isFuture = date.isAfter(today);

            final bgColor = isDone
                ? accent
                : colorScheme.surfaceContainerHighest.withValues(alpha: 0.45);
            final textColor = isDone
                ? colorScheme.onPrimary
                : (isFuture
                    ? colorScheme.onSurfaceVariant.withValues(alpha: 0.35)
                    : colorScheme.onSurface);

            return Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(8),
                border: isToday ? Border.all(color: accent, width: 1.5) : null,
              ),
              child: Text(
                '$dayNumber',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight:
                      isToday || isDone ? FontWeight.w700 : FontWeight.w500,
                  color: textColor,
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  String _monthYearLabel(DateTime dt) {
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return '${months[dt.month - 1]} ${dt.year}';
  }
}

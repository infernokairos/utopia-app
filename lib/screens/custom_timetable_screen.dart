import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../models/user_timetable.dart';
import '../services/google_icon_service.dart';
import '../services/user_timetable_service.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/timetable_widgets.dart';
import '../widgets/utopia_snackbar.dart';

class CustomTimetableScreen extends StatefulWidget {
  final UserTimetable? initialTimetable;
  final List<String>? initialAttendanceSubjectsOverride;
  final bool createNew;
  final bool isFork;
  final bool isAiImport;
  final String? editingPublicId;
  final String? editingPublicTitle;
  final String? editingPublicSectionTag;

  const CustomTimetableScreen({
    super.key,
    this.initialTimetable,
    this.initialAttendanceSubjectsOverride,
    this.createNew = false,
    this.isFork = false,
    this.isAiImport = false,
    this.editingPublicId,
    this.editingPublicTitle,
    this.editingPublicSectionTag,
  });

  @override
  State<CustomTimetableScreen> createState() => _CustomTimetableScreenState();
}

class _CustomTimetableScreenState extends State<CustomTimetableScreen>
    with SingleTickerProviderStateMixin {
  static const List<TimetablePeriod> _defaultPeriods = [
    TimetablePeriod(period: 1, start: '09:30 AM', end: '10:20 AM'),
    TimetablePeriod(period: 2, start: '10:20 AM', end: '11:10 AM'),
    TimetablePeriod(period: 3, start: '11:10 AM', end: '12:00 PM'),
    TimetablePeriod(period: 4, start: '12:00 PM', end: '01:00 PM'),
    TimetablePeriod(period: 5, start: '01:00 PM', end: '01:50 PM'),
    TimetablePeriod(period: 6, start: '01:50 PM', end: '02:40 PM'),
    TimetablePeriod(period: 7, start: '02:40 PM', end: '03:30 PM'),
    TimetablePeriod(period: 8, start: '03:30 PM', end: '04:20 PM'),
  ];

  late final TabController _tabController;
  final Map<String, List<String>> _slotsByDay = {};
  List<TimetablePeriod> _periods = [];
  Map<String, TimetableSubjectMeta> _subjectMeta = {};
  List<String> _attendanceSubjects = [];
  final List<String> _customSubjects = [];

  String _title = '';
  String? _localId;
  String? _existingPublicId;
  bool _isPublic = false;
  String? _forkedFromId;
  String? _forkedFromTitle;
  String? _forkedFromAuthor;
  bool _mergeSamePeriods = true;
  late String _editingPublicSectionTag =
      (widget.editingPublicSectionTag ?? '').trim();
  int _activePeriodIndex = 0;

  bool get _isEditingPublished =>
      (widget.editingPublicId ?? '').trim().isNotEmpty;
  bool _loading = true;
  bool _saving = false;

  String get _currentDay => kTimetableDayKeys[_tabController.index];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: kTimetableDayKeys.length, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging && mounted) {
        setState(() {
          if (_activePeriodIndex >= _periods.length) {
            _activePeriodIndex = 0;
          }
        });
      }
    });
    unawaited(GoogleIconService.instance.ensureInitialized());
    _loadInitialData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _applyTimetableIntoEditor(UserTimetable timetable) async {
    _periods = List.from(timetable.periods);
    _subjectMeta = Map.from(timetable.subjectMeta);
    _title = (widget.editingPublicTitle ?? '').trim().isNotEmpty
        ? widget.editingPublicTitle!.trim()
        : timetable.title;
    _localId = widget.createNew || widget.isFork ? null : timetable.localId;
    _existingPublicId = widget.editingPublicId ?? timetable.publicId;
    _isPublic = timetable.isPublic;
    _forkedFromId = timetable.forkedFromId;
    _forkedFromTitle = timetable.forkedFromTitle;
    _forkedFromAuthor = timetable.forkedFromAuthor;
    _mergeSamePeriods = timetable.mergeSamePeriods;
    _customSubjects.clear();

    for (final day in kTimetableDayKeys) {
      final dayData = timetable.week.firstWhere(
        (d) => d.day.toLowerCase().startsWith(day.toLowerCase()),
        orElse: () => TimetableDay(day: day, slots: const []),
      );
      final list = <String>[];
      for (int i = 0; i < _periods.length; i++) {
        final slotText = i < dayData.slots.length ? dayData.slots[i].trim() : '';
        list.add(slotText);
        if (slotText.isNotEmpty && slotText.toLowerCase() != 'free') {
          _registerCustomSubjectIfNew(slotText);
        }
      }
      _slotsByDay[day] = list;
    }
    for (final key in _subjectMeta.keys) {
      _registerCustomSubjectIfNew(key);
    }
    _activePeriodIndex = 0;
  }

  Future<void> _loadInitialData() async {
    final results = await Future.wait([
      widget.createNew
          ? Future.value(null)
          : (widget.initialTimetable != null
              ? Future.value(widget.initialTimetable)
              : UserTimetableService.getTimetable()),
      widget.initialAttendanceSubjectsOverride != null
          ? Future.value(widget.initialAttendanceSubjectsOverride!)
          : UserTimetableService.fetchAttendanceSubjectNames(),
    ]);

    final timetable = results[0] as UserTimetable?;
    _attendanceSubjects = results[1] as List<String>;

    if (timetable != null && timetable.periods.isNotEmpty) {
      await _applyTimetableIntoEditor(timetable);
    } else {
      _periods = List.from(_defaultPeriods);
      for (final day in kTimetableDayKeys) {
        _slotsByDay[day] = List.filled(_periods.length, '', growable: true);
      }
    }

    if (mounted) {
      setState(() => _loading = false);
    }
  }

  Future<void> _openAiImportInBuilder() async {
    final parsed = await showAiTimetableImportSheet(
      context,
      attendanceSubjects: _attendanceSubjects,
    );
    if (parsed == null || !mounted) return;
    setState(() {
      _applyTimetableIntoEditor(parsed);
    });
  }

  void _registerCustomSubjectIfNew(String subject) {
    final clean = subject.trim();
    if (clean.isEmpty) return;
    final lower = clean.toLowerCase();
    if (_attendanceSubjects.any((a) => a.toLowerCase() == lower)) return;
    if (_customSubjects.any((c) => c.toLowerCase() == lower)) return;
    _customSubjects.add(clean);
  }

  List<String> get _allSubjects {
    final result = <String>[];
    final seen = <String>{};
    for (final s in [..._attendanceSubjects, ..._customSubjects]) {
      final clean = s.trim();
      if (clean.isEmpty) continue;
      if (seen.add(clean.toLowerCase())) result.add(clean);
    }
    return result;
  }

  TimetableSubjectMeta? _metaFor(String subject) {
    final clean = subject.trim();
    if (clean.isEmpty) return null;
    if (_subjectMeta.containsKey(clean)) return _subjectMeta[clean];
    final lower = clean.toLowerCase();
    for (final entry in _subjectMeta.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return null;
  }

  Color _colorFor(String subject) => resolveTimetableSubjectColor(
        subject,
        overrideColorValue: _metaFor(subject)?.colorValue,
      );

  String _displayFor(String subject) =>
      _metaFor(subject)?.displayName(subject) ?? subject;

  IconData? _iconFor(String subject) =>
      resolveTimetableSubjectIcon(_metaFor(subject)?.iconKey);

  String? _googleIconIdFor(String subject) =>
      _metaFor(subject)?.resolvedGoogleIconId;

  bool _hasAnyIcon(String subject) =>
      _googleIconIdFor(subject) != null || _iconFor(subject) != null;

  void _autoSaveLocally() {
    if (widget.initialAttendanceSubjectsOverride != null ||
        _isEditingPublished ||
        widget.createNew ||
        widget.isFork ||
        widget.isAiImport ||
        widget.initialTimetable == null ||
        !widget.initialTimetable!.userConfirmed) {
      return;
    }
    unawaited(UserTimetableService.saveLocalTimetable(_buildTimetableObject()));
  }

  // ── Quick Assign & Auto-Advance ──

  void _assignToActiveSlot(String subject) {
    HapticFeedback.selectionClick();
    final day = _currentDay;
    final slots = _slotsByDay[day]!;
    if (_activePeriodIndex < 0 || _activePeriodIndex >= slots.length) {
      _activePeriodIndex = 0;
    }
    setState(() {
      slots[_activePeriodIndex] = subject;
      if (_activePeriodIndex + 1 < slots.length) {
        _activePeriodIndex++;
      }
    });
    _autoSaveLocally();
  }

  Future<void> _openCreateSubjectSheet() async {
    final result = await showSubjectStyleSheet(
      context: context,
      attendanceSubjects: _attendanceSubjects,
      allowRename: true,
    );
    if (result == null || result.deleted || !mounted) return;
    setState(() {
      _registerCustomSubjectIfNew(result.canonicalName);
      _subjectMeta[result.canonicalName] = result.meta;
    });
    _assignToActiveSlot(result.canonicalName);
  }

  Future<void> _customizeSubject(String subjectName) async {
    final isAttendance = _attendanceSubjects.any(
      (s) => s.toLowerCase() == subjectName.toLowerCase(),
    );
    final result = await showSubjectStyleSheet(
      context: context,
      initialName: subjectName,
      initialMeta: _metaFor(subjectName),
      attendanceSubjects: _attendanceSubjects,
      allowRename: !isAttendance,
    );
    if (result == null || result.deleted || !mounted) return;
    setState(() {
      if (result.canonicalName.toLowerCase() != subjectName.toLowerCase()) {
        _subjectMeta.remove(subjectName);
        _renameSubjectAcrossSlots(subjectName, result.canonicalName);
      }
      _subjectMeta[result.canonicalName] = result.meta;
    });
    _autoSaveLocally();
  }

  void _renameSubjectAcrossSlots(String oldName, String newName) {
    final oldLower = oldName.trim().toLowerCase();
    for (final day in kTimetableDayKeys) {
      final list = _slotsByDay[day];
      if (list == null) continue;
      for (int i = 0; i < list.length; i++) {
        if (list[i].trim().toLowerCase() == oldLower) {
          list[i] = newName;
        }
      }
    }
    _customSubjects.removeWhere((s) => s.toLowerCase() == oldLower);
    _registerCustomSubjectIfNew(newName);
  }

  // ── Period Timing Helpers ──

  TimeOfDay _parseTimeOfDay(String raw, TimeOfDay fallback) {
    final mins = parseTimetableMinutes(raw);
    if (mins == null) return fallback;
    return TimeOfDay(hour: mins ~/ 60, minute: mins % 60);
  }

  String _formatTimeOfDay(TimeOfDay time) {
    final hourOfPeriod = time.hourOfPeriod == 0 ? 12 : time.hourOfPeriod;
    final hourStr = hourOfPeriod.toString().padLeft(2, '0');
    final minuteStr = time.minute.toString().padLeft(2, '0');
    final periodStr = time.period == DayPeriod.am ? 'AM' : 'PM';
    return '$hourStr:$minuteStr $periodStr';
  }

  Future<void> _editPeriodTimeSheet(int periodIndex) async {
    final ui = TimetableUiColors.of(context);
    var start = _parseTimeOfDay(
      _periods[periodIndex].start,
      TimeOfDay(hour: (9 + periodIndex) % 24, minute: 30),
    );
    var end = _parseTimeOfDay(
      _periods[periodIndex].end,
      TimeOfDay(hour: (10 + periodIndex) % 24, minute: 20),
    );

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final startMins = start.hour * 60 + start.minute;
          final endMins = end.hour * 60 + end.minute;
          final dur = endMins > startMins ? endMins - startMins : 50;

          void applyDuration(int mins) {
            final nextEnd = (startMins + mins) % (24 * 60);
            setModalState(() {
              end = TimeOfDay(hour: nextEnd ~/ 60, minute: nextEnd % 60);
            });
          }

          return Container(
            padding: EdgeInsets.fromLTRB(
              22,
              20,
              22,
              MediaQuery.of(ctx).padding.bottom + 20,
            ),
            decoration: BoxDecoration(
              color: ui.surfaceElevated,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(26)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'P${periodIndex + 1} Time',
                  style: GoogleFonts.inter(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: ui.text,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: _TimeBoxButton(
                        ui: ui,
                        label: 'Start',
                        value: _formatTimeOfDay(start),
                        onTap: () async {
                          final prevStartM = start.hour * 60 + start.minute;
                          final prevEndM = end.hour * 60 + end.minute;
                          final prevDur =
                              prevEndM > prevStartM ? (prevEndM - prevStartM) : 50;
                          final picked = await showTimePicker(
                            context: ctx,
                            initialTime: start,
                          );
                          if (picked != null) {
                            final nextStartM = picked.hour * 60 + picked.minute;
                            setModalState(() {
                              start = picked;
                              if ((end.hour * 60 + end.minute) <= nextStartM) {
                                final shifted = (nextStartM + prevDur) % (24 * 60);
                                end = TimeOfDay(
                                  hour: shifted ~/ 60,
                                  minute: shifted % 60,
                                );
                              }
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _TimeBoxButton(
                        ui: ui,
                        label: 'End',
                        value: _formatTimeOfDay(end),
                        onTap: () async {
                          final picked = await showTimePicker(
                            context: ctx,
                            initialTime: end,
                          );
                          if (picked != null) {
                            setModalState(() => end = picked);
                          }
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final preset in [45, 50, 60, 100, 120])
                      ChoiceChip(
                        selected: dur == preset,
                        label: Text(
                          formatDurationCompact(preset),
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        onSelected: (_) => applyDuration(preset),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: ui.accent,
                      foregroundColor: ui.onAccent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () {
                      setState(() {
                        _periods[periodIndex] = TimetablePeriod(
                          period: periodIndex + 1,
                          start: _formatTimeOfDay(start),
                          end: _formatTimeOfDay(end),
                        );
                      });
                      _autoSaveLocally();
                      Navigator.pop(ctx);
                    },
                    child: Text(
                      'Done',
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _addPeriod() {
    setState(() {
      final nextNum = _periods.length + 1;
      var start = '04:20 PM';
      var end = '05:10 PM';
      if (_periods.isNotEmpty) {
        start = _periods.last.end.isNotEmpty ? _periods.last.end : '04:20 PM';
        final lastEnd = parseTimetableMinutes(start) ?? (16 * 60 + 20);
        final endMins = (lastEnd + 50) % (24 * 60);
        end = _formatTimeOfDay(
          TimeOfDay(hour: endMins ~/ 60, minute: endMins % 60),
        );
      }
      _periods.add(TimetablePeriod(period: nextNum, start: start, end: end));
      for (final day in kTimetableDayKeys) {
        _slotsByDay[day] ??= [];
        _slotsByDay[day]!.add('');
      }
      _activePeriodIndex = _periods.length - 1;
    });
    _autoSaveLocally();
  }

  void _removeLastPeriod() {
    if (_periods.length <= 1) return;
    setState(() {
      final removeIdx = _periods.length - 1;
      _periods.removeAt(removeIdx);
      for (final day in kTimetableDayKeys) {
        final list = _slotsByDay[day];
        if (list != null && removeIdx < list.length) {
          list.removeAt(removeIdx);
        }
      }
      if (_activePeriodIndex >= _periods.length) {
        _activePeriodIndex = _periods.length - 1;
      }
    });
    _autoSaveLocally();
  }

  void _copyDayToAll(String currentDay) {
    final source = _slotsByDay[currentDay];
    if (source == null) return;
    setState(() {
      for (final day in kTimetableDayKeys) {
        if (day == currentDay) continue;
        _slotsByDay[day] = List.from(source);
      }
    });
    _autoSaveLocally();
    showUtopiaSnackBar(
      context,
      message: 'Copied $currentDay to all days',
      tone: UtopiaSnackBarTone.success,
    );
  }

  void _clearDay(String currentDay) {
    setState(() {
      _slotsByDay[currentDay] = List.filled(_periods.length, '', growable: true);
      _activePeriodIndex = 0;
    });
    _autoSaveLocally();
  }

  void _showBatchNicknamesSheet() {
    final ui = TimetableUiColors.of(context);
    final subjects = _allSubjects;
    if (subjects.isEmpty) {
      _openCreateSubjectSheet();
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.65,
        minChildSize: 0.4,
        maxChildSize: 0.9,
        expand: false,
        builder: (ctx, scrollCtrl) => Container(
          decoration: BoxDecoration(
            color: ui.surfaceElevated,
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                child: Row(
                  children: [
                    Text(
                      'Nicknames & Colors',
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: ui.text,
                      ),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _openCreateSubjectSheet();
                      },
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('New'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.separated(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  itemCount: subjects.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (ctx, i) {
                    final s = subjects[i];
                    final color = _colorFor(s);
                    final display = _displayFor(s);
                    return Material(
                      color: ui.surface,
                      borderRadius: BorderRadius.circular(14),
                      child: ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        leading: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: _hasAnyIcon(s)
                              ? Center(
                                  child: TimetableSubjectIconWidget(
                                    googleIconId: _googleIconIdFor(s),
                                    fallbackIcon:
                                        _iconFor(s) ?? Icons.menu_book_rounded,
                                    size: 17,
                                    color: Colors.white,
                                  ),
                                )
                              : null,
                        ),
                        title: Text(
                          display,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w700,
                            color: ui.text,
                          ),
                        ),
                        subtitle: display.toLowerCase() != s.toLowerCase()
                            ? Text(
                                s,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  color: ui.textMuted,
                                ),
                              )
                            : null,
                        trailing: Icon(
                          Icons.edit_rounded,
                          size: 17,
                          color: ui.textMuted,
                        ),
                        onTap: () async {
                          Navigator.pop(ctx);
                          await _customizeSubject(s);
                        },
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  UserTimetable _buildTimetableObject() {
    final week = <TimetableDay>[
      for (final day in kTimetableDayKeys)
        TimetableDay(
          day: day,
          slots: List<String>.from(_slotsByDay[day] ?? const []),
        ),
    ];
    return UserTimetable(
      periods: _periods,
      week: week,
      subjectMeta: _subjectMeta,
      title: _title,
      localId: _localId,
      publicId: _existingPublicId,
      isPublic: _isPublic,
      forkedFromId: _forkedFromId,
      forkedFromTitle: _forkedFromTitle,
      forkedFromAuthor: _forkedFromAuthor,
      mergeSamePeriods: _mergeSamePeriods,
      userConfirmed: true,
    );
  }

  Future<({String title, String sectionTag})?> _promptEditPublicDetails(
    String initialTitle,
    String initialSectionTag,
  ) async {
    final ui = TimetableUiColors.of(context);
    final titleCtrl = TextEditingController(text: initialTitle);
    final sectionCtrl = TextEditingController(text: initialSectionTag);
    return showDialog<({String title, String sectionTag})>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ui.surfaceElevated,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(
          'Update Public Timetable',
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w800,
            fontSize: 18,
            color: ui.text,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              style: GoogleFonts.inter(color: ui.text),
              decoration: InputDecoration(
                labelText: 'Title',
                hintText: 'e.g. CSE 3rd Year Sec B',
                labelStyle: GoogleFonts.inter(color: ui.textMuted),
                hintStyle: GoogleFonts.inter(color: ui.textMuted),
                filled: true,
                fillColor: ui.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: sectionCtrl,
              textCapitalization: TextCapitalization.characters,
              style: GoogleFonts.inter(color: ui.text),
              decoration: InputDecoration(
                labelText: 'Section / Branch (optional)',
                hintText: 'e.g. CSE-B',
                labelStyle: GoogleFonts.inter(color: ui.textMuted),
                hintStyle: GoogleFonts.inter(color: ui.textMuted),
                filled: true,
                fillColor: ui.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ui.accent,
              foregroundColor: ui.onAccent,
            ),
            onPressed: () {
              final nextTitle = titleCtrl.text.trim();
              if (nextTitle.isEmpty) return;
              Navigator.pop(
                ctx,
                (title: nextTitle, sectionTag: sectionCtrl.text.trim()),
              );
            },
            child: const Text('Update'),
          ),
        ],
      ),
    );
  }

  Future<void> _updatePublishedTimetable() async {
    final publicId = widget.editingPublicId?.trim();
    if (publicId == null || publicId.isEmpty) return;

    final details = await _promptEditPublicDetails(
      _title.isNotEmpty ? _title : 'My Timetable',
      _editingPublicSectionTag,
    );
    if (details == null || !mounted) return;

    _title = details.title;
    _editingPublicSectionTag = details.sectionTag;

    setState(() => _saving = true);
    try {
      final timetable = _buildTimetableObject();
      await UserTimetableService.updatePublicTimetable(
        publicId: publicId,
        timetable: timetable,
        title: details.title,
        sectionTag: details.sectionTag,
      );
      if (!mounted) return;
      showUtopiaSnackBar(
        context,
        message: 'Public timetable updated!',
        tone: UtopiaSnackBarTone.success,
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Could not update: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deletePublishedTimetable() async {
    final publicId = widget.editingPublicId?.trim();
    if (publicId == null || publicId.isEmpty) return;
    final ui = TimetableUiColors.of(context);
    final label = _title.isNotEmpty ? _title : 'this public timetable';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ui.surfaceElevated,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(
          'Delete Public Timetable?',
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w800,
            color: ui.text,
          ),
        ),
        content: Text(
          'Remove "$label" from Public permanently?',
          style: GoogleFonts.inter(color: ui.textMuted, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ui.nowColor,
              foregroundColor: ui.onNow,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _saving = true);
    try {
      await UserTimetableService.deletePublicTimetable(publicId);
      if (!mounted) return;
      showUtopiaSnackBar(
        context,
        message: 'Public timetable deleted',
        tone: UtopiaSnackBarTone.info,
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Could not delete: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveTimetable({bool alsoPublish = false}) async {
    setState(() => _saving = true);
    try {
      final timetable = _buildTimetableObject();
      if (alsoPublish) {
        var title = timetable.title.trim();
        if (title.isEmpty) {
          title = await _promptPublishTitle() ?? '';
          if (title.isEmpty) {
            if (mounted) setState(() => _saving = false);
            return;
          }
          _title = title;
        }
        await UserTimetableService.publishTimetable(
          timetable: timetable,
          title: title,
        );
      } else {
        await UserTimetableService.saveTimetable(
          timetable,
          source: widget.isAiImport
              ? 'ai'
              : (widget.isFork ? 'public' : 'custom'),
        );
      }

      if (widget.isFork && _forkedFromId != null && _forkedFromId!.isNotEmpty) {
        unawaited(UserTimetableService.incrementPublicUseCount(_forkedFromId!));
      }

      if (!mounted) return;
      showUtopiaSnackBar(
        context,
        message: alsoPublish ? 'Published publicly!' : 'Timetable saved',
        tone: UtopiaSnackBarTone.success,
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Could not save: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editTitleDialog() async {
    final ui = TimetableUiColors.of(context);
    final ctrl = TextEditingController(text: _title);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ui.surfaceElevated,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(
          'Timetable Name',
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w800,
            fontSize: 18,
            color: ui.text,
          ),
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          style: GoogleFonts.inter(color: ui.text),
          decoration: InputDecoration(
            hintText: 'e.g. CSE 3-B · Sem 5',
            filled: true,
            fillColor: ui.surface,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Set'),
          ),
        ],
      ),
    );
    if (next == null || !mounted) return;
    setState(() => _title = next);
    _autoSaveLocally();
  }

  Future<String?> _promptPublishTitle() async {
    final ui = TimetableUiColors.of(context);
    final ctrl = TextEditingController(text: _title);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ui.surfaceElevated,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(
          'Schedule Name',
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w800,
            fontSize: 18,
            color: ui.text,
          ),
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          style: GoogleFonts.inter(color: ui.text),
          decoration: InputDecoration(
            hintText: 'e.g. CSE 3-B',
            filled: true,
            fillColor: ui.surface,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final t = ctrl.text.trim();
              if (t.isNotEmpty) Navigator.pop(ctx, t);
            },
            child: const Text('Publish'),
          ),
        ],
      ),
    );
  }

  Widget _buildDayEditor(String day, TimetableUiColors ui) {
    final slots = _slotsByDay[day] ?? [];
    final isCurrentDayTab = day == _currentDay;
    final resolvedTimes = resolveSchedulePeriods(_periods);

    // Group consecutive identical filled periods when _mergeSamePeriods is on.
    final groups = <(int startIdx, int endIdx)>[];
    int cursorIdx = 0;
    while (cursorIdx < _periods.length) {
      final subj = cursorIdx < slots.length ? slots[cursorIdx].trim() : '';
      final isFilled = subj.isNotEmpty && subj.toLowerCase() != 'free';
      var endIdx = cursorIdx;
      if (_mergeSamePeriods && isFilled) {
        while (endIdx + 1 < _periods.length) {
          final nextSubj =
              endIdx + 1 < slots.length ? slots[endIdx + 1].trim() : '';
          if (!areTimetableSubjectsEquivalent(
            subj,
            nextSubj,
            metaA: _metaFor(subj),
            metaB: _metaFor(nextSubj),
          )) {
            break;
          }
          final prevEnd =
              endIdx < resolvedTimes.length ? resolvedTimes[endIdx].$2 : 0;
          final nextStart = endIdx + 1 < resolvedTimes.length
              ? resolvedTimes[endIdx + 1].$1
              : 0;
          final gap = nextStart - prevEnd;
          if (gap < -5 || gap > 20) break;
          endIdx++;
        }
      }
      groups.add((cursorIdx, endIdx));
      cursorIdx = endIdx + 1;
    }

    return ListView.builder(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      itemCount: groups.length + 2,
      itemBuilder: (context, idx) {
        if (idx == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                ActionChip(
                  avatar: Icon(Icons.copy_rounded, size: 14, color: ui.accent),
                  label: Text(
                    'Copy to all',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: ui.accent,
                    ),
                  ),
                  backgroundColor: ui.accent.withValues(alpha: 0.12),
                  side: BorderSide.none,
                  shape: const StadiumBorder(),
                  onPressed: () => _copyDayToAll(day),
                ),
                ActionChip(
                  avatar: Icon(
                    Icons.clear_all_rounded,
                    size: 14,
                    color: ui.textMuted,
                  ),
                  label: Text(
                    'Clear',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: ui.textMuted,
                    ),
                  ),
                  backgroundColor: ui.surface,
                  side: BorderSide.none,
                  shape: const StadiumBorder(),
                  onPressed: () => _clearDay(day),
                ),
                FilterChip(
                  selected: _mergeSamePeriods,
                  label: Text(
                    'Merge same',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _mergeSamePeriods ? ui.accent : ui.textMuted,
                    ),
                  ),
                  showCheckmark: false,
                  avatar: Icon(
                    _mergeSamePeriods
                        ? Icons.view_agenda_rounded
                        : Icons.view_stream_outlined,
                    size: 14,
                    color: _mergeSamePeriods ? ui.accent : ui.textMuted,
                  ),
                  backgroundColor: ui.surface,
                  selectedColor: ui.accent.withValues(alpha: 0.15),
                  side: BorderSide.none,
                  shape: const StadiumBorder(),
                  onSelected: (val) {
                    setState(() => _mergeSamePeriods = val);
                    _autoSaveLocally();
                  },
                ),
                Text(
                  '${slots.where((s) => s.trim().isNotEmpty).length}/${_periods.length} filled',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: ui.textMuted,
                  ),
                ),
              ],
            ),
          );
        }

        if (idx == groups.length + 1) {
          return Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: [
                Expanded(
                  child: Material(
                    color: ui.surface,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _addPeriod();
                      },
                      borderRadius: BorderRadius.circular(16),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.add_rounded, size: 18, color: ui.accent),
                            const SizedBox(width: 6),
                            Text(
                              'Add Period',
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: ui.accent,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (_periods.length > 1) ...[
                  const SizedBox(width: 10),
                  Material(
                    color: ui.surface,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _removeLastPeriod();
                      },
                      borderRadius: BorderRadius.circular(16),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 13,
                        ),
                        child: Icon(
                          Icons.remove_rounded,
                          size: 18,
                          color: ui.textMuted,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          );
        }

        final (startIdx, endIdx) = groups[idx - 1];
        final isMergedRun = endIdx > startIdx;
        final pStart = _periods[startIdx];
        final pEnd = _periods[endIdx];
        final subject = startIdx < slots.length ? slots[startIdx].trim() : '';
        final isFilled = subject.isNotEmpty && subject.toLowerCase() != 'free';
        final isFocused = isCurrentDayTab &&
            _activePeriodIndex >= startIdx &&
            _activePeriodIndex <= endIdx;
        final color = isFilled ? _colorFor(subject) : ui.accent;
        final display = isFilled ? _displayFor(subject) : '';
        final hasNick = isFilled && display.toLowerCase() != subject.toLowerCase();

        final startMins = startIdx < resolvedTimes.length
            ? resolvedTimes[startIdx].$1
            : parseTimetableMinutes(pStart.start);
        final endMins = endIdx < resolvedTimes.length
            ? resolvedTimes[endIdx].$2
            : parseTimetableMinutes(pEnd.end);
        final timeRange = (startMins != null && endMins != null)
            ? '${formatMinutesAsClock(startMins, compact: true)}–${formatMinutesAsClock(endMins, compact: true)}'
            : 'Time';
        final periodLabel = isMergedRun
            ? 'P${pStart.period}–${pEnd.period}'
            : 'P${pStart.period}';

        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _activePeriodIndex = startIdx);
              },
              borderRadius: BorderRadius.circular(18),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                decoration: BoxDecoration(
                  gradient: isFilled
                      ? LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            color,
                            Color.lerp(
                              color,
                              Colors.black,
                              ui.isDark ? 0.22 : 0.12,
                            )!,
                          ],
                        )
                      : null,
                  color: isFilled ? null : ui.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: isFocused
                      ? Border.all(
                          color: isFilled ? Colors.white : ui.accent,
                          width: 2,
                        )
                      : null,
                ),
                padding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: isMergedRun ? 15 : 11,
                ),
                child: Row(
                  children: [
                    // Easy Time Pill
                    InkWell(
                      onTap: () => _editPeriodTimeSheet(startIdx),
                      borderRadius: BorderRadius.circular(10),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 92),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: isFilled
                                ? Colors.black.withValues(alpha: 0.2)
                                : ui.surfaceElevated,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                periodLabel,
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: isFilled ? Colors.white : ui.text,
                                ),
                              ),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  timeRange,
                                  maxLines: 1,
                                  style: GoogleFonts.inter(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: isFilled
                                        ? Colors.white.withValues(alpha: 0.85)
                                        : ui.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    if (isFilled && _hasAnyIcon(subject)) ...[
                      TimetableSubjectIconWidget(
                        googleIconId: _googleIconIdFor(subject),
                        fallbackIcon:
                            _iconFor(subject) ?? Icons.menu_book_rounded,
                        size: 18,
                        color: Colors.white.withValues(alpha: 0.92),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: isFilled
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  display,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.2,
                                    color: Colors.white,
                                  ),
                                ),
                                if (hasNick || isMergedRun)
                                  Text(
                                    [
                                      if (hasNick) subject,
                                      if (isMergedRun)
                                        '${endIdx - startIdx + 1} periods merged',
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.inter(
                                      fontSize: 11.5,
                                      color: Colors.white.withValues(alpha: 0.84),
                                    ),
                                  ),
                              ],
                            )
                          : Text(
                              isFocused
                                  ? 'Selected · tap a subject below'
                                  : 'Free',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: isFocused
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: isFocused ? ui.accent : ui.textMuted,
                              ),
                            ),
                    ),
                    if (isFilled) ...[
                      InkWell(
                        onTap: () => _customizeSubject(subject),
                        borderRadius: BorderRadius.circular(999),
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(
                            Icons.palette_outlined,
                            size: 17,
                            color: Colors.white.withValues(alpha: 0.9),
                          ),
                        ),
                      ),
                      InkWell(
                        onTap: () {
                          setState(() {
                            for (int k = startIdx; k <= endIdx; k++) {
                              _slotsByDay[day]![k] = '';
                            }
                            _activePeriodIndex = startIdx;
                          });
                          _autoSaveLocally();
                        },
                        borderRadius: BorderRadius.circular(999),
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(
                            Icons.close_rounded,
                            size: 17,
                            color: Colors.white.withValues(alpha: 0.9),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Sticky bottom Subject Selector Dock — tap any chip to fill active slot & auto-advance!
  Widget _buildQuickSubjectDock(TimetableUiColors ui) {
    final subjects = _allSubjects;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: ui.surfaceElevated,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ui.gridLine, width: 1),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: ui.accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$_currentDay · P${_activePeriodIndex + 1}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: ui.accent,
                    ),
                  ),
                ),
              ),
              const Spacer(),
              InkWell(
                onTap: _showBatchNicknamesSheet,
                borderRadius: BorderRadius.circular(999),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Text(
                    'Nicknames',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: ui.textMuted,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              InkWell(
                onTap: _openCreateSubjectSheet,
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: ui.accent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.add_rounded, size: 13, color: Colors.white),
                      const SizedBox(width: 3),
                      Text(
                        'New',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 116),
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  for (final subj in subjects)
                    GestureDetector(
                      onTap: () => _assignToActiveSlot(subj),
                      onLongPress: () => _customizeSubject(subj),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: _colorFor(subj),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_hasAnyIcon(subj)) ...[
                              TimetableSubjectIconWidget(
                                googleIconId: _googleIconIdFor(subj),
                                fallbackIcon:
                                    _iconFor(subj) ?? Icons.menu_book_rounded,
                                size: 14,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 5),
                            ],
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 155),
                              child: Text(
                                _displayFor(subj),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  GestureDetector(
                    onTap: () => _assignToActiveSlot(''),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: ui.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: ui.gridLine),
                      ),
                      child: Text(
                        'Free',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: ui.textMuted,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = TimetableUiColors.of(context);
    final isEditing = widget.initialTimetable != null;

    return Scaffold(
      backgroundColor: ui.bg,
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Compact Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                  child: Row(
                    children: [
                      if (Navigator.canPop(context)) ...[
                        IconButton(
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.arrow_back_rounded),
                          color: ui.text,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text.rich(
                            TextSpan(
                              text: widget.isFork
                                  ? 'fork'
                                  : (widget.isAiImport
                                      ? 'review'
                                      : (isEditing ? 'edit' : 'build')),
                              style: GoogleFonts.inter(
                                fontSize: 26,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.9,
                                color: ui.text,
                              ),
                              children: [
                                TextSpan(
                                  text: '.',
                                  style: TextStyle(color: ui.accent),
                                ),
                              ],
                            ),
                            maxLines: 1,
                          ),
                        ),
                      ),
                      if (!_isEditingPublished)
                        InkWell(
                          onTap: _loading ? null : _editTitleDialog,
                          borderRadius: BorderRadius.circular(999),
                          child: Container(
                            margin: const EdgeInsets.only(right: 4),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: ui.surface,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 120),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      _title.trim().isNotEmpty
                                          ? _title.trim()
                                          : 'Name',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: _title.trim().isNotEmpty
                                            ? ui.text
                                            : ui.textMuted,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.edit_outlined,
                                    size: 12,
                                    color: ui.textMuted,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      if ((widget.isFork &&
                              (_forkedFromTitle?.isNotEmpty ?? false) &&
                              _forkedFromTitle!.trim() != _title.trim()) ||
                          _isEditingPublished)
                        Container(
                          margin: const EdgeInsets.only(right: 4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: ui.surface,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 110),
                            child: Text(
                              _isEditingPublished
                                  ? (_title.isNotEmpty ? _title : 'Public')
                                  : _forkedFromTitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: _isEditingPublished
                                    ? ui.accent
                                    : ui.textMuted,
                              ),
                            ),
                          ),
                        ),
                      IconButton(
                        tooltip: 'AI Import',
                        onPressed: _loading ? null : _openAiImportInBuilder,
                        icon: Icon(Icons.auto_awesome_rounded, color: ui.text),
                      ),
                      IconButton(
                        tooltip: 'Nicknames & Colors',
                        onPressed: _loading ? null : _showBatchNicknamesSheet,
                        icon: Icon(Icons.palette_outlined, color: ui.text),
                      ),
                    ],
                  ),
                ),

                if (_loading)
                  const Expanded(
                    child: Center(child: M3ExpressiveShapeLoader(size: 64)),
                  )
                else ...[
                  // Day Pill Bar
                  Container(
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: ui.surface,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: TabBar(
                        controller: _tabController,
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        labelColor: ui.onAccent,
                        unselectedLabelColor: ui.textMuted,
                        indicator: BoxDecoration(
                          color: ui.accent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        indicatorSize: TabBarIndicatorSize.tab,
                        dividerColor: Colors.transparent,
                        splashBorderRadius: BorderRadius.circular(999),
                        labelPadding: const EdgeInsets.symmetric(horizontal: 15),
                        labelStyle: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                        ),
                        unselectedLabelStyle: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                        tabs: kTimetableDayKeys
                            .map((d) => Tab(height: 32, text: d))
                            .toList(),
                      ),
                    ),
                  ),

                  Expanded(
                    child: TabBarView(
                      controller: _tabController,
                      children: kTimetableDayKeys
                          .map((day) => _buildDayEditor(day, ui))
                          .toList(),
                    ),
                  ),

                  _buildQuickSubjectDock(ui),
                ],
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          color: ui.bg,
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 780),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Row(
                  children: _isEditingPublished
                      ? [
                          Expanded(
                            child: SizedBox(
                              height: 46,
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: ui.accent,
                                  foregroundColor: ui.onAccent,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                onPressed: _saving || _loading
                                    ? null
                                    : _updatePublishedTimetable,
                                child: _saving
                                    ? M3ExpressiveShapeLoader(
                                        size: 20,
                                        showContainer: false,
                                        color: ui.onAccent,
                                      )
                                    : FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          'Update Public',
                                          maxLines: 1,
                                          style: GoogleFonts.inter(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(
                            height: 46,
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: ui.nowColor,
                                side: BorderSide(
                                  color: ui.nowColor.withValues(alpha: 0.45),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                              ),
                              onPressed: _saving || _loading
                                  ? null
                                  : _deletePublishedTimetable,
                              child: const Icon(
                                Icons.delete_outline_rounded,
                                size: 20,
                              ),
                            ),
                          ),
                        ]
                      : [
                          Expanded(
                            child: SizedBox(
                              height: 46,
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: ui.accent,
                                  foregroundColor: ui.onAccent,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                onPressed: _saving || _loading
                                    ? null
                                    : () => _saveTimetable(),
                                child: _saving
                                    ? M3ExpressiveShapeLoader(
                                        size: 20,
                                        showContainer: false,
                                        color: ui.onAccent,
                                      )
                                    : FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          'Save',
                                          maxLines: 1,
                                          style: GoogleFonts.inter(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(
                            height: 46,
                            child: FilledButton.tonalIcon(
                              style: FilledButton.styleFrom(
                                backgroundColor: ui.surfaceElevated,
                                foregroundColor: ui.text,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                              ),
                              onPressed: _saving || _loading
                                  ? null
                                  : () => _saveTimetable(alsoPublish: true),
                              icon: const Icon(Icons.public_rounded, size: 17),
                              label: Text(
                                _isPublic ? 'Update' : 'Publish',
                                style: GoogleFonts.inter(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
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

class _TimeBoxButton extends StatelessWidget {
  final TimetableUiColors ui;
  final String label;
  final String value;
  final VoidCallback onTap;

  const _TimeBoxButton({
    required this.ui,
    required this.label,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ui.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: ui.textMuted,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                value,
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: ui.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

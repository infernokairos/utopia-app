import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart';
import '../models/user_timetable.dart';
import '../services/gas_timetable_service.dart';
import '../services/google_icon_service.dart';
import '../services/secure_storage_service.dart';
import '../services/user_timetable_service.dart';
import '../widgets/do_you_know_box.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/timetable_widgets.dart';
import '../widgets/utopia_snackbar.dart';
import 'custom_timetable_screen.dart';

class TimetableScreen extends StatefulWidget {
  final int initialSectionIndex;

  const TimetableScreen({
    super.key,
    this.initialSectionIndex = 0,
  });

  @override
  State<TimetableScreen> createState() => _TimetableScreenState();
}

class _TimetableScreenState extends State<TimetableScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _dayTabController;

  UserTimetable? _userTimetable;
  List<SavedTimetableEntry> _savedTimetables = const [];
  bool _loading = false;
  bool _isWeekView = false;
  bool _showingPublic = false;
  bool _campusOnlyFilter = false;
  bool _myPublishedOnlyFilter = false;
  String? _adoptingPublicId;

  @override
  void initState() {
    super.initState();
    _showingPublic = widget.initialSectionIndex == 1;
    _dayTabController = TabController(
      length: kTimetableDayKeys.length,
      vsync: this,
      initialIndex: _initialDayIndex(),
    );
    _dayTabController.addListener(() {
      if (!_dayTabController.indexIsChanging && mounted) {
        setState(() {});
      }
    });
    UserTimetableService.timetableRevision.addListener(_onRevisionChanged);
    unawaited(GoogleIconService.instance.ensureInitialized());
    _loadInstant();
  }

  @override
  void dispose() {
    UserTimetableService.timetableRevision.removeListener(_onRevisionChanged);
    _dayTabController.dispose();
    super.dispose();
  }

  int _initialDayIndex() {
    final weekday = DateTime.now().weekday;
    if (weekday >= DateTime.monday && weekday <= DateTime.saturday) {
      return weekday - 1;
    }
    return 0;
  }

  int get _todayDayIndex {
    final weekday = DateTime.now().weekday;
    if (weekday >= DateTime.monday && weekday <= DateTime.saturday) {
      return weekday - 1;
    }
    return -1;
  }

  void _onRevisionChanged() {
    unawaited(_refreshFromCacheOnly());
  }

  Future<void> _refreshFromCacheOnly() async {
    final resolved = await UserTimetableService.resolveInitialState();
    if (mounted) {
      setState(() {
        _userTimetable = resolved.active;
        _savedTimetables = resolved.saved;
      });
    }
  }

  Future<void> _loadInstant() async {
    final prefs = await SharedPreferences.getInstance();
    final initial = await UserTimetableService.resolveInitialState();
    if (!mounted) return;
    setState(() {
      _userTimetable = initial.active;
      _savedTimetables = initial.saved;
      _isWeekView = prefs.getBool('timetable_grid_view') ?? false;
      _loading = false;
    });

    // Quiet cloud sync in background
    final revBeforeCloud = UserTimetableService.timetableRevision.value;
    final synced = await UserTimetableService.resolveInitialState(
      forceCloud: true,
    );
    if (!mounted ||
        UserTimetableService.timetableRevision.value != revBeforeCloud) {
      return;
    }
    setState(() {
      _userTimetable = synced.active;
      _savedTimetables = synced.saved;
    });
  }

  Future<void> _toggleWeekView() async {
    HapticFeedback.selectionClick();
    final next = !_isWeekView;
    setState(() => _isWeekView = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('timetable_grid_view', next);
    } catch (_) {}
  }

  Future<void> _openBuilder({
    UserTimetable? initial,
    bool isAiImport = false,
    bool createNew = false,
  }) async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CustomTimetableScreen(
          initialTimetable: initial,
          isAiImport: isAiImport,
          createNew: createNew,
        ),
      ),
    );
    await _refreshFromCacheOnly();
  }

  Future<void> _openAiImport() async {
    final attSubjects = await UserTimetableService.fetchAttendanceSubjectNames();
    if (!mounted) return;
    final parsed = await showAiTimetableImportSheet(
      context,
      attendanceSubjects: attSubjects,
    );
    if (parsed == null || !mounted) return;
    await _openBuilder(initial: parsed, isAiImport: true);
  }

  Future<void> _fetchFromCollege() async {
    setState(() => _loading = true);
    try {
      final creds = await SecureStorageService.getCredentials();
      if (creds == null) {
        if (mounted) {
          setState(() => _loading = false);
          showUtopiaSnackBar(
            context,
            message: 'Connect attendance first to fetch from your portal.',
            tone: UtopiaSnackBarTone.error,
          );
        }
        return;
      }
      final rawData = await GasTimetableService.fetchTimetable(
        creds['rollNumber'] ?? '',
        creds['password'] ?? '',
        creds['college'] ?? 'aus',
      );
      final fetched = UserTimetable.fromJson(rawData);
      await UserTimetableService.saveTimetable(fetched);
      if (mounted) {
        setState(() {
          _userTimetable = fetched;
          _loading = false;
        });
        showUtopiaSnackBar(
          context,
          message: 'Timetable fetched!',
          tone: UtopiaSnackBarTone.success,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showUtopiaSnackBar(
          context,
          message: 'Fetch failed: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  Future<void> _openPublishSheet() async {
    final timetable = _userTimetable;
    if (timetable == null) return;
    final ui = TimetableUiColors.of(context);

    final titleCtrl = TextEditingController(
      text: timetable.title.isNotEmpty ? timetable.title : 'My Timetable',
    );
    final sectionCtrl = TextEditingController();

    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final bottomInset = MediaQuery.of(ctx).viewInsets.bottom +
            MediaQuery.of(ctx).padding.bottom;
        return Container(
          padding: EdgeInsets.fromLTRB(22, 20, 22, bottomInset + 20),
          decoration: BoxDecoration(
            color: ui.surfaceElevated,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.public_rounded, color: ui.accent, size: 22),
                  const SizedBox(width: 10),
                  Text(
                    timetable.isPublic ? 'Public Listing' : 'Publish Publicly',
                    style: GoogleFonts.inter(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: ui.text,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: titleCtrl,
                textCapitalization: TextCapitalization.words,
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: ui.text,
                ),
                decoration: InputDecoration(
                  labelText: 'Title',
                  hintText: 'e.g. CSE 3-B · Sem 5',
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
                textCapitalization: TextCapitalization.words,
                style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: ui.text,
                ),
                decoration: InputDecoration(
                  labelText: 'Section tag (optional)',
                  hintText: 'e.g. Sec B',
                  filled: true,
                  fillColor: ui.surface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  if (timetable.isPublic) ...[
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: ui.nowColor,
                        side: BorderSide(
                          color: ui.nowColor.withValues(alpha: 0.4),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                      ),
                      onPressed: () => Navigator.pop(ctx, 'unpublish'),
                      child: const Text('Unpublish'),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: ui.accent,
                        foregroundColor: ui.onAccent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: () => Navigator.pop(ctx, 'publish'),
                      child: Text(
                        timetable.isPublic ? 'Update' : 'Publish',
                        style: GoogleFonts.inter(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );

    if (action == 'publish') {
      try {
        await UserTimetableService.publishTimetable(
          timetable: timetable,
          title: titleCtrl.text.trim(),
          sectionTag: sectionCtrl.text.trim(),
        );
        await _refreshFromCacheOnly();
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Published to Public!',
            tone: UtopiaSnackBarTone.success,
          );
        }
      } catch (e) {
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Publish failed: $e',
            tone: UtopiaSnackBarTone.error,
          );
        }
      }
    } else if (action == 'unpublish') {
      try {
        await UserTimetableService.unpublishTimetable(timetable);
        await _refreshFromCacheOnly();
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Removed from Public',
            tone: UtopiaSnackBarTone.info,
          );
        }
      } catch (e) {
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Failed: $e',
            tone: UtopiaSnackBarTone.error,
          );
        }
      }
    }
  }

  Future<void> _customizeSubjectQuick(String subjectName) async {
    final timetable = _userTimetable;
    if (timetable == null) return;
    final att = await UserTimetableService.fetchAttendanceSubjectNames();
    if (!mounted) return;
    final result = await showSubjectStyleSheet(
      context: context,
      initialName: subjectName,
      initialMeta: timetable.metaForSubject(subjectName),
      attendanceSubjects: att,
      allowRename: false,
    );
    if (result == null || result.deleted || !mounted) return;
    final updatedMeta =
        Map<String, TimetableSubjectMeta>.from(timetable.subjectMeta);
    updatedMeta[subjectName] = result.meta;
    final updated = timetable.copyWith(subjectMeta: updatedMeta);
    await UserTimetableService.saveTimetable(updated);
    if (mounted) {
      setState(() => _userTimetable = updated);
    }
  }

  Future<void> _editPublicTimetable(PublicTimetable item) async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CustomTimetableScreen(
          initialTimetable: item.timetable.copyWith(
            title: item.title,
            publicId: item.id,
            isPublic: true,
          ),
          editingPublicId: item.id,
          editingPublicTitle: item.title,
          editingPublicSectionTag: item.sectionTag,
        ),
      ),
    );
    await _refreshFromCacheOnly();
  }

  Future<void> _confirmDeletePublicTimetable(PublicTimetable item) async {
    final ui = TimetableUiColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ui.surfaceElevated,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(
          'Delete "${item.title}"?',
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w800,
            fontSize: 18,
            color: ui.text,
          ),
        ),
        content: Text(
          'Removes this timetable from Public permanently. Your active local schedule stays intact unless this was your linked public timetable.',
          style: GoogleFonts.inter(fontSize: 13.5, color: ui.textMuted),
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

    try {
      await UserTimetableService.deletePublicTimetable(item.id);
      await _refreshFromCacheOnly();
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Deleted "${item.title}" from Public',
          tone: UtopiaSnackBarTone.info,
        );
      }
    } catch (e) {
      if (mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Could not delete: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  Future<void> _forkPublicTimetable(PublicTimetable item) async {
    final forked = UserTimetableService.buildForkedCopy(item);
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CustomTimetableScreen(
          initialTimetable: forked,
          isFork: true,
        ),
      ),
    );
    await _refreshFromCacheOnly();
    if (saved == true && mounted) {
      setState(() => _showingPublic = false);
    }
  }

  Future<void> _adoptPublicTimetable(PublicTimetable item) async {
    if (_adoptingPublicId != null) return;
    final ui = TimetableUiColors.of(context);
    if (_userTimetable != null) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: ui.surfaceElevated,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: Text(
            'Use "${item.title}"?',
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w800,
              fontSize: 18,
              color: ui.text,
            ),
          ),
          content: Text(
            'Replaces your current schedule and syncs with Tomorrow\'s Predictor.',
            style: GoogleFonts.inter(fontSize: 13.5, color: ui.textMuted),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Use'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _adoptingPublicId = item.id);
    try {
      final adopted = await UserTimetableService.adoptPublicTimetable(item);
      final saved = await UserTimetableService.getSavedTimetables();
      if (mounted) {
        setState(() {
          _adoptingPublicId = null;
          _userTimetable = adopted;
          _savedTimetables = saved;
          _showingPublic = false;
        });
        showUtopiaSnackBar(
          context,
          message: 'Adopted "${item.title}"!',
          tone: UtopiaSnackBarTone.success,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _adoptingPublicId = null);
        showUtopiaSnackBar(
          context,
          message: 'Could not adopt: $e',
          tone: UtopiaSnackBarTone.error,
        );
      }
    }
  }

  void _openPublicPreview(PublicTimetable item) {
    final ui = TimetableUiColors.of(context);
    final isMine = item.authorUid == (FirebaseAuth.instance.currentUser?.uid ?? '');
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.82,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        expand: false,
        builder: (ctx, scrollController) => Container(
          decoration: BoxDecoration(
            color: ui.bg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              color: ui.text,
                            ),
                          ),
                          Text(
                            'by ${item.authorName}',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: ui.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (isMine) ...[
                      IconButton(
                        tooltip: 'Edit published',
                        onPressed: () {
                          Navigator.pop(ctx);
                          _editPublicTimetable(item);
                        },
                        icon: Icon(Icons.edit_outlined, color: ui.accent),
                      ),
                      IconButton(
                        tooltip: 'Delete published',
                        onPressed: () {
                          Navigator.pop(ctx);
                          _confirmDeletePublicTimetable(item);
                        },
                        icon: Icon(
                          Icons.delete_outline_rounded,
                          color: ui.nowColor,
                        ),
                      ),
                    ],
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: Icon(Icons.close_rounded, color: ui.text),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 20),
                  children: [
                    TimetableWeekGrid(timetable: item.timetable),
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: ui.text,
                              side: BorderSide(color: ui.gridLine),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            onPressed: () {
                              Navigator.pop(ctx);
                              _forkPublicTimetable(item);
                            },
                            icon: const Icon(Icons.call_split_rounded, size: 17),
                            label: Text(
                              'Fork & Edit',
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: ui.accent,
                              foregroundColor: ui.onAccent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            onPressed: _adoptingPublicId != null
                                ? null
                                : () {
                                    Navigator.pop(ctx);
                                    _adoptPublicTimetable(item);
                                  },
                            child: Text(
                              'Use',
                              style: GoogleFonts.inter(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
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
        ),
      ),
    );
  }

  Future<void> _selectSavedEntry(SavedTimetableEntry entry) async {
    HapticFeedback.selectionClick();
    final selected = await UserTimetableService.selectSavedTimetable(entry);
    final saved = await UserTimetableService.getSavedTimetables();
    if (!mounted) return;
    setState(() {
      _userTimetable = selected;
      _savedTimetables = saved;
    });
  }

  Future<void> _deleteSavedEntry(SavedTimetableEntry entry) async {
    HapticFeedback.lightImpact();
    await UserTimetableService.deleteSavedTimetable(entry.id);
    await _refreshFromCacheOnly();
  }

  void _showTimetableChooserSheet() {
    final ui = TimetableUiColors.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Container(
        padding: EdgeInsets.fromLTRB(
          20,
          18,
          20,
          MediaQuery.of(ctx).padding.bottom + 18,
        ),
        decoration: BoxDecoration(
          color: ui.surfaceElevated,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Your Timetables',
              style: GoogleFonts.inter(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: ui.text,
              ),
            ),
            const SizedBox(height: 12),
            for (final entry in _savedTimetables)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  entry.id == _userTimetable?.localId
                      ? Icons.check_circle_rounded
                      : Icons.calendar_today_rounded,
                  color: entry.id == _userTimetable?.localId
                      ? ui.accent
                      : ui.textMuted,
                ),
                title: Text(
                  entry.displayTitle,
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    color: ui.text,
                  ),
                ),
                subtitle: Text(
                  '${entry.timetable.periods.length} periods',
                  style: GoogleFonts.inter(fontSize: 12, color: ui.textMuted),
                ),
                trailing: IconButton(
                  icon: Icon(Icons.delete_outline_rounded, color: ui.nowColor),
                  onPressed: () {
                    Navigator.pop(ctx);
                    unawaited(_deleteSavedEntry(entry));
                  },
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(_selectSavedEntry(entry));
                },
              ),
            const SizedBox(height: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: ui.accent,
                foregroundColor: ui.onAccent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: () {
                Navigator.pop(ctx);
                _openBuilder(createNew: true);
              },
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(
                'Create New Timetable',
                style: GoogleFonts.inter(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Rarely-used actions neatly hidden here so the main screen stays 100% focused.
  void _showOptionsSheet() {
    final ui = TimetableUiColors.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Container(
          padding: EdgeInsets.fromLTRB(
            20,
            18,
            20,
            MediaQuery.of(ctx).padding.bottom + 18,
          ),
          decoration: BoxDecoration(
            color: ui.surfaceElevated,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.swap_horiz_rounded, color: ui.accent),
                title: Text(
                  'Choose / Switch Timetable',
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    color: ui.text,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _showTimetableChooserSheet();
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.add_circle_outline_rounded, color: ui.accent),
                title: Text(
                  'Create New Timetable',
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    color: ui.text,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _openBuilder(createNew: true);
                },
              ),
              if (_userTimetable != null) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.public_rounded, color: ui.accent),
                  title: Text(
                    _userTimetable!.isPublic
                        ? 'Manage Public Listing'
                        : 'Publish Publicly',
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w700,
                      color: ui.text,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openPublishSheet();
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.edit_rounded, color: ui.accent),
                  title: Text(
                    'Edit Timetable',
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w700,
                      color: ui.text,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openBuilder(initial: _userTimetable);
                  },
                ),
              ],
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.auto_awesome_rounded, color: ui.accent),
                title: Text(
                  'Import with AI Prompt',
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    color: ui.text,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _openAiImport();
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.cloud_download_outlined, color: ui.accent),
                title: Text(
                  'Fetch from Portal',
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    color: ui.text,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _fetchFromCollege();
                },
              ),
              if (_userTimetable != null) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: Icon(Icons.view_agenda_outlined, color: ui.accent),
                  title: Text(
                    'Merge Same Periods',
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w700,
                      color: ui.text,
                    ),
                  ),
                  subtitle: Text(
                    'Combine back-to-back classes of the same subject',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: ui.textMuted,
                    ),
                  ),
                  value: _userTimetable!.mergeSamePeriods,
                  onChanged: (val) async {
                    final updated = _userTimetable!.copyWith(
                      mergeSamePeriods: val,
                    );
                    await UserTimetableService.saveLocalTimetable(updated);
                    if (mounted) {
                      setState(() => _userTimetable = updated);
                      setModalState(() {});
                    }
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.delete_outline_rounded, color: ui.nowColor),
                  title: Text(
                    'Delete Timetable',
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w700,
                      color: ui.nowColor,
                    ),
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await UserTimetableService.deleteTimetable();
                    await _refreshFromCacheOnly();
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(TimetableUiColors ui) {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return Center(
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(20, 12, 20, bottomPad + 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            decoration: BoxDecoration(
              color: ui.surface,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    TimetableSubjectPill(
                      label: 'DM',
                      color: Color(kTimetableSubjectPalette[0]),
                    ),
                    TimetableSubjectPill(
                      label: 'OS',
                      color: Color(kTimetableSubjectPalette[1]),
                    ),
                    TimetableSubjectPill(
                      label: 'DBMS',
                      color: Color(kTimetableSubjectPalette[2]),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Text(
                  _savedTimetables.isNotEmpty
                      ? 'Choose Your Timetable'
                      : 'No Timetable Yet',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: ui.text,
                  ),
                ),
                if (_savedTimetables.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  for (final entry in _savedTimetables) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: ui.surfaceElevated,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.displayTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: ui.text,
                                  ),
                                ),
                                Text(
                                  '${entry.timetable.periods.length} periods',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    color: ui.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () => _selectSavedEntry(entry),
                            child: Text(
                              'Use',
                              style: GoogleFonts.inter(
                                fontWeight: FontWeight.w700,
                                color: ui.accent,
                              ),
                            ),
                          ),
                          IconButton(
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 18,
                              color: ui.textMuted,
                            ),
                            onPressed: () => _deleteSavedEntry(entry),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: ui.accent,
                      foregroundColor: ui.onAccent,
                      minimumSize: const Size.fromHeight(48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () => _openBuilder(createNew: true),
                    icon: const Icon(Icons.add_rounded, size: 20),
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Create Timetable',
                        maxLines: 1,
                        style: GoogleFonts.inter(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      backgroundColor: ui.surfaceElevated,
                      foregroundColor: ui.text,
                      minimumSize: const Size.fromHeight(46),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 11,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: _openAiImport,
                    icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Import with AI',
                        maxLines: 1,
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      backgroundColor: ui.surfaceElevated,
                      foregroundColor: ui.text,
                      minimumSize: const Size.fromHeight(46),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 11,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () => setState(() => _showingPublic = true),
                    icon: const Icon(Icons.public_rounded, size: 18),
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Browse Public',
                        maxLines: 1,
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildActiveTimetableBar(
    TimetableUiColors ui,
    UserTimetable timetable,
  ) {
    final activeTitle = timetable.title.trim().isNotEmpty
        ? timetable.title.trim()
        : 'My Timetable';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: _showTimetableChooserSheet,
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: ui.surface,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.calendar_today_rounded,
                      size: 13,
                      color: ui.accent,
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        activeTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: ui.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: ui.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            onTap: () => _openBuilder(createNew: true),
            borderRadius: BorderRadius.circular(999),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: ui.accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add_rounded, size: 14, color: ui.accent),
                  const SizedBox(width: 4),
                  Text(
                    'New',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: ui.accent,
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

  Widget _buildMyTimetableBody(TimetableUiColors ui) {
    final timetable = _userTimetable;
    if (timetable == null) return _buildEmptyState(ui);

    final tipBox = DoYouKnowBox(
      sectionId: 'timetable',
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      tips: [
        DoYouKnowTip(
          title: 'Switch Day & Week view',
          description:
              'Jump between today\'s timeline and the full weekly grid.',
          actionLabel: _isWeekView ? 'Day' : 'Week',
          onAction: _toggleWeekView,
        ),
        DoYouKnowTip(
          title: 'Use a classmate\'s timetable',
          description:
              'Browse Public schedules and import in one tap.',
          actionLabel: 'Browse',
          onAction: () {
            HapticFeedback.selectionClick();
            setState(() => _showingPublic = true);
          },
        ),
        DoYouKnowTip(
          title: 'Build with AI or Portal',
          description:
              'Open ⋯ to import via AI prompt or college portal.',
          actionLabel: 'Options',
          onAction: _showOptionsSheet,
        ),
      ],
    );

    if (_isWeekView) {
      return Column(
        children: [
          _buildActiveTimetableBar(ui, timetable),
          tipBox,
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 16),
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                child: TimetableWeekGrid(timetable: timetable),
              ),
            ),
          ),
        ],
      );
    }

    final todayIdx = _todayDayIndex;
    final showTodayChip =
        todayIdx >= 0 && _dayTabController.index != todayIdx;

    return Column(
      children: [
        _buildActiveTimetableBar(ui, timetable),
        tipBox,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: ui.surface,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: TabBar(
                    controller: _dayTabController,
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
                    labelPadding: const EdgeInsets.symmetric(horizontal: 13),
                    labelStyle: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                    ),
                    unselectedLabelStyle: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                    tabs: [
                      for (int i = 0; i < kTimetableDayKeys.length; i++)
                        Tab(
                          height: 30,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(kTimetableDayKeys[i]),
                              if (i == todayIdx) ...[
                                const SizedBox(width: 4),
                                Container(
                                  width: 5,
                                  height: 5,
                                  decoration: BoxDecoration(
                                    color: _dayTabController.index == i
                                        ? ui.onAccent
                                        : ui.nowColor,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (showTodayChip) ...[
                const SizedBox(width: 8),
                InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    _dayTabController.animateTo(todayIdx);
                  },
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: ui.nowColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'Today',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: ui.nowColor,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _dayTabController,
            children: [
              for (int i = 0; i < kTimetableDayKeys.length; i++)
                TimetableDayTimeline(
                  timetable: timetable,
                  dayKey: kTimetableDayKeys[i],
                  isToday: i == todayIdx,
                  onBlockTap: (block) => _customizeSubjectQuick(block.subject),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPublicGalleryBody(TimetableUiColors ui) {
    final currentUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final myUniId = U.cachedUniversityId.trim().toLowerCase();

    return Column(
      children: [
        if (myUniId.isNotEmpty || currentUid.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (myUniId.isNotEmpty)
                    FilterChip(
                      selected: _campusOnlyFilter,
                      label: Text(
                        'My Campus',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      showCheckmark: false,
                      shape: const StadiumBorder(),
                      side: BorderSide.none,
                      backgroundColor: ui.surface,
                      selectedColor: ui.accent.withValues(alpha: 0.22),
                      onSelected: (v) => setState(() => _campusOnlyFilter = v),
                    ),
                  if (currentUid.isNotEmpty)
                    FilterChip(
                      selected: _myPublishedOnlyFilter,
                      label: Text(
                        'My Published',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      showCheckmark: false,
                      shape: const StadiumBorder(),
                      side: BorderSide.none,
                      backgroundColor: ui.surface,
                      selectedColor: ui.accent.withValues(alpha: 0.22),
                      onSelected: (v) =>
                          setState(() => _myPublishedOnlyFilter = v),
                    ),
                ],
              ),
            ),
          ),
        Expanded(
          child: StreamBuilder<List<PublicTimetable>>(
            stream: _myPublishedOnlyFilter
                ? UserTimetableService.streamMyPublicTimetables()
                : UserTimetableService.streamPublicTimetables(),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData) {
                return const Center(child: M3ExpressiveShapeLoader(size: 64));
              }
              if (snapshot.hasError) {
                return Center(
                  child: Text(
                    'Could not load public timetables.',
                    style: GoogleFonts.inter(color: ui.textMuted, fontSize: 13),
                  ),
                );
              }

              final all = snapshot.data ?? const <PublicTimetable>[];
              final filtered = _campusOnlyFilter && myUniId.isNotEmpty
                  ? all
                      .where(
                        (item) =>
                            item.universityId.trim().toLowerCase() == myUniId,
                      )
                      .toList()
                  : all;

              if (filtered.isEmpty) {
                return Center(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 24),
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: ui.surface,
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.public_rounded, size: 34, color: ui.accent),
                        const SizedBox(height: 10),
                        Text(
                          _myPublishedOnlyFilter
                              ? 'You haven\'t published any timetables'
                              : 'No public timetables yet',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: ui.text,
                          ),
                        ),
                        if (_userTimetable != null) ...[
                          const SizedBox(height: 14),
                          FilledButton.tonalIcon(
                            onPressed: _openPublishSheet,
                            icon: const Icon(Icons.publish_rounded, size: 17),
                            label: const Text('Publish Mine'),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }

              return ListView.separated(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                itemCount: filtered.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, idx) {
                  final item = filtered[idx];
                  final isMine = item.authorUid == currentUid;
                  final subjects = item.timetable.uniqueSubjects;

                  return Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: ui.surface,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w800,
                                  color: ui.text,
                                ),
                              ),
                            ),
                            if (isMine) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: ui.accent.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  'Yours',
                                  style: GoogleFonts.inter(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: ui.accent,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                tooltip: 'Edit published',
                                onPressed: () => _editPublicTimetable(item),
                                icon: Icon(
                                  Icons.edit_outlined,
                                  size: 18,
                                  color: ui.textMuted,
                                ),
                                padding: const EdgeInsets.all(4),
                                constraints: const BoxConstraints(),
                                visualDensity: VisualDensity.compact,
                              ),
                              IconButton(
                                tooltip: 'Delete published',
                                onPressed: () =>
                                    _confirmDeletePublicTimetable(item),
                                icon: Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                  color: ui.nowColor,
                                ),
                                padding: const EdgeInsets.all(4),
                                constraints: const BoxConstraints(),
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                            const SizedBox(width: 8),
                            Text(
                              '${item.useCount} using',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: ui.textMuted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            item.authorName,
                            if (item.sectionTag.isNotEmpty) item.sectionTag,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: ui.textMuted,
                          ),
                        ),
                        if (subjects.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final subj in subjects.take(7))
                                TimetableSubjectPill(
                                  compact: true,
                                  label: compactTimetableLabel(
                                    subj,
                                    item.timetable.metaForSubject(subj),
                                  ),
                                  color: item.timetable.colorForSubject(subj),
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: ui.text,
                                  side: BorderSide(color: ui.gridLine),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: () => _openPublicPreview(item),
                                child: const FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text('Preview'),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: FilledButton.tonalIcon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: ui.surfaceElevated,
                                  foregroundColor: ui.text,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: () => _forkPublicTimetable(item),
                                icon: const Icon(
                                  Icons.call_split_rounded,
                                  size: 15,
                                ),
                                label: const FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text('Fork'),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: ui.accent,
                                  foregroundColor: ui.onAccent,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: _adoptingPublicId != null
                                    ? null
                                    : () => _adoptPublicTimetable(item),
                                child: _adoptingPublicId == item.id
                                    ? SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: ui.onAccent,
                                        ),
                                      )
                                    : const FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text('Use'),
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = TimetableUiColors.of(context);

    return Scaffold(
      backgroundColor: ui.bg,
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Single tight header — maximum space for the Timetable
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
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
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text.rich(
                              TextSpan(
                                text: _showingPublic ? 'public' : 'timetable',
                                style: GoogleFonts.inter(
                                  color: ui.text,
                                  fontSize: 26,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.9,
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
                      ),
                      if (!_showingPublic && _userTimetable != null) ...[
                        IconButton(
                          tooltip: _isWeekView ? 'Day view' : 'Week view',
                          onPressed: _toggleWeekView,
                          icon: Icon(
                            _isWeekView
                                ? Icons.view_day_rounded
                                : Icons.calendar_view_week_rounded,
                            color: ui.text,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Edit',
                          onPressed: () => _openBuilder(initial: _userTimetable),
                          icon: Icon(Icons.edit_rounded, color: ui.text),
                        ),
                      ],
                      IconButton(
                        tooltip: _showingPublic ? 'My Timetable' : 'Public',
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          setState(() => _showingPublic = !_showingPublic);
                        },
                        icon: Icon(
                          _showingPublic
                              ? Icons.calendar_today_rounded
                              : Icons.public_rounded,
                          color: _showingPublic ? ui.accent : ui.text,
                        ),
                      ),
                      IconButton(
                        tooltip: 'More',
                        onPressed: _showOptionsSheet,
                        icon: Icon(Icons.more_horiz_rounded, color: ui.text),
                      ),
                    ],
                  ),
                ),

                Expanded(
                  child: _loading
                      ? const Center(child: M3ExpressiveShapeLoader(size: 64))
                      : _showingPublic
                          ? _buildPublicGalleryBody(ui)
                          : _buildMyTimetableBody(ui),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

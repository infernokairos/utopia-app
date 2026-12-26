import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';

import '../main.dart';
import '../models/academic_resource_model.dart';
import '../services/academics_offline_service.dart';
import '../services/academics_service.dart';
import '../services/appearance_prefs.dart';
import '../services/google_icon_service.dart';
import '../services/moderation_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/academics_widgets.dart';
import '../widgets/app_motion.dart';
import '../widgets/do_you_know_box.dart';
import '../widgets/google_icon_picker.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/utopia_snackbar.dart';
import 'academic_resource_detail_screen.dart';
import 'academics_download_screen.dart';
import 'academics_upload_screen.dart';
import 'become_moderator_screen.dart';
import 'profile_screen.dart' show kBTechBranches;
import 'university_selection_screen.dart';

/// Minimal Interceptor-inspired Academics screen.
///
/// Keeps primary view calm and scannable:
/// - Header (`academics.`) with quiet tappable `Sem X • Branch ▾` context trigger
/// - Single search pill with inline `This Sem` / `All Sem` scope toggle
/// - Minimal 1-line type/tag filter strip
/// - Clean resource list (and Upload FAB hidden automatically in Offline Mode)
class AcademicsScreen extends StatefulWidget {
  final String? universityId;
  final List<String> branches;

  /// Optional test overrides for deterministic widget testing without network.
  final bool? initialOfflineOverride;
  final List<AcademicResource>? initialResourcesOverride;
  final String? initialBranchOverride;
  final int? initialSemesterOverride;
  final String? initialTagOverride;
  final void Function(bool Function()? handler)? onRegisterBackHandler;

  const AcademicsScreen({
    super.key,
    this.universityId,
    this.branches = kBTechBranches,
    this.initialOfflineOverride,
    this.initialResourcesOverride,
    this.initialBranchOverride,
    this.initialSemesterOverride,
    this.initialTagOverride,
    this.onRegisterBackHandler,
  });

  @override
  State<AcademicsScreen> createState() => _AcademicsScreenState();
}

class _AcademicsScreenState extends State<AcademicsScreen> {
  AcademicsService get _service => AcademicsService.instance;
  AcademicsOfflineService get _offline => AcademicsOfflineService.instance;
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();

  StreamSubscription<List<ConnectivityResult>>? _connSub;
  StreamSubscription<List<AcademicResource>>? _resourceSub;
  StreamSubscription<UserModerationState>? _moderationSub;
  UserModerationState _moderationState = UserModerationState.empty;

  bool _isLoading = true;
  bool _isDeviceOffline = false;
  bool _manualOfflineMode = false;
  bool _isSearchFocused = false;

  String _selectedBranch = AcademicResource.allBranchesValue;
  String? _profileBranch;
  int _activeSemester = 1;
  AcademicSearchScope _searchScope = AcademicSearchScope.currentSemester;
  AcademicResourceType? _selectedTypeFilter;
  String? _selectedTagFilter;
  String? _selectedSubjectFilter;
  String _searchQuery = '';

  Set<String> _offlineEnabledPairs = {};
  List<AcademicResource> _onlineResources = [];
  List<AcademicResource> _downloadedResources = [];

  late String _activeUniversityId;
  String _activeUniversityName = '';

  Timer? _idLookupTimer;
  AcademicResource? _idLookupResult;
  String? _lastLookedUpId;
  bool _idLookupInProgress = false;

  static String _normalizeUniId(String? raw) {
    final trimmed = (raw ?? '').trim().toLowerCase();
    return trimmed.isNotEmpty ? trimmed : 'default';
  }

  bool get _isTestInjected => widget.initialResourcesOverride != null;
  bool get _isOfflineMode =>
      (widget.initialOfflineOverride ?? false) ||
      _isDeviceOffline ||
      _manualOfflineMode;

  String get _effectiveUniId => _activeUniversityId;

  bool get _hasExplicitUniversityScope =>
      (widget.universityId?.trim().isNotEmpty ?? false) ||
      U.cachedUniversityId.trim().isNotEmpty;

  bool get _isActivePairOfflineEnabled => _offlineEnabledPairs.contains(
        AcademicsOfflineService.offlinePairKey(
          _activeUniversityId,
          _selectedBranch,
          _activeSemester,
        ),
      );

  @override
  void initState() {
    super.initState();
    widget.onRegisterBackHandler?.call(_handleBackNavigation);
    final initialRawUni = (widget.universityId?.trim().isNotEmpty ?? false)
        ? widget.universityId
        : U.cachedUniversityId;
    _activeUniversityId = _normalizeUniId(initialRawUni);
    _activeUniversityName = U.cachedUniversityName.trim();
    U.universityNotifier.addListener(_onUniversityChanged);
    GoogleIconService.instance.ensureInitialized();

    _searchFocusNode.addListener(() {
      if (mounted) setState(() => _isSearchFocused = _searchFocusNode.hasFocus);
    });
    _searchController.addListener(_onSearchQueryChanged);

    final rawTag = widget.initialTagOverride?.trim();
    if (rawTag != null && rawTag.isNotEmpty) {
      _selectedTagFilter = rawTag;
    }

    if (_isTestInjected) {
      _selectedBranch =
          widget.initialBranchOverride ?? widget.branches.first;
      _activeSemester = (widget.initialSemesterOverride ?? 1).clamp(1, 8);
      _onlineResources = widget.initialResourcesOverride!;
      _downloadedResources = widget.initialResourcesOverride!
          .where((r) => r.isDownloadedLocally && !r.isHidden)
          .toList();
      _isLoading = false;
      return;
    }

    _moderationState = ModerationService.instance.currentCachedState;
    _initialize();
    _moderationSub = ModerationService.instance
        .streamCurrentUserModeration()
        .listen((state) {
      if (mounted) {
        setState(() => _moderationState = state);
      }
    });
  }

  @override
  void didUpdateWidget(covariant AcademicsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.universityId != oldWidget.universityId) {
      final nextRaw = (widget.universityId?.trim().isNotEmpty ?? false)
          ? widget.universityId
          : U.cachedUniversityId;
      final nextId = _normalizeUniId(nextRaw);
      if (nextId != _activeUniversityId) {
        if (_isTestInjected) {
          setState(() => _activeUniversityId = nextId);
        } else {
          setState(() {
            _activeUniversityId = nextId;
            _onlineResources = [];
            _downloadedResources = [];
            _isLoading = !_isDeviceOffline;
          });
          _subscribeOnlineStream();
          unawaited(_reloadLocalCache());
        }
      }
    }
  }

  bool _handleBackNavigation() {
    if (_selectedSubjectFilter != null) {
      setState(() => _selectedSubjectFilter = null);
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    widget.onRegisterBackHandler?.call(null);
    U.universityNotifier.removeListener(_onUniversityChanged);
    _connSub?.cancel();
    _resourceSub?.cancel();
    _moderationSub?.cancel();
    _idLookupTimer?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _onSearchQueryChanged() {
    if (!mounted) return;
    final query = _searchController.text.trim();
    final candidateId = AcademicResource.extractPastedResourceId(query);

    _idLookupTimer?.cancel();

    if (candidateId == null) {
      setState(() {
        _searchQuery = query;
        _idLookupResult = null;
        _lastLookedUpId = null;
        _idLookupInProgress = false;
      });
      return;
    }

    final localMatch = _sourceList
        .where((r) => !r.isHidden && r.id.toLowerCase() == candidateId.toLowerCase())
        .firstOrNull;

    setState(() {
      _searchQuery = query;
      _idLookupResult = localMatch;
      if (localMatch != null) {
        _lastLookedUpId = candidateId;
        _idLookupInProgress = false;
      }
    });

    final looksLikeLinkOrDocId =
        query.toLowerCase().startsWith('utopia://academic/') ||
        candidateId.length >= 12 ||
        (candidateId.length >= 6 && RegExp(r'[0-9_-]').hasMatch(candidateId));
    if (localMatch == null &&
        looksLikeLinkOrDocId &&
        !_isTestInjected &&
        !_isOfflineMode &&
        _lastLookedUpId != candidateId) {
      _idLookupTimer = Timer(const Duration(milliseconds: 280), () {
        unawaited(_lookupResourceById(candidateId));
      });
    }
  }

  Future<void> _lookupResourceById(
    String resourceId, {
    bool openIfFound = false,
  }) async {
    if (_isOfflineMode || _isTestInjected) return;
    final localMatch = _sourceList
        .where((r) => !r.isHidden && r.id.toLowerCase() == resourceId.toLowerCase())
        .firstOrNull;
    if (localMatch != null) {
      if (!mounted) return;
      setState(() {
        _idLookupResult = localMatch;
        _lastLookedUpId = resourceId;
        _idLookupInProgress = false;
      });
      if (openIfFound) await _openDetail(localMatch);
      return;
    }

    setState(() {
      _idLookupInProgress = true;
      _lastLookedUpId = resourceId;
    });
    try {
      final fetched = await _service.getResourceById(resourceId);
      if (!mounted) return;
      // Ignore stale responses if the search input changed while loading.
      final currentCandidate = AcademicResource.extractPastedResourceId(_searchQuery);
      if (currentCandidate?.toLowerCase() != resourceId.toLowerCase()) {
        setState(() => _idLookupInProgress = false);
        return;
      }
      setState(() {
        _idLookupInProgress = false;
        _idLookupResult = fetched;
      });
      if (openIfFound) {
        if (fetched != null) {
          await _openDetail(fetched);
        } else {
          showUtopiaSnackBar(
            context,
            message: 'No resource found for ID "$resourceId".',
            tone: UtopiaSnackBarTone.info,
          );
        }
      }
    } catch (_) {
      if (mounted) setState(() => _idLookupInProgress = false);
    }
  }

  Future<void> _openShareSheetFor(AcademicResource item) async {
    if (_isOfflineMode) return;
    HapticFeedback.selectionClick();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AcademicShareSheet(resource: item),
    );
  }

  Future<void> _changeResourceIcon(AcademicResource item) async {
    final iconKey = GoogleIconService.resourceKey(item.id);
    final currentIconId =
        GoogleIconService.instance.customIconsNotifier.value[iconKey] ??
            item.customIconId;
    final picked = await showGoogleIconPicker(
      context,
      itemKey: iconKey,
      itemLabel: item.title,
      initialIconId: currentIconId,
      persistSelection: true,
    );
    if (picked == null || !mounted) return;

    final nextIconId = picked.trim().isEmpty ? null : picked.trim();
    String? uid;
    if (widget.initialResourcesOverride == null) {
      try {
        uid = FirebaseAuth.instance.currentUser?.uid;
      } catch (_) {}
    }

    if (!_isOfflineMode && uid != null && uid == item.uploaderUid) {
      try {
        await AcademicsService.instance.updateResourceCustomIcon(
          item.id,
          nextIconId,
        );
      } catch (e) {
        if (mounted) {
          showUtopiaSnackBar(
            context,
            message: 'Saved locally (cloud sync failed: $e)',
            tone: UtopiaSnackBarTone.info,
          );
        }
        return;
      }
    }

    if (mounted) {
      showUtopiaSnackBar(
        context,
        message: nextIconId == null
            ? 'Icon reset to default'
            : 'Resource icon updated',
        tone: UtopiaSnackBarTone.success,
      );
    }
  }

  Future<void> _openResourceLongPressMenu(AcademicResource item) async {
    HapticFeedback.selectionClick();
    final cs = Theme.of(context).colorScheme;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: cs.surfaceContainerLow,
      builder: (sheetCtx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                ),
              ),
            ),
            ListTile(
              leading: Icon(Icons.palette_outlined, color: cs.onSurface),
              title: Text(
                'Change icon',
                style: GoogleFonts.inter(fontWeight: FontWeight.w600),
              ),
              onTap: () => Navigator.pop(sheetCtx, 'icon'),
            ),
            if (!_isOfflineMode)
              ListTile(
                leading: Icon(Icons.share_outlined, color: cs.onSurface),
                title: Text(
                  'Share',
                  style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                ),
                onTap: () => Navigator.pop(sheetCtx, 'share'),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );

    if (!mounted || action == null) return;
    if (action == 'icon') {
      await _changeResourceIcon(item);
    } else if (action == 'share') {
      await _openShareSheetFor(item);
    }
  }

  Future<void> _openDetail(AcademicResource item) async {
    final changed = await Navigator.push<bool>(
      context,
      buildForwardRoute(
        AcademicResourceDetailScreen(
          resource: item,
          isOfflineMode: _isOfflineMode,
        ),
      ),
    );
    if (mounted && (changed == true || !_isTestInjected)) {
      await _reloadLocalCache();
    }
  }

  void _onUniversityChanged() {
    if (!mounted) return;
    final nextId = _normalizeUniId(U.cachedUniversityId);
    final nextName = U.cachedUniversityName.trim();
    if (nextId == _activeUniversityId && nextName == _activeUniversityName) {
      return;
    }

    final rawTag = widget.initialTagOverride?.trim();
    if (rawTag != null && rawTag.isNotEmpty) {
      _selectedTagFilter = rawTag;
    }

    if (_isTestInjected) {
      setState(() {
        _activeUniversityId = nextId;
        _activeUniversityName = nextName;
      });
      return;
    }

    setState(() {
      _activeUniversityId = nextId;
      _activeUniversityName = nextName;
      _onlineResources = [];
      _downloadedResources = [];
      _isLoading = !_isDeviceOffline;
    });
    _subscribeOnlineStream();
    unawaited(_reloadLocalCache());
  }

  Future<void> _initialize() async {
    await _checkConnectivity();
    _connSub = Connectivity().onConnectivityChanged.listen((results) async {
      final offlineNow = results.every((r) => r == ConnectivityResult.none);
      if (offlineNow != _isDeviceOffline && mounted) {
        setState(() => _isDeviceOffline = offlineNow);
        await _reloadLocalCache();
      }
    });

    final ctx = await _service.loadUserAcademicContext();
    final manual = await _offline.getManualOfflineMode();
    final resolvedUniId = _normalizeUniId(
      (widget.universityId?.trim().isNotEmpty ?? false)
          ? widget.universityId
          : (U.cachedUniversityId.trim().isNotEmpty
              ? U.cachedUniversityId
              : ctx.universityId),
    );
    final resolvedUniName = ctx.universityName.trim().isNotEmpty
        ? ctx.universityName.trim()
        : U.cachedUniversityName.trim();
    final pairs = await _offline.getOfflineEnabledPairs();
    final downloaded = await _offline.getDownloadedResources(
      universityId: resolvedUniId,
    );

    if (!mounted) return;
    setState(() {
      _activeUniversityId = resolvedUniId;
      _activeUniversityName = resolvedUniName;
      _selectedBranch = widget.initialBranchOverride ?? ctx.branch;
      _profileBranch = ctx.profileBranch;
      _activeSemester =
          (widget.initialSemesterOverride ?? ctx.activeSemester).clamp(1, 8);
      _manualOfflineMode = manual;
      _offlineEnabledPairs = pairs;
      _downloadedResources = downloaded;
    });

    _subscribeOnlineStream();
  }

  Future<void> _checkConnectivity() async {
    try {
      final results = await Connectivity().checkConnectivity();
      final offlineNow = results.every((r) => r == ConnectivityResult.none);
      if (mounted) setState(() => _isDeviceOffline = offlineNow);
    } catch (_) {}
  }

  void _subscribeOnlineStream() {
    _resourceSub?.cancel();
    if (_isDeviceOffline) {
      setState(() => _isLoading = false);
      return;
    }
    _resourceSub = _service
        .streamResources(universityId: _effectiveUniId)
        .listen(
      (items) {
        if (!mounted) return;
        setState(() {
          _onlineResources = items;
          _isLoading = false;
        });
      },
      onError: (_) {
        if (mounted) setState(() => _isLoading = false);
      },
    );
  }

  Future<void> _reloadLocalCache() async {
    final pairs = await _offline.getOfflineEnabledPairs();
    final downloaded = await _offline.getDownloadedResources(
      universityId: _effectiveUniId,
    );
    final updatedOnline = await _offline.annotateWithLocalState(
      _onlineResources,
    );
    if (!mounted) return;
    setState(() {
      _offlineEnabledPairs = pairs;
      _downloadedResources = downloaded;
      _onlineResources = updatedOnline;
    });
  }

  Future<void> _selectSemester(int sem) async {
    setState(() {
      _activeSemester = sem;
      _selectedSubjectFilter = null;
    });
    if (!_isTestInjected) {
      await _service.saveActiveSemester(sem);
    }
  }

  Future<void> _openBranchPicker() async {
    _searchFocusNode.unfocus();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AcademicBranchPickerSheet(
        selectedBranch: _selectedBranch,
        profileBranch: _profileBranch,
        branches: widget.branches,
        onSelect: (branch) async {
          setState(() {
            _selectedBranch = branch;
            _selectedSubjectFilter = null;
          });
          if (!_isTestInjected) {
            await _service.saveSelectedBranch(branch);
          }
        },
      ),
    );
  }

  Future<void> _openUniversityPicker() async {
    _searchFocusNode.unfocus();
    await Navigator.push(
      context,
      buildForwardRoute(const UniversitySelectionScreen()),
    );
    if (!mounted) return;
    final nextId = _normalizeUniId(U.cachedUniversityId);
    final nextName = U.cachedUniversityName.trim();
    if (nextId != _activeUniversityId || nextName != _activeUniversityName) {
      _onUniversityChanged();
    }
  }

  void _openContextSheet() {
    _searchFocusNode.unfocus();
    final displayUni = _activeUniversityName.isNotEmpty
        ? _activeUniversityName
        : (_activeUniversityId == 'default'
            ? 'Select college'
            : _activeUniversityId);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AcademicContextSheet(
        activeSemester: _activeSemester,
        selectedBranch: _selectedBranch,
        universityName: displayUni,
        isOfflineMode: _isOfflineMode,
        isLocalSemesterEnabled: _isActivePairOfflineEnabled,
        isDeviceOffline: _isDeviceOffline,
        onSelectSemester: _selectSemester,
        onSwitchBranch: _openBranchPicker,
        onSwitchUniversity: _openUniversityPicker,
        onToggleLocalSemester: _toggleLocalSemesterSwitch,
        onToggleOfflineMode: _toggleManualOfflineMode,
        onOpenDownloads: () => _openDownloadScreen(),
      ),
    );
  }

  void _openTagPicker() {
    _searchFocusNode.unfocus();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AcademicTagPickerSheet(
        tags: _availableTags,
        selectedTag: _selectedTagFilter,
        onSelect: (tag) => setState(() => _selectedTagFilter = tag),
      ),
    );
  }

  void _openCoursePicker() {
    _searchFocusNode.unfocus();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AcademicCoursePickerSheet(
        courses: _availableCourses,
        selectedCourse: _selectedSubjectFilter,
        onSelect: (course) => setState(() => _selectedSubjectFilter = course),
      ),
    );
  }

  Future<void> _toggleLocalSemesterSwitch(bool turnOn) async {
    if (_isOfflineMode) return;
    if (turnOn) {
      await _offline.setPairOfflineEnabled(
        _activeUniversityId,
        _selectedBranch,
        _activeSemester,
        true,
      );
      if (!mounted) return;
      await _openDownloadScreen(autoStart: true);
    } else {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Remove local semester files?'),
          content: Text(
            'Remove downloaded files for $_selectedBranch Sem $_activeSemester?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Remove'),
            ),
          ],
        ),
      );
      if (confirm == true) {
        await _offline.clearForBranchSemester(
          _activeUniversityId,
          _selectedBranch,
          _activeSemester,
        );
        if (mounted) {
          await _reloadLocalCache();
          if (!mounted) return;
          showUtopiaSnackBar(
            context,
            message: 'Removed local copies for Sem $_activeSemester',
            tone: UtopiaSnackBarTone.info,
          );
        }
      }
    }
  }

  Future<void> _toggleManualOfflineMode(bool enable) async {
    HapticFeedback.selectionClick();
    if (!_isTestInjected) {
      await _offline.setManualOfflineMode(enable);
      await _reloadLocalCache();
    }
    if (!mounted) return;
    setState(() => _manualOfflineMode = enable);
    showUtopiaSnackBar(
      context,
      message: enable
          ? 'Offline mode active — showing only downloaded files'
          : 'Back online',
      tone: UtopiaSnackBarTone.info,
    );
  }

  Future<void> _openDownloadScreen({bool autoStart = false}) async {
    await Navigator.push(
      context,
      buildForwardRoute(
        AcademicsDownloadScreen(
          universityId: _effectiveUniId,
          branch: _selectedBranch,
          activeSemester: _activeSemester,
          isOfflineMode: _isOfflineMode,
          autoStartDownload: autoStart,
        ),
      ),
    );
    if (mounted && !_isTestInjected) await _reloadLocalCache();
  }

  Future<void> _openUploadScreen() async {
    if (_isOfflineMode) return;
    if (_moderationState.isAcademicsUploadRestricted) {
      _showUploadRestrictedDialog();
      return;
    }
    if (!_moderationState.canUploadAcademics) {
      _showModeratorVerificationRequiredDialog();
      return;
    }
    _searchFocusNode.unfocus();
    final existingSubjects = _availableCoursesFor(
      branch: _selectedBranch,
      semester: _activeSemester,
    )
        .map((c) => c.name)
        .where(
          (name) =>
              name.toLowerCase() !=
              AcademicResource.generalSubjectLabel.toLowerCase(),
        )
        .toList();

    final created = await Navigator.push<AcademicResource>(
      context,
      buildForwardRoute(
        AcademicsUploadScreen(
          initialBranch: _selectedBranch,
          initialSemester: _activeSemester,
          branches: widget.branches,
          universityId: _effectiveUniId,
          existingSubjects: existingSubjects,
          initialSubject: _selectedSubjectFilter,
        ),
      ),
    );

    if (!mounted || created == null) return;
    setState(() {
      _selectedBranch = created.branch;
      _activeSemester = created.semester;
    });
    await _service.saveSelectedBranch(created.branch);
    await _service.saveActiveSemester(created.semester);
    if (mounted) {
      showUtopiaSnackBar(
        context,
        message: 'Published "${created.title}" to Sem ${created.semester}',
        tone: UtopiaSnackBarTone.success,
      );
    }
  }

  void _showUploadRestrictedDialog() {
    final cs = Theme.of(context).colorScheme;
    final until = _moderationState.academicsUploadBannedUntil;
    final reason = _moderationState.academicsUploadBanReason;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cs.surfaceContainerHigh,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Icon(Icons.upload_file_outlined, color: cs.error, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Uploads Restricted',
                style: GoogleFonts.inter(
                  color: cs.onSurface,
                  fontWeight: FontWeight.w700,
                  fontSize: 17,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          'Your permission to upload Academics resources has been restricted by an administrator.\n\n'
          'Duration: ${until != null ? ModerationService.formatExpiry(until) : 'Permanent'}\n'
          'Reason: ${reason.isNotEmpty ? reason : 'Not specified'}',
          style: GoogleFonts.inter(
            color: cs.onSurfaceVariant,
            fontSize: 13.5,
            height: 1.45,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Close', style: TextStyle(color: cs.primary)),
          ),
        ],
      ),
    );
  }

  void _showModeratorVerificationRequiredDialog() {
    final cs = Theme.of(context).colorScheme;
    final expired = _moderationState.revokedReason == '30_day_inactivity';
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: cs.surfaceContainerLowest,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 22),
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
              const SizedBox(height: 18),
              Text.rich(
                TextSpan(
                  text: expired ? 're-verify' : 'verify',
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.9,
                  ),
                  children: [
                    TextSpan(
                      text: '.',
                      style: TextStyle(color: cs.primary),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(
                expired
                    ? '30d inactive · Re-verify to upload.'
                    : 'Moderator verification required to upload.',
                style: GoogleFonts.inter(
                  color: cs.onSurfaceVariant,
                  fontSize: 13.5,
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                height: 50,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.push(
                      context,
                      buildForwardRoute(const BecomeModeratorScreen()),
                    );
                  },
                  child: Text(
                    expired ? 'Re-verify now' : 'Become a Moderator',
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<AcademicResource> get _sourceList =>
      _isOfflineMode ? _downloadedResources : _onlineResources;

  List<AcademicResource> get _filteredResources {
    return _sourceList.where((r) {
      if (_isOfflineMode && !r.isDownloadedLocally) return false;
      if (_hasExplicitUniversityScope &&
          r.universityId.trim().toLowerCase() != _activeUniversityId) {
        return false;
      }
      return r.matchesFilters(
        query: _searchQuery,
        activeSemester: _activeSemester,
        searchScope: _searchScope,
        selectedBranch: _selectedBranch,
        typeFilter: _selectedTypeFilter,
        tagFilter: _selectedTagFilter,
        subjectFilter: _selectedSubjectFilter,
      );
    }).toList();
  }

  List<AcademicCourseSummary> _availableCoursesFor({
    required String branch,
    required int semester,
    AcademicSearchScope scope = AcademicSearchScope.currentSemester,
  }) {
    final grouped = <String, ({String displayName, int count})>{};
    for (final r in _sourceList) {
      if (_isOfflineMode && !r.isDownloadedLocally) continue;
      if (_hasExplicitUniversityScope &&
          r.universityId.trim().toLowerCase() != _activeUniversityId) {
        continue;
      }
      final matchesScope = r.matchesFilters(
        query: '',
        activeSemester: semester,
        searchScope: scope,
        selectedBranch: branch,
      );
      if (!matchesScope) continue;
      final label = r.normalizedSubject;
      final key = label.toLowerCase();
      final existing = grouped[key];
      grouped[key] = (
        displayName: existing?.displayName ?? label,
        count: (existing?.count ?? 0) + 1,
      );
    }

    final list = grouped.values
        .map((e) => AcademicCourseSummary(name: e.displayName, count: e.count))
        .toList();
    list.sort((a, b) {
      final aGen = a.name.toLowerCase() ==
          AcademicResource.generalSubjectLabel.toLowerCase();
      final bGen = b.name.toLowerCase() ==
          AcademicResource.generalSubjectLabel.toLowerCase();
      if (aGen != bGen) return aGen ? 1 : -1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  List<AcademicCourseSummary> get _availableCourses => _availableCoursesFor(
        branch: _selectedBranch,
        semester: _activeSemester,
        scope: _searchScope,
      );

  List<String> get _availableTags {
    final set = <String>{};
    for (final r in _sourceList) {
      if (_isOfflineMode && !r.isDownloadedLocally) continue;
      if (_hasExplicitUniversityScope &&
          r.universityId.trim().toLowerCase() != _activeUniversityId) {
        continue;
      }
      set.addAll(r.tags);
    }
    return set.toList();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = _filteredResources;
    final candidateId = AcademicResource.extractPastedResourceId(_searchQuery);
    final showIdPreviewCard = _idLookupResult != null &&
        !filtered.any((r) => r.id == _idLookupResult!.id);
    final showIdLookupAction = !showIdPreviewCard &&
        candidateId != null &&
        filtered.isEmpty &&
        !_isOfflineMode &&
        !_isTestInjected;
    final courses = _availableCourses;
    final showCourseDirectory = _selectedSubjectFilter == null &&
        _searchQuery.trim().isEmpty &&
        _selectedTypeFilter == null &&
        _selectedTagFilter == null &&
        _searchScope == AcademicSearchScope.currentSemester &&
        courses.length >= 2;
    final downloadedCount = _downloadedResources.length;

    final scaffold = Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      // Upload option AUTO-HIDDEN on offline mode
      floatingActionButton: _isOfflineMode
          ? null
          : FloatingActionButton(
              onPressed: _openUploadScreen,
              tooltip: _moderationState.isAcademicsUploadRestricted
                  ? 'Uploads restricted'
                  : (_moderationState.canUploadAcademics
                      ? 'Upload resource'
                      : 'Become a Moderator to upload'),
              backgroundColor: _moderationState.isAcademicsUploadRestricted
                  ? cs.errorContainer
                  : (_moderationState.canUploadAcademics
                      ? cs.primaryContainer
                      : cs.surfaceContainerHigh),
              foregroundColor: _moderationState.isAcademicsUploadRestricted
                  ? cs.onErrorContainer
                  : (_moderationState.canUploadAcademics
                      ? cs.onPrimaryContainer
                      : cs.primary),
              elevation: 0,
              child: Icon(
                _moderationState.isAcademicsUploadRestricted
                    ? Icons.lock_outline_rounded
                    : (_moderationState.canUploadAcademics
                        ? Icons.add_rounded
                        : Icons.verified_user_outlined),
              ),
            ),
      body: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 760;
            final isDesktopBar = constraints.maxWidth >= 860;
            final maxWidth = isWide ? 1140.0 : 620.0;
            final textScale =
                MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
            final resourceCardExtent =
                (160.0 * textScale.clamp(1.0, 1.35)).ceilToDouble();
            final courseCardExtent =
                (144.0 * textScale.clamp(1.0, 1.35)).ceilToDouble();
            final resourceCols = constraints.maxWidth >= 980 ? 3 : 2;
            final courseCols = constraints.maxWidth >= 1000 ? 4 : 3;

            Widget buildResourceCard(int index) {
              final item = filtered[index];
              return AcademicResourceCard(
                resource: item,
                isOfflineMode: _isOfflineMode,
                isGridCard: isWide,
                showSemesterBadge:
                    _searchScope == AcademicSearchScope.allSemesters,
                showBranchBadge:
                    _selectedBranch == AcademicResource.allBranchesValue,
                onTap: () => _openDetail(item),
                onLongPress: () => _openResourceLongPressMenu(item),
              ).animate().fadeIn(
                    duration: 200.ms,
                    delay: (index.clamp(0, 6) * 24).ms,
                  );
            }

            final searchPill = AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              height: isDesktopBar ? 44 : 50,
              decoration: BoxDecoration(
                color: _isSearchFocused
                    ? cs.surfaceContainerHighest
                    : cs.surfaceContainerHigh,
                borderRadius: M3Shapes.fullRadius,
                border: Border.all(
                  color: _isSearchFocused ? cs.primary : Colors.transparent,
                  width: 1.4,
                ),
              ),
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
              child: Row(
                children: [
                  Icon(
                    Icons.search_rounded,
                    color: _isSearchFocused ? cs.primary : cs.onSurfaceVariant,
                    size: 19,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      focusNode: _searchFocusNode,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (value) {
                        final cid =
                            AcademicResource.extractPastedResourceId(value);
                        if (cid == null) return;
                        if (_idLookupResult != null &&
                            _idLookupResult!.id.toLowerCase() ==
                                cid.toLowerCase()) {
                          unawaited(_openDetail(_idLookupResult!));
                        } else {
                          unawaited(_lookupResourceById(cid, openIfFound: true));
                        }
                      },
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                      decoration: InputDecoration(
                        hintText: _searchScope ==
                                AcademicSearchScope.currentSemester
                            ? 'Search Sem $_activeSemester...'
                            : 'Search all semesters...',
                        hintStyle: GoogleFonts.inter(
                          color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                          fontSize: 13.5,
                        ),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        isDense: true,
                        filled: false,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  if (_searchQuery.isNotEmpty) ...[
                    GestureDetector(
                      onTap: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Icon(
                          Icons.close_rounded,
                          size: 17,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _searchScope =
                            _searchScope == AcademicSearchScope.currentSemester
                                ? AcademicSearchScope.allSemesters
                                : AcademicSearchScope.currentSemester;
                      });
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: _searchScope == AcademicSearchScope.allSemesters
                            ? cs.primaryContainer
                            : cs.surfaceContainer,
                        borderRadius: M3Shapes.fullRadius,
                      ),
                      child: Text(
                        _searchScope == AcademicSearchScope.currentSemester
                            ? 'Sem $_activeSemester'
                            : 'All Sem',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: _searchScope == AcademicSearchScope.allSemesters
                              ? cs.onPrimaryContainer
                              : cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );

            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => _searchFocusNode.unfocus(),
              child: CustomScrollView(
                physics: const BouncingScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  // ── 1. Interceptor Header (`academics.` + quiet Sem/Branch subtitle) ──
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        isWide ? 24 : 20,
                        20,
                        isWide ? 20 : 16,
                        12,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          if (Navigator.canPop(context) ||
                              _selectedSubjectFilter != null) ...[
                            IconButton(
                              onPressed: () {
                                if (_selectedSubjectFilter != null) {
                                  setState(() => _selectedSubjectFilter = null);
                                } else {
                                  Navigator.pop(context);
                                }
                              },
                              icon: const Icon(Icons.arrow_back_rounded),
                              color: cs.onSurface,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                            ),
                            const SizedBox(width: 12),
                          ],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text.rich(
                                  TextSpan(
                                    text: 'academics',
                                    style: AppearancePrefs.displayStyle(
                                      color: cs.onSurface,
                                      fontSize: 32,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -1.2,
                                    ),
                                    children: [
                                      TextSpan(
                                        text: '.',
                                        style: TextStyle(color: cs.primary),
                                      ),
                                    ],
                                  ),
                                  maxLines: 1,
                                ),
                                const SizedBox(height: 2),
                                GestureDetector(
                                  onTap: _openContextSheet,
                                  behavior: HitTestBehavior.opaque,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          'Sem $_activeSemester • $_selectedBranch',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.inter(
                                            color: cs.onSurfaceVariant,
                                            fontSize: 13,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      Icon(
                                        Icons.keyboard_arrow_down_rounded,
                                        size: 16,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (isDesktopBar) ...[
                            SizedBox(
                              width: constraints.maxWidth >= 1060 ? 380 : 300,
                              child: searchPill,
                            ),
                            const SizedBox(width: 8),
                          ],
                          // Quiet Downloads Icon
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              IconButton(
                                onPressed: () => _openDownloadScreen(),
                                tooltip: 'Downloads',
                                icon: Icon(
                                  _isOfflineMode
                                      ? Icons.offline_pin_rounded
                                      : Icons.download_for_offline_outlined,
                                  color: _isOfflineMode
                                      ? cs.primary
                                      : cs.onSurfaceVariant,
                                  size: 23,
                                ),
                              ),
                              if (downloadedCount > 0)
                                Positioned(
                                  right: 10,
                                  top: 10,
                                  child: Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: cs.primary,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          IconButton(
                            onPressed: _openContextSheet,
                            tooltip: 'Semester & branch',
                            icon: Icon(
                              Icons.tune_rounded,
                              color: cs.onSurfaceVariant,
                              size: 22,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // ── Offline Mode Indicator (Only when offline) ──
                  if (_isOfflineMode)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          isWide ? 24 : 20,
                          0,
                          isWide ? 24 : 20,
                          12,
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: isWide ? 480 : double.infinity,
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainer,
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.cloud_off_rounded,
                                    size: 17,
                                    color: cs.primary,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Offline • Downloaded only',
                                      style: GoogleFonts.inter(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: cs.onSurface,
                                      ),
                                    ),
                                  ),
                                  if (!_isDeviceOffline && _manualOfflineMode)
                                    TextButton(
                                      onPressed: () =>
                                          _toggleManualOfflineMode(false),
                                      style: TextButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                        ),
                                      ),
                                      child: const Text('Go Online'),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                  // ── 2. Unified Search Pill on Mobile / Narrow Views ──
                  if (!isDesktopBar)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                        child: searchPill,
                      ),
                    ),

                  // ── 3. Quiet Minimal Filter Strip (1 line, like PeopleScreen) ──
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(0, 0, 0, 14),
                      child: SizedBox(
                        height: 36,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          children: [
                            _MinimalFilterPill(
                              label: 'All',
                              selected: _selectedTypeFilter == null &&
                                  _selectedTagFilter == null &&
                                  _selectedSubjectFilter == null,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() {
                                  _selectedTypeFilter = null;
                                  _selectedTagFilter = null;
                                  _selectedSubjectFilter = null;
                                });
                              },
                            ),
                            const SizedBox(width: 8),
                            if (courses.isNotEmpty) ...[
                              _MinimalFilterPill(
                                label: _selectedSubjectFilter ?? 'Courses',
                                selected: _selectedSubjectFilter != null,
                                trailingIcon: Icons.keyboard_arrow_down_rounded,
                                onTap: _openCoursePicker,
                              ),
                              const SizedBox(width: 8),
                            ],
                            ...[
                              AcademicResourceType.text,
                              AcademicResourceType.file,
                              AcademicResourceType.image,
                              if (!_isOfflineMode) AcademicResourceType.link,
                            ].map((type) {
                              final active = _selectedTypeFilter == type;
                              return Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: _MinimalFilterPill(
                                  label: switch (type) {
                                    AcademicResourceType.text => 'Notes',
                                    AcademicResourceType.file => 'Files',
                                    AcademicResourceType.image => 'Images',
                                    AcademicResourceType.link => 'Links',
                                  },
                                  selected: active,
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    setState(() {
                                      _selectedTypeFilter =
                                          active ? null : type;
                                    });
                                  },
                                ),
                              );
                            }),
                            _MinimalFilterPill(
                              label: _selectedTagFilter != null
                                  ? '#$_selectedTagFilter'
                                  : 'Tags',
                              selected: _selectedTagFilter != null,
                              trailingIcon: Icons.keyboard_arrow_down_rounded,
                              onTap: _openTagPicker,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  SliverToBoxAdapter(
                    child: DoYouKnowBox(
                      sectionId: 'academics',
                      margin: EdgeInsets.fromLTRB(
                        isWide ? 24 : 20,
                        0,
                        isWide ? 24 : 20,
                        14,
                      ),
                      tips: [
                        DoYouKnowTip(
                          title: 'Search all semesters at once',
                          description:
                              'Tap the Sem pill in search to toggle All Sem.',
                          actionLabel: _searchScope ==
                                  AcademicSearchScope.currentSemester
                              ? 'All Sem'
                              : 'Sem $_activeSemester',
                          onAction: () {
                            setState(() {
                              _searchScope = _searchScope ==
                                      AcademicSearchScope.currentSemester
                                  ? AcademicSearchScope.allSemesters
                                  : AcademicSearchScope.currentSemester;
                            });
                          },
                        ),
                        DoYouKnowTip(
                          title: 'Switch sem or branch anytime',
                          description:
                              'Tap Sem $_activeSemester • $_selectedBranch above to change scope.',
                          actionLabel: 'Change',
                          onAction: _openContextSheet,
                        ),
                        DoYouKnowTip(
                          title: 'Save notes for offline',
                          description:
                              'Download a semester to read without internet.',
                          actionLabel: 'Downloads',
                          onAction: _openDownloadScreen,
                        ),
                        const DoYouKnowTip(
                          title: 'Paste a resource ID to open',
                          description:
                              'Long-press any note to share its ID, or paste in search.',
                        ),
                      ],
                    ),
                  ),

                  if (_selectedSubjectFilter != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                        child: Row(
                          children: [
                            InkWell(
                              borderRadius: M3Shapes.fullRadius,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _selectedSubjectFilter = null);
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: cs.surfaceContainerHigh,
                                  borderRadius: M3Shapes.fullRadius,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.arrow_back_rounded,
                                      size: 14,
                                      color: cs.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Courses',
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _selectedSubjectFilter!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: cs.onSurface,
                                ),
                              ),
                            ),
                            Text(
                              '${filtered.length}',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                  if (showIdPreviewCard)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          isWide ? 24 : 20,
                          0,
                          isWide ? 24 : 20,
                          12,
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: isWide ? 480 : double.infinity,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding:
                                      const EdgeInsets.only(left: 2, bottom: 8),
                                  child: Text(
                                    'Matched by ID',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: cs.primary,
                                    ),
                                  ),
                                ),
                                AcademicResourceCard(
                                  resource: _idLookupResult!,
                                  isOfflineMode: _isOfflineMode,
                                  showSemesterBadge: true,
                                  showBranchBadge: true,
                                  onTap: () => _openDetail(_idLookupResult!),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    )
                  else if (showIdLookupAction)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          isWide ? 24 : 20,
                          0,
                          isWide ? 24 : 20,
                          12,
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: isWide ? 480 : double.infinity,
                            ),
                            child: Material(
                              color: cs.surfaceContainer,
                              borderRadius: BorderRadius.circular(18),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: _idLookupInProgress
                                    ? null
                                    : () => _lookupResourceById(
                                          candidateId,
                                          openIfFound: true,
                                        ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 14,
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.tag_rounded,
                                        size: 20,
                                        color: cs.primary,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          _idLookupInProgress
                                              ? 'Looking up ID "$candidateId"...'
                                              : 'Open resource with ID "$candidateId"',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.inter(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: cs.onSurface,
                                          ),
                                        ),
                                      ),
                                      if (_idLookupInProgress)
                                        const M3ExpressiveShapeLoader(
                                          size: 20,
                                          showContainer: false,
                                        )
                                      else
                                        Icon(
                                          Icons.arrow_forward_rounded,
                                          size: 18,
                                          color: cs.primary,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                  // ── 4. Course Directory / Resource List / Empty / Expressive Loader ──
                  if (_isLoading)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: M3ExpressiveShapeLoader(
                          size: 64,
                          label: 'Loading resources...',
                        ),
                      ),
                    )
                  else if (showCourseDirectory) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(22, 0, 22, 10),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Courses (${courses.length})',
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            Text(
                              '${filtered.length} total',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: cs.onSurfaceVariant.withValues(alpha: 0.78),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (isWide)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(24, 4, 24, 100),
                        sliver: SliverGrid.builder(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: courseCols,
                            crossAxisSpacing: 14,
                            mainAxisSpacing: 14,
                            mainAxisExtent: courseCardExtent,
                          ),
                          itemCount: courses.length,
                          itemBuilder: (context, index) {
                            final course = courses[index];
                            return AcademicCourseCard(
                              course: course,
                              isGridTile: true,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(
                                  () => _selectedSubjectFilter = course.name,
                                );
                              },
                            ).animate().fadeIn(
                                  duration: 180.ms,
                                  delay: (index.clamp(0, 6) * 20).ms,
                                );
                          },
                        ),
                      )
                    else
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 2, 20, 100),
                        sliver: SliverList.separated(
                          itemCount: courses.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            final course = courses[index];
                            return AcademicCourseCard(
                              course: course,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(
                                  () => _selectedSubjectFilter = course.name,
                                );
                              },
                            ).animate().fadeIn(
                                  duration: 180.ms,
                                  delay: (index.clamp(0, 6) * 20).ms,
                                );
                          },
                        ),
                      ),
                  ]
                  else if (filtered.isEmpty &&
                      (showIdPreviewCard || showIdLookupAction))
                    const SliverToBoxAdapter(child: SizedBox(height: 24))
                  else if (filtered.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(32, 8, 32, 80),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _isOfflineMode
                                    ? Icons.offline_pin_outlined
                                    : Icons.menu_book_rounded,
                                size: 38,
                                color: cs.onSurfaceVariant.withValues(alpha: 0.45),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                _isOfflineMode
                                    ? 'No downloaded files here'
                                    : 'Nothing in Sem $_activeSemester yet',
                                style: GoogleFonts.inter(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: cs.onSurface,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _isOfflineMode
                                    ? 'Tap Sem $_activeSemester above or switch to All Sem.'
                                    : 'Tap + to upload notes, images, or files.',
                                textAlign: TextAlign.center,
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                              if (_isOfflineMode &&
                                  _searchScope ==
                                      AcademicSearchScope.currentSemester) ...[
                                const SizedBox(height: 14),
                                TextButton(
                                  onPressed: () => setState(
                                    () => _searchScope =
                                        AcademicSearchScope.allSemesters,
                                  ),
                                  child: const Text('Show All Semesters'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    )
                  else if (isWide)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(24, 4, 24, 100),
                      sliver: SliverGrid.builder(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: resourceCols,
                          crossAxisSpacing: 14,
                          mainAxisSpacing: 14,
                          mainAxisExtent: resourceCardExtent,
                        ),
                        itemCount: filtered.length,
                        itemBuilder: (context, index) => buildResourceCard(index),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(20, 2, 20, 100),
                      sliver: SliverList.separated(
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) =>
                            buildResourceCard(index),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  ),
    );
    if (widget.onRegisterBackHandler != null) {
      return scaffold;
    }
    return PopScope(
      canPop: _selectedSubjectFilter == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectedSubjectFilter != null) {
          setState(() => _selectedSubjectFilter = null);
        }
      },
      child: scaffold,
    );
  }
}

class _MinimalFilterPill extends StatelessWidget {
  final String label;
  final bool selected;
  final IconData? trailingIcon;
  final VoidCallback onTap;

  const _MinimalFilterPill({
    required this.label,
    required this.selected,
    this.trailingIcon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: M3Shapes.fullRadius,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: selected ? cs.primaryContainer : cs.surfaceContainer,
            borderRadius: M3Shapes.fullRadius,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color:
                      selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                ),
              ),
              if (trailingIcon != null) ...[
                const SizedBox(width: 3),
                Icon(
                  trailingIcon,
                  size: 15,
                  color:
                      selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

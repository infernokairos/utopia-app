import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart';
import '../services/appearance_prefs.dart';
import '../services/attendance_cache_service.dart';
import '../services/do_you_know_service.dart';
import '../services/secure_storage_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/animated_attendance_percentage.dart';
import '../widgets/desktop_shell_scope.dart';
import '../widgets/home_attendance_cards.dart';
import '../widgets/theme_style_sheet.dart';
import '../widgets/utopia_snackbar.dart';

/// Minimal Interceptor-inspired Appearance Studio: "Make Utopia your own".
class AppearanceScreen extends StatefulWidget {
  const AppearanceScreen({super.key});

  @override
  State<AppearanceScreen> createState() => _AppearanceScreenState();
}

class _AppearanceScreenState extends State<AppearanceScreen> {
  late final TextEditingController _customLineController;
  final FocusNode _customLineFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    unawaited(AppearancePrefs.load());
    unawaited(HomeAttendancePrefs.load());
    unawaited(DoYouKnowService.instance.ensureLoaded());
    _customLineController = TextEditingController(
      text: AppearancePrefs.customGreetingTextNotifier.value,
    );
  }

  @override
  void dispose() {
    _customLineController.dispose();
    _customLineFocus.dispose();
    super.dispose();
  }

  Future<void> _toggleDarkMode(bool isDark) async {
    HapticFeedback.selectionClick();
    final nextKey = U.counterpartKey(U.currentThemeKey, isDark);
    await persistSelectedThemeKey(nextKey);
  }

  Future<void> _applyLook(AppearanceLookPreset look) async {
    HapticFeedback.selectionClick();
    final isDark = appThemeNotifier.value.isDark;
    final nextThemeKey = look.resolveThemeKey(isDark);
    await persistSelectedThemeKey(nextThemeKey);
    await AppearancePrefs.applyLookState(look);
  }

  Future<void> _resetDefaults() async {
    HapticFeedback.lightImpact();
    final isDark = appThemeNotifier.value.isDark;
    final defaultKey = isDark
        ? 'interceptor-default-dark'
        : 'interceptor-default-light';
    await persistSelectedThemeKey(defaultKey);
    await AppearancePrefs.resetAll();
    await HomeAttendancePrefs.setVariant(HomeAttendanceVariant.gyroShip);
    await HomeAttendancePrefs.setColorByPercentage(true);
    await AttendanceIncreasePrefs.setTransition(
      AttendanceIncreaseTransition.odometerRoll,
    );
    _customLineController.clear();
    if (mounted) {
      showUtopiaSnackBar(
        context,
        message: 'Appearance reset to defaults',
        tone: UtopiaSnackBarTone.info,
      );
    }
  }

  Future<void> _openAttendanceCardPicker() async {
    HomeAttendanceSnapshot? preview = HomeAttendancePrefs.cachedSnapshot;
    if (preview == null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final savedTarget = prefs.getDouble('attendance_target');
        final targetRatio =
            (savedTarget == 0.65 || savedTarget == 0.75) ? savedTarget! : 0.75;
        final credentials = await SecureStorageService.getCredentials();
        final roll = credentials?['rollNumber'];
        if (roll != null && roll.isNotEmpty) {
          final cached = await AttendanceCacheService.load(roll);
          if (cached != null) {
            final pct = (cached.data['overallPercentage'] as num?)?.toDouble();
            final attended =
                (cached.data['totalAttended'] as num?)?.toInt() ?? 0;
            final total = (cached.data['totalClasses'] as num?)?.toInt() ?? 0;
            if (pct != null && pct > 0) {
              preview = HomeAttendanceSnapshot(
                hasSelectedUniversity: true,
                isConnected: true,
                overallPercentage: pct,
                totalAttended: attended,
                totalClasses: total,
                targetRatio: targetRatio,
                lastFetched: cached.cachedAt,
              );
            }
          }
        }
      } catch (_) {}
    }

    if (!mounted) return;
    await showAttendanceCardStyleSheet(context, previewSnapshot: preview);
  }

  Future<void> _openAttendanceAnimPicker() async {
    double? samplePct = HomeAttendancePrefs.cachedSnapshot?.overallPercentage;
    if (samplePct == null) {
      try {
        final credentials = await SecureStorageService.getCredentials();
        final roll = credentials?['rollNumber'];
        if (roll != null && roll.isNotEmpty) {
          final cached = await AttendanceCacheService.load(roll);
          final pct = (cached?.data['overallPercentage'] as num?)?.toDouble();
          if (pct != null && pct > 0) {
            samplePct = pct;
          }
        }
      } catch (_) {}
    }

    if (!mounted) return;
    await showAttendanceAnimationStyleSheet(
      context,
      sampleCurrentPercentage: samplePct,
    );
  }

  Future<void> _openShortcutsSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _HomeShortcutsSheet(),
    );
  }

  String _firstName() {
    try {
      final raw = (FirebaseAuth.instance.currentUser?.displayName ?? '').trim();
      if (raw.isEmpty) return '';
      return raw.split(RegExp(r'\s+')).first;
    } catch (_) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = isDesktopLayout(context);

    return ListenableBuilder(
      listenable: Listenable.merge([
        appThemeNotifier,
        AppearancePrefs.revisionNotifier,
        HomeAttendancePrefs.variantNotifier,
        HomeAttendancePrefs.colorByPercentageNotifier,
        AttendanceIncreasePrefs.transitionNotifier,
        DoYouKnowService.instance,
      ]),
      builder: (context, _) {
        final cs = Theme.of(context).colorScheme;
        final activeTheme = appThemeNotifier.value;
        final isDark = activeTheme.isDark;
        final fontStyle = AppearancePrefs.fontStyleNotifier.value;
        final wordmarkStyle = AppearancePrefs.wordmarkStyleNotifier.value;
        final greetingStyle = AppearancePrefs.greetingStyleNotifier.value;
        final customLine = AppearancePrefs.customGreetingTextNotifier.value;
        final exploreStyle = AppearancePrefs.exploreCardStyleNotifier.value;
        final amoled = AppearancePrefs.amoledDarkNotifier.value;
        final compactNav = AppearancePrefs.compactNavBarNotifier.value;
        final visibleShortcuts = AppearancePrefs.visibleShortcuts;
        final looks = appearanceLooksForBrightness(isDark);
        final activeLook = AppearancePrefs.matchingLook(
          activeTheme.key,
          isDark: isDark,
        );

        final quickThemes = _quickThemesFor(isDark);
        final isDefaultState = AppearancePrefs.isDefault &&
            (activeTheme.accentId == 'default') &&
            HomeAttendancePrefs.variantNotifier.value ==
                HomeAttendanceVariant.gyroShip &&
            HomeAttendancePrefs.colorByPercentageNotifier.value &&
            AttendanceIncreasePrefs.transitionNotifier.value ==
                AttendanceIncreaseTransition.odometerRoll;

        return Scaffold(
          backgroundColor: cs.surfaceContainerLowest,
          body: SafeArea(
            child: ListView(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                isDesktop ? 32 : 20,
                isDesktop ? 24 : 14,
                isDesktop ? 32 : 20,
                40,
              ),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: isDesktop ? 720 : 620),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // ── Quiet Interceptor Header ──
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            IconButton(
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.arrow_back_rounded),
                              color: cs.onSurface,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              tooltip: 'Back',
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text.rich(
                                    TextSpan(
                                      text: 'appearance',
                                      style: fontStyle.display(
                                        fontSize: 30,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -1.0,
                                        color: cs.onSurface,
                                      ),
                                      children: [
                                        TextSpan(
                                          text: '.',
                                          style: TextStyle(color: cs.primary),
                                        ),
                                      ],
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    'Make Utopia your own',
                                    style: fontStyle.ui(
                                      fontSize: 13,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (!isDefaultState)
                              TextButton(
                                onPressed: _resetDefaults,
                                style: TextButton.styleFrom(
                                  foregroundColor: cs.onSurfaceVariant,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                                child: Text(
                                  'Reset',
                                  style: fontStyle.ui(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 18),

                        // ── Live Mini-Home Preview ──
                        _LiveHomePreviewCard(
                          fontStyle: fontStyle,
                          wordmarkStyle: wordmarkStyle,
                          greetingStyle: greetingStyle,
                          customLine: customLine,
                          exploreStyle: exploreStyle,
                          shortcuts: visibleShortcuts,
                          firstName: _firstName(),
                          attendanceVariant:
                              HomeAttendancePrefs.variantNotifier.value,
                          colorByPct:
                              HomeAttendancePrefs.colorByPercentageNotifier.value,
                        ),
                        const SizedBox(height: 22),

                        // ── Curated Looks (Designer Presets) ──
                        const _AppearanceSectionHeader('Curated looks'),
                        SizedBox(
                          height: 80,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            itemCount: looks.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 10),
                            itemBuilder: (context, index) {
                              final look = looks[index];
                              final selected = activeLook?.id == look.id;
                              return _LookPresetCard(
                                look: look,
                                selected: selected,
                                onTap: () => _applyLook(look),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 22),

                        // ── 1. Colors ──
                        const _AppearanceSectionHeader('Colors'),
                        _AppearanceGroup(
                          children: [
                            _AppearanceSwitchTile(
                              icon: isDark
                                  ? Icons.dark_mode_outlined
                                  : Icons.light_mode_outlined,
                              title: 'Dark theme',
                              subtitle: isDark ? 'On' : 'Off',
                              value: isDark,
                              onChanged: _toggleDarkMode,
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                12,
                                16,
                                14,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          'Palette · ${activeLook?.label ?? activeTheme.label}',
                                          style: fontStyle.ui(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: cs.onSurface,
                                          ),
                                        ),
                                      ),
                                      InkWell(
                                        onTap: () => showThemeStyleSheet(context),
                                        borderRadius: M3Shapes.fullRadius,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                'All 16',
                                                style: fontStyle.ui(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: cs.primary,
                                                ),
                                              ),
                                              const SizedBox(width: 2),
                                              Icon(
                                                Icons.chevron_right_rounded,
                                                size: 16,
                                                color: cs.primary,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      for (final t in quickThemes)
                                        _QuickSwatchButton(
                                          theme: t,
                                          selected: t.key == activeTheme.key,
                                          onTap: () {
                                            HapticFeedback.selectionClick();
                                            unawaited(
                                              persistSelectedThemeKey(t.key),
                                            );
                                          },
                                        ),
                                      _CustomEyedropperSwatch(
                                        selected: U.isCustomThemeKey(
                                          activeTheme.key,
                                        ),
                                        onTap: () async {
                                          final initialColor =
                                              U.parseCustomThemeColor(
                                                activeTheme.key,
                                              ) ??
                                              activeTheme.primary;
                                          final picked =
                                              await showCustomColorPickerSheet(
                                                context,
                                                initialColor: initialColor,
                                                isDark: isDark,
                                              );
                                          if (picked != null) {
                                            HapticFeedback.selectionClick();
                                            await persistSelectedThemeKey(
                                              U.customThemeKey(picked, isDark),
                                            );
                                          }
                                        },
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            if (isDark)
                              _AppearanceSwitchTile(
                                icon: Icons.contrast_rounded,
                                title: 'Pure black canvas',
                                subtitle: amoled
                                    ? 'True #000000'
                                    : 'Tonal dark',
                                value: amoled,
                                onChanged: (v) {
                                  HapticFeedback.selectionClick();
                                  unawaited(AppearancePrefs.setAmoledDark(v));
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 20),

                        // ── 2. Texts & Typography ──
                        const _AppearanceSectionHeader('Texts'),
                        _AppearanceGroup(
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                14,
                                16,
                                14,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _SubLabel(
                                    title: 'Typeface',
                                    trailing: fontStyle.description,
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      for (var i = 0;
                                          i < UtopiaFontStyle.values.length;
                                          i++) ...[
                                        if (i > 0) const SizedBox(width: 8),
                                        Expanded(
                                          child: _FontSpecimenTile(
                                            style: UtopiaFontStyle.values[i],
                                            selected:
                                                UtopiaFontStyle.values[i] ==
                                                fontStyle,
                                            onTap: () {
                                              HapticFeedback.selectionClick();
                                              unawaited(
                                                AppearancePrefs.setFontStyle(
                                                  UtopiaFontStyle.values[i],
                                                ),
                                              );
                                            },
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                14,
                                16,
                                14,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _SubLabel(
                                    title: 'Home title',
                                    trailing: wordmarkStyle.description,
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      for (var i = 0;
                                          i < HomeWordmarkStyle.values.length;
                                          i++) ...[
                                        if (i > 0) const SizedBox(width: 8),
                                        Expanded(
                                          child: _WordmarkSpecimenTile(
                                            style: HomeWordmarkStyle.values[i],
                                            selected:
                                                HomeWordmarkStyle.values[i] ==
                                                wordmarkStyle,
                                            onTap: () {
                                              HapticFeedback.selectionClick();
                                              unawaited(
                                                AppearancePrefs
                                                    .setWordmarkStyle(
                                                  HomeWordmarkStyle.values[i],
                                                ),
                                              );
                                            },
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                14,
                                16,
                                14,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _SubLabel(
                                    title: 'Greeting line',
                                    trailing: greetingStyle.description,
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      for (var i = 0;
                                          i < HomeGreetingStyle.values.length;
                                          i++) ...[
                                        if (i > 0) const SizedBox(width: 8),
                                        Expanded(
                                          child: _SegmentPill(
                                            label:
                                                HomeGreetingStyle
                                                    .values[i]
                                                    .label,
                                            selected:
                                                HomeGreetingStyle.values[i] ==
                                                greetingStyle,
                                            onTap: () {
                                              HapticFeedback.selectionClick();
                                              unawaited(
                                                AppearancePrefs
                                                    .setGreetingStyle(
                                                  HomeGreetingStyle.values[i],
                                                ),
                                              );
                                            },
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  AnimatedSize(
                                    duration: const Duration(milliseconds: 220),
                                    curve: Curves.easeOutCubic,
                                    child:
                                        greetingStyle ==
                                                HomeGreetingStyle.custom
                                            ? Padding(
                                                padding: const EdgeInsets.only(
                                                  top: 12,
                                                ),
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    TextField(
                                                      controller:
                                                          _customLineController,
                                                      focusNode:
                                                          _customLineFocus,
                                                      maxLength: 56,
                                                      style: fontStyle.ui(
                                                        fontSize: 14,
                                                        fontWeight:
                                                            FontWeight.w500,
                                                        color: cs.onSurface,
                                                      ),
                                                      onChanged: (v) {
                                                        unawaited(
                                                          AppearancePrefs
                                                              .setCustomGreetingText(
                                                            v,
                                                          ),
                                                        );
                                                      },
                                                      decoration: InputDecoration(
                                                        counterText: '',
                                                        hintText:
                                                            'Write a short line for Home...',
                                                        hintStyle: fontStyle.ui(
                                                          fontSize: 13.5,
                                                          color: cs
                                                              .onSurfaceVariant
                                                              .withValues(
                                                                alpha: 0.7,
                                                              ),
                                                        ),
                                                        filled: true,
                                                        fillColor: cs
                                                            .surfaceContainerHigh,
                                                        contentPadding:
                                                            const EdgeInsets.symmetric(
                                                              horizontal: 14,
                                                              vertical: 12,
                                                            ),
                                                        border: OutlineInputBorder(
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                14,
                                                              ),
                                                          borderSide:
                                                              BorderSide.none,
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(height: 8),
                                                    Wrap(
                                                      spacing: 6,
                                                      runSpacing: 6,
                                                      children: [
                                                        for (final line
                                                            in kCuratedPersonalLines)
                                                          ActionChip(
                                                            label: Text(
                                                              line,
                                                              style: fontStyle.ui(
                                                                fontSize: 11.5,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w500,
                                                                color: cs
                                                                    .onSurfaceVariant,
                                                              ),
                                                            ),
                                                            backgroundColor: cs
                                                                .surfaceContainerHigh,
                                                            side:
                                                                BorderSide.none,
                                                            visualDensity:
                                                                VisualDensity
                                                                    .compact,
                                                            onPressed: () {
                                                              HapticFeedback
                                                                  .selectionClick();
                                                              _customLineController
                                                                  .text = line;
                                                              unawaited(
                                                                AppearancePrefs
                                                                    .setCustomGreetingText(
                                                                  line,
                                                                ),
                                                              );
                                                            },
                                                          ),
                                                      ],
                                                    ),
                                                  ],
                                                ),
                                              )
                                            : const SizedBox.shrink(),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),

                        // ── 3. Cards ──
                        const _AppearanceSectionHeader('Cards'),
                        _AppearanceGroup(
                          children: [
                            _AppearanceNavTile(
                              icon: Icons.style_outlined,
                              title: 'Attendance card',
                              subtitle:
                                  '${HomeAttendanceVariant.values.indexOf(HomeAttendancePrefs.variantNotifier.value) + 1} · ${HomeAttendancePrefs.variantNotifier.value.shortLabel}',
                              onTap: _openAttendanceCardPicker,
                            ),
                            _AppearanceNavTile(
                              icon: Icons.animation_rounded,
                              title: 'Percentage animation',
                              subtitle:
                                  '${AttendanceIncreaseTransition.values.indexOf(AttendanceIncreasePrefs.transitionNotifier.value) + 1} · ${AttendanceIncreasePrefs.transitionNotifier.value.shortLabel}',
                              onTap: _openAttendanceAnimPicker,
                            ),
                            _AppearanceSwitchTile(
                              icon: Icons.water_drop_outlined,
                              title: 'Color by attendance %',
                              subtitle:
                                  HomeAttendancePrefs
                                          .colorByPercentageNotifier
                                          .value
                                      ? 'Status colors'
                                      : 'App accent',
                              value: HomeAttendancePrefs
                                  .colorByPercentageNotifier
                                  .value,
                              onChanged: (v) {
                                HapticFeedback.selectionClick();
                                unawaited(
                                  HomeAttendancePrefs.setColorByPercentage(v),
                                );
                              },
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                14,
                                16,
                                14,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _SubLabel(
                                    title: 'Explore cards',
                                    trailing: exploreStyle.description,
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      for (var i = 0;
                                          i <
                                              HomeExploreCardStyle
                                                  .values
                                                  .length;
                                          i++) ...[
                                        if (i > 0) const SizedBox(width: 8),
                                        Expanded(
                                          child: _ExploreStyleCardOption(
                                            style:
                                                HomeExploreCardStyle.values[i],
                                            selected:
                                                HomeExploreCardStyle.values[i] ==
                                                exploreStyle,
                                            onTap: () {
                                              HapticFeedback.selectionClick();
                                              unawaited(
                                                AppearancePrefs
                                                    .setExploreCardStyle(
                                                  HomeExploreCardStyle
                                                      .values[i],
                                                ),
                                              );
                                            },
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            _AppearanceNavTile(
                              icon: Icons.dashboard_customize_outlined,
                              title: 'Home shortcuts',
                              subtitle:
                                  '${visibleShortcuts.length} of ${HomeShortcutId.values.length} shown',
                              onTap: _openShortcutsSheet,
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),

                        // ── 4. Interface ──
                        const _AppearanceSectionHeader('Interface'),
                        _AppearanceGroup(
                          children: [
                            _AppearanceSwitchTile(
                              icon: Icons.dock_outlined,
                              title: 'Compact bottom bar',
                              subtitle: compactNav
                                  ? 'Icons only'
                                  : 'Icons & labels',
                              value: compactNav,
                              onChanged: (v) {
                                HapticFeedback.selectionClick();
                                unawaited(AppearancePrefs.setCompactNavBar(v));
                              },
                            ),
                            _AppearanceSwitchTile(
                              icon: Icons.lightbulb_outline_rounded,
                              title: 'Discovery tips',
                              subtitle: DoYouKnowService
                                      .instance
                                      .isPermanentlyDisabled
                                  ? 'Hidden'
                                  : (DoYouKnowService
                                          .instance
                                          .hasPermanentlyDisabledSections
                                      ? '${DoYouKnowService.instance.permanentlyDisabledSections.length} hidden'
                                      : 'Shown across app'),
                              value: !DoYouKnowService
                                  .instance
                                  .isPermanentlyDisabled,
                              onChanged: (enabled) {
                                HapticFeedback.selectionClick();
                                if (enabled) {
                                  unawaited(
                                    DoYouKnowService.instance.resetForSelf(),
                                  );
                                } else {
                                  unawaited(
                                    DoYouKnowService.instance.disableForever(),
                                  );
                                }
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  List<AppTheme> _quickThemesFor(bool isDark) {
    final all = U.themesForBrightness(isDark);
    const preferredIds = [
      'default',
      'royal-blue',
      'sage',
      'terracotta',
      'crimson',
      'antique',
    ];
    final picked = <AppTheme>[];
    for (final id in preferredIds) {
      final match = all.where((t) => t.accentId == id).firstOrNull;
      if (match != null) picked.add(match);
    }
    return picked;
  }
}

class _LiveHomePreviewCard extends StatelessWidget {
  const _LiveHomePreviewCard({
    required this.fontStyle,
    required this.wordmarkStyle,
    required this.greetingStyle,
    required this.customLine,
    required this.exploreStyle,
    required this.shortcuts,
    required this.firstName,
    required this.attendanceVariant,
    required this.colorByPct,
  });

  final UtopiaFontStyle fontStyle;
  final HomeWordmarkStyle wordmarkStyle;
  final HomeGreetingStyle greetingStyle;
  final String customLine;
  final HomeExploreCardStyle exploreStyle;
  final List<HomeShortcutId> shortcuts;
  final String firstName;
  final HomeAttendanceVariant attendanceVariant;
  final bool colorByPct;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final previewShortcuts = shortcuts.take(2).toList();
    final attColor = attendanceTierColor(
      cs,
      86.0,
      colorByPercentage: colorByPct,
    );

    final greetingLine = switch (greetingStyle) {
      HomeGreetingStyle.dynamic =>
        firstName.isNotEmpty
            ? 'Fresh slate today, $firstName.'
            : 'Fresh slate today.',
      HomeGreetingStyle.minimal =>
        firstName.isNotEmpty ? 'Hey $firstName.' : 'Ready.',
      HomeGreetingStyle.custom =>
        customLine.isNotEmpty ? customLine : kCuratedPersonalLines.first,
      HomeGreetingStyle.hidden => '',
    };

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.28),
          width: 0.8,
        ),
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _PreviewWordmark(style: wordmarkStyle),
                const Spacer(),
                Icon(
                  Icons.notifications_none_rounded,
                  size: 16,
                  color: cs.onSurfaceVariant,
                ),
              ],
            ),
            if (greetingStyle != HomeGreetingStyle.hidden) ...[
              const SizedBox(height: 8),
              Text(
                'SAT, DEC 26',
                style: fontStyle.ui(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.65),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                greetingLine,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: fontStyle.ui(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  letterSpacing: -0.2,
                  color: cs.onSurface,
                ),
              ),
            ],
            const SizedBox(height: 12),

            // Mini Attendance Card representation
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.22),
                  width: 0.8,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: attColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Attendance · ${attendanceVariant.shortLabel}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: fontStyle.ui(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Text(
                    '86.0%',
                    style: fontStyle.display(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: attColor,
                    ),
                  ),
                ],
              ),
            ),

            if (previewShortcuts.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  for (var i = 0; i < previewShortcuts.length; i++) ...[
                    if (i > 0) const SizedBox(width: 10),
                    Expanded(
                      child: _MiniExplorePreviewTile(
                        shortcut: previewShortcuts[i],
                        style: exploreStyle,
                        fontStyle: fontStyle,
                      ),
                    ),
                  ],
                  if (previewShortcuts.length == 1) const Spacer(),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PreviewWordmark extends StatelessWidget {
  const _PreviewWordmark({required this.style});

  final HomeWordmarkStyle style;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return switch (style) {
      HomeWordmarkStyle.classicLeaf => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Utopia',
            style: TextStyle(
              fontFamily: 'OrangeAvenue',
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: cs.onSurface,
              letterSpacing: -0.4,
              height: 1.05,
            ),
          ),
          const SizedBox(width: 3),
          Transform.rotate(
            angle: 30 * 3.1415926535 / 180,
            child: Transform.scale(
              scaleX: -1,
              child: Image.asset(
                'assets/focus screen/leaves.png',
                width: 13,
                height: 13,
                fit: BoxFit.contain,
                color: cs.primary,
                colorBlendMode: BlendMode.srcIn,
              ),
            ),
          ),
        ],
      ),
      HomeWordmarkStyle.interceptor => Text.rich(
        TextSpan(
          text: 'utopia',
          style: GoogleFonts.inter(
            fontSize: 21,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.8,
            color: cs.onSurface,
            height: 1.05,
          ),
          children: [
            TextSpan(text: '.', style: TextStyle(color: cs.primary)),
          ],
        ),
      ),
      HomeWordmarkStyle.editorial => Text.rich(
        TextSpan(
          text: 'Utopia',
          style: GoogleFonts.newsreader(
            fontSize: 23,
            fontWeight: FontWeight.w600,
            fontStyle: FontStyle.italic,
            letterSpacing: -0.5,
            color: cs.onSurface,
            height: 1.05,
          ),
          children: [
            TextSpan(text: '.', style: TextStyle(color: cs.primary)),
          ],
        ),
      ),
      HomeWordmarkStyle.mono => Text.rich(
        TextSpan(
          text: 'UTOPIA',
          style: GoogleFonts.jetBrainsMono(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.2,
            color: cs.onSurface,
            height: 1.05,
          ),
          children: [
            TextSpan(text: '_', style: TextStyle(color: cs.primary)),
          ],
        ),
      ),
    };
  }
}

class _MiniExplorePreviewTile extends StatelessWidget {
  const _MiniExplorePreviewTile({
    required this.shortcut,
    required this.style,
    required this.fontStyle,
  });

  final HomeShortcutId shortcut;
  final HomeExploreCardStyle style;
  final UtopiaFontStyle fontStyle;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isBlueprint = style == HomeExploreCardStyle.blueprint;

    return Container(
      height: 62,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isBlueprint ? cs.surfaceContainerLow : cs.surfaceContainer,
        borderRadius: BorderRadius.circular(isBlueprint ? 12 : 14),
        border: isBlueprint
            ? Border.all(
                color: cs.outlineVariant.withValues(alpha: 0.45),
                width: 0.8,
              )
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              if (style == HomeExploreCardStyle.tonal)
                Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Icon(
                    shortcut.icon,
                    size: 12,
                    color: cs.onPrimaryContainer,
                  ),
                )
              else if (style == HomeExploreCardStyle.blueprint)
                Text(
                  shortcut.indexCode,
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    color: cs.primary,
                  ),
                )
              else
                Icon(
                  shortcut.icon,
                  size: 14,
                  color: style == HomeExploreCardStyle.editorial
                      ? cs.primary
                      : cs.onSurfaceVariant,
                ),
              const Spacer(),
              Icon(
                Icons.arrow_outward_rounded,
                size: 11,
                color: cs.onSurfaceVariant.withValues(alpha: 0.45),
              ),
            ],
          ),
          Text(
            shortcut.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style == HomeExploreCardStyle.editorial
                ? fontStyle.display(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  )
                : fontStyle.ui(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
          ),
        ],
      ),
    );
  }
}

class _LookPresetCard extends StatelessWidget {
  const _LookPresetCard({
    required this.look,
    required this.selected,
    required this.onTap,
  });

  final AppearanceLookPreset look;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final swatchColor = look.previewColor;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 112,
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: selected
                ? cs.primaryContainer.withValues(alpha: 0.45)
                : cs.surfaceContainer,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected
                  ? cs.primary
                  : cs.outlineVariant.withValues(alpha: 0.22),
              width: selected ? 1.6 : 0.8,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: swatchColor,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: cs.outlineVariant.withValues(alpha: 0.5),
                        width: 0.8,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Aa',
                    style: look.fontStyle.display(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: cs.onSurface,
                    ),
                  ),
                  const Spacer(),
                  if (selected)
                    Icon(
                      Icons.check_circle_rounded,
                      size: 15,
                      color: cs.primary,
                    ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    look.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                  Text(
                    look.tagline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 10.5,
                      color: cs.onSurfaceVariant,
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
}

class _QuickSwatchButton extends StatelessWidget {
  const _QuickSwatchButton({
    required this.theme,
    required this.selected,
    required this.onTap,
  });

  final AppTheme theme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: theme.label,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 36,
          height: 36,
          padding: const EdgeInsets.all(2.5),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? cs.primary : Colors.transparent,
              width: 2,
            ),
          ),
          child: ChromeTriToneSwatch(theme: theme),
        ),
      ),
    );
  }
}

class _CustomEyedropperSwatch extends StatelessWidget {
  const _CustomEyedropperSwatch({
    required this.selected,
    required this.onTap,
  });

  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: 'Custom color',
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 36,
          height: 36,
          padding: const EdgeInsets.all(2.5),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? cs.primary : Colors.transparent,
              width: 2,
            ),
          ),
          child: Container(
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.colorize_rounded,
              size: 16,
              color: cs.onPrimaryContainer,
            ),
          ),
        ),
      ),
    );
  }
}

class _FontSpecimenTile extends StatelessWidget {
  const _FontSpecimenTile({
    required this.style,
    required this.selected,
    required this.onTap,
  });

  final UtopiaFontStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? cs.primaryContainer.withValues(alpha: 0.48)
                : cs.surfaceContainerHigh.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? cs.primary : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Column(
            children: [
              Text(
                'Aa',
                style: style.display(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: selected ? cs.primary : cs.onSurface,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                style.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WordmarkSpecimenTile extends StatelessWidget {
  const _WordmarkSpecimenTile({
    required this.style,
    required this.selected,
    required this.onTap,
  });

  final HomeWordmarkStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sample = switch (style) {
      HomeWordmarkStyle.classicLeaf => Text(
        'Utopia',
        style: TextStyle(
          fontFamily: 'OrangeAvenue',
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: selected ? cs.primary : cs.onSurface,
        ),
      ),
      HomeWordmarkStyle.interceptor => Text.rich(
        TextSpan(
          text: 'utopia',
          style: GoogleFonts.inter(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
            color: cs.onSurface,
          ),
          children: [
            TextSpan(text: '.', style: TextStyle(color: cs.primary)),
          ],
        ),
      ),
      HomeWordmarkStyle.editorial => Text.rich(
        TextSpan(
          text: 'Utopia',
          style: GoogleFonts.newsreader(
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
            fontStyle: FontStyle.italic,
            color: cs.onSurface,
          ),
          children: [
            TextSpan(text: '.', style: TextStyle(color: cs.primary)),
          ],
        ),
      ),
      HomeWordmarkStyle.mono => Text(
        'UTOPIA',
        style: GoogleFonts.jetBrainsMono(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: selected ? cs.primary : cs.onSurface,
        ),
      ),
    };

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? cs.primaryContainer.withValues(alpha: 0.48)
                : cs.surfaceContainerHigh.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? cs.primary : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Column(
            children: [
              SizedBox(
                height: 22,
                child: Center(child: FittedBox(child: sample)),
              ),
              const SizedBox(height: 3),
              Text(
                style.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExploreStyleCardOption extends StatelessWidget {
  const _ExploreStyleCardOption({
    required this.style,
    required this.selected,
    required this.onTap,
  });

  final HomeExploreCardStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = selected ? cs.primary : cs.onSurfaceVariant;

    Widget glyph() {
      return switch (style) {
        HomeExploreCardStyle.iconic => Stack(
          alignment: Alignment.center,
          children: [
            Icon(Icons.grid_view_rounded, size: 18, color: fg.withValues(alpha: 0.45)),
          ],
        ),
        HomeExploreCardStyle.editorial => Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(width: 18, height: 3, decoration: BoxDecoration(color: fg, borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 3),
            Container(width: 11, height: 2, decoration: BoxDecoration(color: fg.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(2))),
          ],
        ),
        HomeExploreCardStyle.tonal => Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            color: selected ? cs.primary.withValues(alpha: 0.2) : cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(Icons.layers_rounded, size: 12, color: fg),
        ),
        HomeExploreCardStyle.blueprint => Container(
          width: 22,
          height: 18,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: fg, width: 1.1),
          ),
          alignment: Alignment.topLeft,
          padding: const EdgeInsets.all(2.5),
          child: Text(
            '01',
            style: GoogleFonts.jetBrainsMono(
              fontSize: 6.5,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ),
      };
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? cs.primaryContainer.withValues(alpha: 0.48)
                : cs.surfaceContainerHigh.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? cs.primary : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Column(
            children: [
              SizedBox(height: 24, child: Center(child: glyph())),
              const SizedBox(height: 4),
              Text(
                style.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SegmentPill extends StatelessWidget {
  const _SegmentPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
          decoration: BoxDecoration(
            color: selected
                ? cs.primaryContainer.withValues(alpha: 0.5)
                : cs.surfaceContainerHigh.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? cs.primary : Colors.transparent,
              width: 1.4,
            ),
          ),
          child: Center(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? cs.onSurface : cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SubLabel extends StatelessWidget {
  const _SubLabel({required this.title, required this.trailing});

  final String title;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Text(
          title,
          style: AppearancePrefs.uiStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            trailing,
            textAlign: TextAlign.end,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppearancePrefs.uiStyle(
              fontSize: 11.5,
              color: cs.onSurfaceVariant.withValues(alpha: 0.8),
            ),
          ),
        ),
      ],
    );
  }
}

class _AppearanceSectionHeader extends StatelessWidget {
  const _AppearanceSectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 12, bottom: 8),
      child: Text(
        title,
        style: AppearancePrefs.uiStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
          color: cs.onSurfaceVariant.withValues(alpha: 0.85),
        ),
      ),
    );
  }
}

class _AppearanceGroup extends StatelessWidget {
  const _AppearanceGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 1,
                indent: 16,
                endIndent: 16,
                color: cs.outlineVariant.withValues(alpha: 0.22),
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _AppearanceNavTile extends StatelessWidget {
  const _AppearanceNavTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            children: [
              SizedBox(
                width: 34,
                child: Center(
                  child: Icon(icon, size: 21, color: cs.onSurfaceVariant),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppearancePrefs.uiStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -0.2,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 1.5),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppearancePrefs.uiStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.82),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: cs.onSurfaceVariant.withValues(alpha: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AppearanceSwitchTile extends StatelessWidget {
  const _AppearanceSwitchTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(
            children: [
              SizedBox(
                width: 34,
                child: Center(
                  child: Icon(icon, size: 21, color: cs.onSurfaceVariant),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppearancePrefs.uiStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -0.2,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 1.5),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppearancePrefs.uiStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.82),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Switch.adaptive(
                value: value,
                activeTrackColor: cs.primary,
                onChanged: onChanged,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Clean reorder + visibility sheet for Home Explore shortcuts.
class _HomeShortcutsSheet extends StatelessWidget {
  const _HomeShortcutsSheet();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final media = MediaQuery.of(context);
    final availableH = (media.size.height - media.padding.top).clamp(
      0.0,
      media.size.height,
    );
    final maxH = (media.size.height * 0.78).clamp(0.0, availableH);

    return SafeArea(
      bottom: false,
      child: Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 560,
            maxHeight: maxH,
          ),
          child: Material(
            color: cs.surfaceContainer,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: false,
            child: ListenableBuilder(
              listenable: AppearancePrefs.revisionNotifier,
              builder: (context, _) {
                final order = AppearancePrefs.shortcutOrderNotifier.value;
                final hidden = AppearancePrefs.hiddenShortcutsNotifier.value;

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 12),
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: cs.onSurfaceVariant.withValues(alpha: 0.35),
                          borderRadius: M3Shapes.fullRadius,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 14, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Home shortcuts',
                                  style: AppearancePrefs.displayStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: cs.onSurface,
                                  ),
                                ),
                                Text(
                                  'Drag to reorder · toggle to show on Home',
                                  style: AppearancePrefs.uiStyle(
                                    fontSize: 12.5,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.close_rounded),
                            color: cs.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: ReorderableListView.builder(
                        shrinkWrap: true,
                        buildDefaultDragHandles: false,
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                        itemCount: order.length,
                        onReorderItem: (oldIndex, newIndex) {
                          HapticFeedback.selectionClick();
                          final updated = List<HomeShortcutId>.from(order);
                          final moved = updated.removeAt(oldIndex);
                          updated.insert(newIndex, moved);
                          unawaited(AppearancePrefs.setShortcutOrder(updated));
                        },
                        itemBuilder: (context, index) {
                          final id = order[index];
                          final visible = !hidden.contains(id);
                          return Container(
                            key: ValueKey(id),
                            margin: const EdgeInsets.only(bottom: 8),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 2,
                              ),
                              leading: ReorderableDragStartListener(
                                index: index,
                                child: Icon(
                                  Icons.drag_handle_rounded,
                                  color: cs.onSurfaceVariant.withValues(
                                    alpha: 0.7,
                                  ),
                                ),
                              ),
                              title: Row(
                                children: [
                                  Icon(
                                    id.icon,
                                    size: 18,
                                    color: visible
                                        ? cs.primary
                                        : cs.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      id.title,
                                      style: AppearancePrefs.uiStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w600,
                                        color: visible
                                            ? cs.onSurface
                                            : cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              trailing: Switch.adaptive(
                                value: visible,
                                activeTrackColor: cs.primary,
                                onChanged: (val) {
                                  HapticFeedback.selectionClick();
                                  unawaited(
                                    AppearancePrefs.setShortcutVisible(id, val),
                                  );
                                },
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    ),
    );
  }
}

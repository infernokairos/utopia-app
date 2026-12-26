import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../main.dart';
import '../services/cache_service.dart';

/// Applies [themeKey] immediately and persists it locally and to Firestore.
Future<void> persistSelectedThemeKey(String themeKey) async {
  U.applyTheme(themeKey);
  try {
    await CacheService().saveAppSetting('theme_accent', themeKey);
  } catch (_) {}
  try {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
        'themeAccent': themeKey,
      }, SetOptions(merge: true));
    }
  } catch (_) {}
}

/// Opens the Chrome-style Theme Color selector sheet (Dark/Light + 16 swatches + Custom).
Future<String?> showThemeStyleSheet(BuildContext context) async {
  final initialThemeKey = U.currentThemeKey;
  final selectedKey = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => ThemeStyleSheet(currentKey: initialThemeKey),
  );

  final finalKey = selectedKey ?? U.currentThemeKey;
  if (finalKey != initialThemeKey) {
    await persistSelectedThemeKey(finalKey);
  }
  return finalKey;
}

/// Opens the 2D HSV + hex custom color picker sheet.
Future<Color?> showCustomColorPickerSheet(
  BuildContext context, {
  required Color initialColor,
  required bool isDark,
}) {
  return showModalBottomSheet<Color>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _CustomColorPickerSheet(
      initialColor: initialColor,
      isDark: isDark,
    ),
  );
}

class ThemeStyleSheet extends StatefulWidget {
  const ThemeStyleSheet({super.key, required this.currentKey});

  final String currentKey;

  @override
  State<ThemeStyleSheet> createState() => _ThemeStyleSheetState();
}

class _ThemeStyleSheetState extends State<ThemeStyleSheet> {
  Future<void> _openCustomColorPicker(AppTheme activeTheme) async {
    final isDark = activeTheme.isDark;
    final initialColor =
        U.parseCustomThemeColor(activeTheme.key) ?? activeTheme.primary;
    final picked = await showCustomColorPickerSheet(
      context,
      initialColor: initialColor,
      isDark: isDark,
    );
    if (picked != null && mounted) {
      HapticFeedback.selectionClick();
      U.applyTheme(U.customThemeKey(picked, isDark));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppTheme>(
      valueListenable: appThemeNotifier,
      builder: (context, activeTheme, _) {
        final cs = activeTheme.colorScheme;
        final isDark = activeTheme.isDark;
        final accents = U.themesForBrightness(isDark);
        final isCustomActive = U.isCustomThemeKey(activeTheme.key);

        return SafeArea(
          bottom: false,
          child: Align(
            alignment: Alignment.bottomCenter,
            heightFactor: 1.0,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainer,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(28),
                  ),
                ),
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: cs.onSurfaceVariant.withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Theme color',
                                style: GoogleFonts.inter(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  color: cs.onSurface,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                isCustomActive
                                    ? '${activeTheme.label} · ${activeTheme.description}'
                                    : activeTheme.label,
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: cs.primary,
                                ),
                              ),
                            ],
                          ),
                          IconButton(
                            icon: Icon(
                              Icons.close_rounded,
                              color: cs.onSurfaceVariant,
                              size: 20,
                            ),
                            onPressed: () =>
                                Navigator.pop(context, activeTheme.key),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // Dark Theme Toggle
                      InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          final nextKey = U.counterpartKey(
                            activeTheme.key,
                            !isDark,
                          );
                          U.applyTheme(nextKey);
                        },
                        borderRadius: BorderRadius.circular(16),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                isDark
                                    ? Icons.dark_mode_outlined
                                    : Icons.light_mode_outlined,
                                color: cs.primary,
                                size: 22,
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Dark theme',
                                      style: GoogleFonts.inter(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: cs.onSurface,
                                      ),
                                    ),
                                    Text(
                                      isDark ? 'On' : 'Off',
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Switch.adaptive(
                                value: isDark,
                                activeTrackColor: cs.primary,
                                onChanged: (val) {
                                  HapticFeedback.selectionClick();
                                  final nextKey = U.counterpartKey(
                                    activeTheme.key,
                                    val,
                                  );
                                  U.applyTheme(nextKey);
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Chrome-style 4x4 Tri-Tone Color Grid + Custom Eyedropper
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 4,
                              crossAxisSpacing: 10,
                              mainAxisSpacing: 10,
                              childAspectRatio: 1.0,
                            ),
                        itemCount: accents.length + 1,
                        itemBuilder: (context, index) {
                          if (index == accents.length) {
                            return _ChromeColorTile(
                              tileColor: cs.surfaceContainerHigh,
                              isSelected: isCustomActive,
                              checkBgColor: cs.primary,
                              checkFgColor: cs.onPrimary,
                              tooltip: 'Custom color',
                              onTap: () => _openCustomColorPicker(activeTheme),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: cs.primaryContainer,
                                  shape: BoxShape.circle,
                                ),
                                child: Center(
                                  child: Icon(
                                    Icons.colorize_rounded,
                                    size: 22,
                                    color: cs.onPrimaryContainer,
                                  ),
                                ),
                              ),
                            );
                          }

                          final t = accents[index];
                          final isSelected = t.key == activeTheme.key;

                          return _ChromeColorTile(
                            tileColor: cs.surfaceContainerHigh,
                            isSelected: isSelected,
                            checkBgColor: cs.primary,
                            checkFgColor: cs.onPrimary,
                            tooltip: t.label,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              U.applyTheme(t.key);
                            },
                            child: ChromeTriToneSwatch(theme: t),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        );
      },
    );
  }
}

class _ChromeColorTile extends StatelessWidget {
  const _ChromeColorTile({
    required this.tileColor,
    required this.isSelected,
    required this.checkBgColor,
    required this.checkFgColor,
    required this.tooltip,
    required this.onTap,
    required this.child,
  });

  final Color tileColor;
  final bool isSelected;
  final Color checkBgColor;
  final Color checkFgColor;
  final String tooltip;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: tileColor,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(11),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(child: child),
                if (isSelected)
                  Positioned(
                    top: -2,
                    right: -2,
                    child: Container(
                      width: 21,
                      height: 21,
                      decoration: BoxDecoration(
                        color: checkBgColor,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: tileColor,
                          width: 2,
                        ),
                      ),
                      child: Icon(
                        Icons.check_rounded,
                        size: 13,
                        color: checkFgColor,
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
}

/// Tri-tone circular Material 3 swatch matching Chrome's theme grid.
class ChromeTriToneSwatch extends StatelessWidget {
  const ChromeTriToneSwatch({super.key, required this.theme});

  final AppTheme theme;

  @override
  Widget build(BuildContext context) {
    final cs = theme.colorScheme;
    final isDark = theme.isDark;
    final topColor = isDark ? cs.primaryContainer : cs.primary;
    final bottomLeftColor = isDark ? cs.primary : cs.primaryContainer;
    final bottomRightColor = Color.lerp(
      cs.secondaryContainer,
      cs.outline,
      isDark ? 0.42 : 0.25,
    )!;

    return ClipOval(
      child: Column(
        children: [
          Expanded(
            child: Container(color: topColor),
          ),
          Expanded(
            child: Row(
              children: [
                Expanded(child: Container(color: bottomLeftColor)),
                Expanded(child: Container(color: bottomRightColor)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CustomColorPickerSheet extends StatefulWidget {
  const _CustomColorPickerSheet({
    required this.initialColor,
    required this.isDark,
  });

  final Color initialColor;
  final bool isDark;

  @override
  State<_CustomColorPickerSheet> createState() =>
      _CustomColorPickerSheetState();
}

class _CustomColorPickerSheetState extends State<_CustomColorPickerSheet> {
  late HSVColor _hsv;
  late final TextEditingController _hexController;
  bool _editingHex = false;

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(widget.initialColor);
    _hexController = TextEditingController(text: _formatHex(_hsv.toColor()));
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  String _formatHex(Color color) {
    final rgb = color.toARGB32() & 0x00FFFFFF;
    return rgb.toRadixString(16).padLeft(6, '0').toUpperCase();
  }

  void _updateHsv(HSVColor next) {
    setState(() {
      _hsv = next;
      if (!_editingHex) {
        _hexController.text = _formatHex(next.toColor());
      }
    });
  }

  void _onHexChanged(String value) {
    final clean = value.replaceAll('#', '').trim();
    if (clean.length == 6) {
      final parsed = int.tryParse(clean, radix: 16);
      if (parsed != null) {
        setState(() {
          _hsv = HSVColor.fromColor(Color(0xFF000000 | parsed));
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pickedColor = _hsv.toColor();
    final previewTheme = AppTheme.fromSeed(
      key: 'preview',
      accentId: 'custom',
      label: 'Custom',
      description: '#${_formatHex(pickedColor)}',
      seedColor: pickedColor,
      brightness: widget.isDark ? Brightness.dark : Brightness.light,
    );
    final cs = previewTheme.colorScheme;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SafeArea(
        bottom: false,
        child: Align(
          alignment: Alignment.bottomCenter,
          heightFactor: 1.0,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Container(
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(28),
                ),
              ),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: cs.onSurfaceVariant.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        SizedBox(
                          width: 42,
                          height: 42,
                          child: ChromeTriToneSwatch(theme: previewTheme),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Custom color',
                                style: GoogleFonts.inter(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: cs.onSurface,
                                ),
                              ),
                              Text(
                                '#${_formatHex(pickedColor)}',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(
                            Icons.close_rounded,
                            color: cs.onSurfaceVariant,
                            size: 20,
                          ),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // 2D Saturation / Value Picker
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final width = constraints.maxWidth;
                        const height = 176.0;
                        void updateFromLocal(Offset pos) {
                          final s = (pos.dx / width).clamp(0.0, 1.0);
                          final v = 1.0 - (pos.dy / height).clamp(0.0, 1.0);
                          _editingHex = false;
                          _updateHsv(_hsv.withSaturation(s).withValue(v));
                        }

                        return GestureDetector(
                          onPanDown: (d) => updateFromLocal(d.localPosition),
                          onPanUpdate: (d) => updateFromLocal(d.localPosition),
                          child: SizedBox(
                            width: width,
                            height: height,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(16),
                              child: Stack(
                                children: [
                                  Container(
                                    color: HSVColor.fromAHSV(1, _hsv.hue, 1, 1)
                                        .toColor(),
                                  ),
                                  Container(
                                    decoration: const BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [
                                          Colors.white,
                                          Color(0x00FFFFFF),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Container(
                                    decoration: const BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Color(0x00000000),
                                          Colors.black,
                                        ],
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    left: (_hsv.saturation * width - 11).clamp(
                                      0.0,
                                      width - 22,
                                    ),
                                    top: ((1.0 - _hsv.value) * height - 11)
                                        .clamp(0.0, height - 22),
                                    child: Container(
                                      width: 22,
                                      height: 22,
                                      decoration: BoxDecoration(
                                        color: pickedColor,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: Colors.white,
                                          width: 2.5,
                                        ),
                                        boxShadow: const [
                                          BoxShadow(
                                            color: Colors.black38,
                                            blurRadius: 4,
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
                      },
                    ),
                    const SizedBox(height: 14),

                    // Rainbow Hue Bar
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final width = constraints.maxWidth;
                        const height = 28.0;
                        void updateHue(Offset pos) {
                          final hue =
                              ((pos.dx / width).clamp(0.0, 1.0)) * 360.0;
                          _editingHex = false;
                          _updateHsv(_hsv.withHue(hue));
                        }

                        return GestureDetector(
                          onPanDown: (d) => updateHue(d.localPosition),
                          onPanUpdate: (d) => updateHue(d.localPosition),
                          child: SizedBox(
                            width: width,
                            height: height,
                            child: Stack(
                              alignment: Alignment.centerLeft,
                              children: [
                                Container(
                                  height: 18,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(9),
                                    gradient: const LinearGradient(
                                      colors: [
                                        Color(0xFFFF0000),
                                        Color(0xFFFFFF00),
                                        Color(0xFF00FF00),
                                        Color(0xFF00FFFF),
                                        Color(0xFF0000FF),
                                        Color(0xFFFF00FF),
                                        Color(0xFFFF0000),
                                      ],
                                    ),
                                  ),
                                ),
                                Positioned(
                                  left: ((_hsv.hue / 360.0) * width - 12).clamp(
                                    0.0,
                                    width - 24,
                                  ),
                                  child: Container(
                                    width: 24,
                                    height: 24,
                                    decoration: BoxDecoration(
                                      color: HSVColor.fromAHSV(
                                        1,
                                        _hsv.hue,
                                        1,
                                        1,
                                      ).toColor(),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Colors.white,
                                        width: 2.5,
                                      ),
                                      boxShadow: const [
                                        BoxShadow(
                                          color: Colors.black38,
                                          blurRadius: 4,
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
                    ),
                    const SizedBox(height: 14),

                    // Hex input & Apply row
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _hexController,
                            onTap: () => _editingHex = true,
                            onChanged: _onHexChanged,
                            maxLength: 6,
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'[0-9a-fA-F]'),
                              ),
                            ],
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: cs.onSurface,
                            ),
                            decoration: InputDecoration(
                              counterText: '',
                              prefixText: '# ',
                              prefixStyle: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurfaceVariant,
                              ),
                              filled: true,
                              fillColor: cs.surfaceContainerHigh,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: cs.primary,
                            foregroundColor: cs.onPrimary,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 14,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () => Navigator.pop(context, pickedColor),
                          child: Text(
                            'Apply',
                            style: GoogleFonts.inter(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    );
  }
}

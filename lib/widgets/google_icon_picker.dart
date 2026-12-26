import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/google_icon_service.dart';
import '../theme/m3_expressive_theme.dart';
import 'm3_expressive_shape_loader.dart';

/// Renders either a fetched online Google Icon SVG (when [iconId] is set and
/// available) or seamlessly falls back to [fallbackIcon].
class OnlineGoogleIcon extends StatefulWidget {
  final String? iconId;
  final IconData fallbackIcon;
  final double size;
  final Color? color;
  final GoogleIconService? service;

  const OnlineGoogleIcon({
    super.key,
    required this.iconId,
    required this.fallbackIcon,
    this.size = 24,
    this.color,
    this.service,
  });

  @override
  State<OnlineGoogleIcon> createState() => _OnlineGoogleIconState();
}

class _OnlineGoogleIconState extends State<OnlineGoogleIcon> {
  GoogleIconService get _service => widget.service ?? GoogleIconService.instance;
  String? _svg;
  String? _loadingForId;

  @override
  void initState() {
    super.initState();
    _resolveSvg();
  }

  @override
  void didUpdateWidget(covariant OnlineGoogleIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.iconId != widget.iconId) {
      _resolveSvg();
    }
  }

  void _resolveSvg() {
    final id = widget.iconId?.trim();
    if (id == null || id.isEmpty) {
      _svg = null;
      _loadingForId = null;
      return;
    }

    final cached = _service.getCachedSvgSync(id);
    if (cached != null) {
      _svg = cached;
      _loadingForId = null;
      return;
    }

    _svg = null;
    _loadingForId = id;
    _service.getOrFetchSvg(id).then((fetched) {
      if (!mounted || widget.iconId?.trim() != id) return;
      setState(() {
        _svg = fetched;
        _loadingForId = null;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final effectiveColor = widget.color ?? IconTheme.of(context).color;
    final svg = _svg;

    if (svg != null && svg.isNotEmpty) {
      return SvgPicture.string(
        svg,
        width: widget.size,
        height: widget.size,
        colorFilter: effectiveColor != null
            ? ColorFilter.mode(effectiveColor, BlendMode.srcIn)
            : null,
      );
    }

    if (_loadingForId != null && widget.size <= 32) {
      return SizedBox(
        width: widget.size,
        height: widget.size,
        child: Center(
          child: SizedBox(
            width: widget.size * 0.55,
            height: widget.size * 0.55,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: effectiveColor?.withValues(alpha: 0.65),
            ),
          ),
        ),
      );
    }

    return Icon(
      widget.fallbackIcon,
      size: widget.size,
      color: effectiveColor,
    );
  }
}

/// Opens the online Google Icons search & picker modal, styled cleanly for both
/// PC desktop dialogs and mobile bottom sheets.
Future<String?> showGoogleIconPicker(
  BuildContext context, {
  required String itemKey,
  required String itemLabel,
  String? initialIconId,
  bool persistSelection = true,
  GoogleIconService? service,
}) async {
  final svc = service ?? GoogleIconService.instance;
  await svc.ensureInitialized();
  if (!context.mounted) return null;

  final isWide = MediaQuery.sizeOf(context).width >= 720;
  final currentId = initialIconId ?? svc.customIconsNotifier.value[itemKey];

  if (isWide) {
    return showDialog<String?>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680, maxHeight: 680),
          child: GoogleIconPickerSheet(
            itemKey: itemKey,
            itemLabel: itemLabel,
            initialIconId: currentId,
            persistSelection: persistSelection,
            service: svc,
            isDialog: true,
          ),
        ),
      ),
    );
  }

  return showModalBottomSheet<String?>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: SafeArea(
        bottom: false,
        child: DraggableScrollableSheet(
          initialChildSize: 0.84,
          minChildSize: 0.55,
          maxChildSize: 0.94,
          expand: false,
          builder: (_, _) => GoogleIconPickerSheet(
            itemKey: itemKey,
            itemLabel: itemLabel,
            initialIconId: currentId,
            persistSelection: persistSelection,
            service: svc,
            isDialog: false,
          ),
        ),
      ),
    ),
  );
}

class GoogleIconPickerSheet extends StatefulWidget {
  final String itemKey;
  final String itemLabel;
  final String? initialIconId;
  final bool persistSelection;
  final GoogleIconService? service;
  final bool isDialog;

  const GoogleIconPickerSheet({
    super.key,
    required this.itemKey,
    required this.itemLabel,
    this.initialIconId,
    this.persistSelection = true,
    this.service,
    this.isDialog = false,
  });

  @override
  State<GoogleIconPickerSheet> createState() => _GoogleIconPickerSheetState();
}

class _GoogleIconPickerSheetState extends State<GoogleIconPickerSheet> {
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();

  GoogleIconService get _service => widget.service ?? GoogleIconService.instance;

  Timer? _debounce;
  GoogleIconStyle _style = GoogleIconStyle.rounded;
  String _query = '';
  bool _isLoading = true;
  String? _errorText;

  Map<String, List<String>> _categories = const {};
  String _selectedCategory = 'All';
  List<GoogleIconSearchEntry> _displayedIcons = const [];

  @override
  void initState() {
    super.initState();
    _loadCatalog();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog() async {
    setState(() {
      _isLoading = true;
      _errorText = null;
    });
    try {
      final cats = await _service.fetchCategories();
      if (!mounted) return;
      _categories = cats;
      _applyCategoryFilter();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorText = 'Unable to load Google Icons online. Check your connection.';
      });
    }
  }

  void _applyCategoryFilter() {
    if (_query.trim().isNotEmpty) {
      _runSearch(_query);
      return;
    }
    final List<String> raw;
    if (_selectedCategory == 'All') {
      final combined = <String>[];
      for (final list in _categories.values) {
        combined.addAll(list.take(16));
      }
      raw = combined;
    } else {
      raw = _categories[_selectedCategory] ?? const [];
    }
    setState(() {
      _isLoading = false;
      _errorText = null;
      _displayedIcons = _service.filterIconsForStyle(
        raw,
        style: _style,
        maxResults: 120,
      );
    });
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    setState(() => _query = trimmed);
    if (trimmed.isEmpty) {
      _applyCategoryFilter();
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 280), () {
      _runSearch(trimmed);
    });
  }

  Future<void> _runSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      _applyCategoryFilter();
      return;
    }

    setState(() {
      _isLoading = true;
      _errorText = null;
    });

    try {
      final results = await _service.searchIcons(
        trimmed,
        style: _style,
        limit: 160,
      );
      if (!mounted || _query != trimmed) return;
      setState(() {
        _isLoading = false;
        _displayedIcons = results;
      });
    } catch (e) {
      if (!mounted || _query != trimmed) return;
      setState(() {
        _isLoading = false;
        _errorText = 'Search failed. Please try again.';
      });
    }
  }

  Future<void> _selectIcon(String? iconId) async {
    HapticFeedback.selectionClick();
    if (widget.persistSelection) {
      await _service.setCustomIcon(widget.itemKey, iconId);
    } else if (iconId != null && iconId.isNotEmpty) {
      _service.getOrFetchSvg(iconId);
    }
    if (mounted) {
      Navigator.pop(context, iconId ?? '');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final categoryNames = <String>['All', ..._categories.keys];

    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: widget.isDialog
            ? BorderRadius.circular(28)
            : const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          if (!widget.isDialog)
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 2),
              child: Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant,
                    borderRadius: M3Shapes.fullRadius,
                  ),
                ),
              ),
            ),

          // Header
          Padding(
            padding: EdgeInsets.fromLTRB(22, widget.isDialog ? 18 : 8, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Google Icons',
                        style: GoogleFonts.inter(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.5,
                          color: cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Pick any online icon for ${widget.itemLabel}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.initialIconId != null &&
                    widget.initialIconId!.isNotEmpty)
                  TextButton(
                    onPressed: () => _selectIcon(null),
                    child: const Text('Reset'),
                  ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  tooltip: 'Close',
                  icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),

          // Search Box
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
            child: Container(
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                borderRadius: M3Shapes.fullRadius,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.search_rounded,
                    size: 19,
                    color: cs.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      focusNode: _searchFocusNode,
                      autofocus: widget.isDialog,
                      textInputAction: TextInputAction.search,
                      onChanged: _onQueryChanged,
                      onSubmitted: _runSearch,
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        color: cs.onSurface,
                      ),
                      decoration: InputDecoration(
                        hintText:
                            'Search any Google icon (e.g. atom, flask, robot)...',
                        hintStyle: GoogleFonts.inter(
                          fontSize: 13.5,
                          color: cs.onSurfaceVariant.withValues(alpha: 0.7),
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
                  if (_query.isNotEmpty)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        _searchController.clear();
                        _onQueryChanged('');
                      },
                      icon: Icon(
                        Icons.close_rounded,
                        size: 17,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ),

          // Style Selector Pills (Rounded / Outlined / Filled / Sharp)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: SizedBox(
              height: 32,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final style in GoogleIconStyle.values) ...[
                    ChoiceChip(
                      selected: _style == style,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      label: Text(style.label),
                      labelStyle: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight:
                            _style == style ? FontWeight.w700 : FontWeight.w500,
                        color: _style == style
                            ? cs.onPrimaryContainer
                            : cs.onSurfaceVariant,
                      ),
                      backgroundColor: cs.surfaceContainer,
                      selectedColor: cs.primaryContainer,
                      side: BorderSide.none,
                      shape: const StadiumBorder(),
                      onSelected: (_) {
                        if (_style == style) return;
                        setState(() => _style = style);
                        if (_query.isNotEmpty) {
                          _runSearch(_query);
                        } else {
                          _applyCategoryFilter();
                        }
                      },
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          ),

          // Online Category Strip (shown when browsing without a query)
          if (_query.isEmpty && categoryNames.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SizedBox(
                height: 32,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: categoryNames.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (_, index) {
                    final cat = categoryNames[index];
                    final active = _selectedCategory == cat;
                    return ChoiceChip(
                      selected: active,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      label: Text(cat),
                      labelStyle: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        color: active
                            ? cs.onSecondaryContainer
                            : cs.onSurfaceVariant,
                      ),
                      backgroundColor: cs.surfaceContainerLow,
                      selectedColor: cs.secondaryContainer,
                      side: BorderSide(
                        color: active
                            ? Colors.transparent
                            : cs.outlineVariant.withValues(alpha: 0.25),
                      ),
                      shape: const StadiumBorder(),
                      onSelected: (_) {
                        setState(() => _selectedCategory = cat);
                        _applyCategoryFilter();
                      },
                    );
                  },
                ),
              ),
            ),

          // Results Grid
          Expanded(
            child: _buildBody(cs),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(ColorScheme cs) {
    if (_isLoading) {
      return const Center(
        child: M3ExpressiveShapeLoader(
          size: 60,
          label: 'Fetching Google Icons...',
        ),
      );
    }

    if (_errorText != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_rounded,
                size: 34,
                color: cs.onSurfaceVariant.withValues(alpha: 0.6),
              ),
              const SizedBox(height: 10),
              Text(
                _errorText!,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: _query.isEmpty ? _loadCatalog : () => _runSearch(_query),
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    if (_displayedIcons.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'No Google icons found for "$_query"',
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 13.5,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 560
            ? 6
            : (constraints.maxWidth >= 420 ? 5 : 4);
        return GridView.builder(
          padding: EdgeInsets.fromLTRB(
            20,
            4,
            20,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 0.92,
          ),
          itemCount: _displayedIcons.length,
          itemBuilder: (context, index) {
            final entry = _displayedIcons[index];
            final selected = widget.initialIconId == entry.iconId;
            return Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => _selectIcon(entry.iconId),
                borderRadius: BorderRadius.circular(16),
                child: Ink(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? cs.primaryContainer
                        : cs.surfaceContainer,
                    borderRadius: BorderRadius.circular(16),
                    border: selected
                        ? Border.all(color: cs.primary, width: 1.5)
                        : null,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      OnlineGoogleIcon(
                        iconId: entry.iconId,
                        fallbackIcon: Icons.circle_outlined,
                        size: 26,
                        color: selected
                            ? cs.onPrimaryContainer
                            : cs.onSurface,
                        service: _service,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        entry.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: GoogleFonts.inter(
                          fontSize: 10.5,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected
                              ? cs.onPrimaryContainer
                              : cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

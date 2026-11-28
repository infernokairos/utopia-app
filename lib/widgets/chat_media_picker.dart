import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;

enum MediaPickerTab { gifs, stickers }

class _GifMediaItem {
  final String url;
  final String previewUrl;
  final double aspectRatio;

  const _GifMediaItem({
    required this.url,
    required this.previewUrl,
    required this.aspectRatio,
  });
}

/// Modern, minimal bottom sheet picker for online GIFs and stickers.
class ChatMediaPickerSheet extends StatefulWidget {
  final ValueChanged<String> onSelectGif;
  final ValueChanged<String> onSelectSticker;
  final MediaPickerTab initialTab;

  const ChatMediaPickerSheet({
    super.key,
    required this.onSelectGif,
    required this.onSelectSticker,
    this.initialTab = MediaPickerTab.gifs,
  });

  static Future<void> show(
    BuildContext context, {
    required ValueChanged<String> onSelectGif,
    required ValueChanged<String> onSelectSticker,
    MediaPickerTab initialTab = MediaPickerTab.gifs,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ChatMediaPickerSheet(
        onSelectGif: onSelectGif,
        onSelectSticker: onSelectSticker,
        initialTab: initialTab,
      ),
    );
  }

  @override
  State<ChatMediaPickerSheet> createState() => _ChatMediaPickerSheetState();
}

class _ChatMediaPickerSheetState extends State<ChatMediaPickerSheet> {
  static const String _giphyApiKey = 'GlVGYHkr3WSBnllca54iNt0yFbjz7L65';

  static const List<String> _gifCategories = [
    'Trending',
    'Reactions',
    'Memes',
    'Haha',
    'Hype',
    'Love',
    'Sad',
    'Anime',
  ];

  static const List<String> _stickerCategories = [
    'Trending',
    'Reactions',
    'Cute',
    'Memes',
    'Anime',
    'Campus',
  ];

  // Offline fallback stickers when network requests fail
  static const List<String> _fallbackStickers = [
    'https://media0.giphy.com/media/v1.Y2lkPWE1YTU4ZDcwOWUzbGJ2OHB4OWp4cTFsOWZtNW96aDR6Y2EwNHRtdXFyc2F6M2ZvaSZlcD12MV9zdGlja2Vyc19zZWFyY2gmY3Q9cw/MDJ9IbxxvDUQM/200.gif',
    'https://media4.giphy.com/media/v1.Y2lkPWE1YTU4ZDcwOWUzbGJ2OHB4OWp4cTFsOWZtNW96aDR6Y2EwNHRtdXFyc2F6M2ZvaSZlcD12MV9zdGlja2Vyc19zZWFyY2gmY3Q9cw/3oKIPnAiaMCws8nOsE/200.gif',
    'https://media2.giphy.com/media/v1.Y2lkPWE1YTU4ZDcwOWUzbGJ2OHB4OWp4cTFsOWZtNW96aDR6Y2EwNHRtdXFyc2F6M2ZvaSZlcD12MV9zdGlja2Vyc19zZWFyY2gmY3Q9cw/3o7TKTDnUxE0gpn344/200.gif',
    'https://media1.giphy.com/media/v1.Y2lkPWE1YTU4ZDcwOWUzbGJ2OHB4OWp4cTFsOWZtNW96aDR6Y2EwNHRtdXFyc2F6M2ZvaSZlcD12MV9zdGlja2Vyc19zZWFyY2gmY3Q9cw/l4FGpP4lxGGgK5CBW/200.gif',
    'https://media3.giphy.com/media/v1.Y2lkPWE1YTU4ZDcwOWUzbGJ2OHB4OWp4cTFsOWZtNW96aDR6Y2EwNHRtdXFyc2F6M2ZvaSZlcD12MV9zdGlja2Vyc19zZWFyY2gmY3Q9cw/l0MYEqEzwMWFCg8rm/200.gif',
    'https://media4.giphy.com/media/v1.Y2lkPWE1YTU4ZDcwOWUzbGJ2OHB4OWp4cTFsOWZtNW96aDR6Y2EwNHRtdXFyc2F6M2ZvaSZlcD12MV9zdGlja2Vyc19zZWFyY2gmY3Q9cw/26FLdmG4SRA3UPDPy/200.gif',
    'https://media0.giphy.com/media/v1.Y2lkPWE1YTU4ZDcwOXVjc3hhaXMzdzVydHdhYzFwM25rdXViOTQ0NmdmazdrczRtY3QzbCZlcD12MV9zdGlja2Vyc19zZWFyY2gmY3Q9cw/XUA7ZZcBl0McuVqwd8/200.gif',
    'https://media3.giphy.com/media/v1.Y2lkPWE1YTU4ZDcwOXVjc3hhaXMzdzVydHdhYzFwM25rdXViOTQ0NmdmazdrczRtY3QzbCZlcD12MV9zdGlja2Vyc19zZWFyY2gmY3Q9cw/rrasLFSTyi4Th1e8Xo/200.gif',
    'https://media2.giphy.com/media/v1.Y2lkPWE1YTU4ZDcwOXVjc3hhaXMzdzVydHdhYzFwM25rdXViOTQ0NmdmazdrczRtY3QzbCZlcD12MV9zdGlja2Vyc19zZWFyY2gmY3Q9cw/tR1ZZeJXR9RUDvaFVP/200.gif',
    'https://media3.giphy.com/media/v1.Y2lkPWE1YTU4ZDcwOXVjc3hhaXMzdzVydHdhYzFwM25rdXViOTQ0NmdmazdrczRtY3QzbCZlcD12MV9zdGlja2Vyc19zZWFyY2gmY3Q9cw/c39G3b12cyqmEhOxib/200.gif',
    'https://media4.giphy.com/media/v1.Y2lkPWE1YTU4ZDcwOXVjc3hhaXMzdzVydHdhYzFwM25rdXViOTQ0NmdmazdrczRtY3QzbCZlcD12MV9zdGlja2Vyc19zZWFyY2gmY3Q9cw/2cuI0vwb7w0wmDv7b0/200.gif',
  ];

  late MediaPickerTab _activeTab;
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;
  bool _loadingGifs = false;
  bool _loadingStickers = false;
  bool _gifError = false;
  String _activeGifCategory = 'Trending';
  String _activeStickerCategory = 'Trending';
  List<_GifMediaItem> _gifResults = [];
  List<String> _stickerResults = [];
  int _gifRequestToken = 0;
  int _stickerRequestToken = 0;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
    _fetchGifs();
    if (_activeTab == MediaPickerTab.stickers) {
      _fetchStickers();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _onSearchChanged(String query) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (_activeTab == MediaPickerTab.gifs) {
        _fetchGifs(query: query);
      } else {
        _fetchStickers(query: query);
      }
    });
  }

  Future<void> _fetchGifs({String? query}) async {
    final token = ++_gifRequestToken;
    setState(() {
      _loadingGifs = true;
      _gifError = false;
    });

    final trimmed = (query ?? _searchController.text).trim();
    final isQueryEmpty = trimmed.isEmpty;

    try {
      final Uri url;
      if (isQueryEmpty && _activeGifCategory == 'Trending') {
        url = Uri.parse(
          'https://api.giphy.com/v1/gifs/trending?api_key=$_giphyApiKey&limit=36&rating=g',
        );
      } else {
        final term = isQueryEmpty ? _activeGifCategory.toLowerCase() : trimmed;
        url = Uri.parse(
          'https://api.giphy.com/v1/gifs/search?api_key=$_giphyApiKey&q=${Uri.encodeComponent(term)}&limit=36&rating=g',
        );
      }

      final response = await http.get(url).timeout(const Duration(seconds: 7));
      if (!mounted || token != _gifRequestToken) return;

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final List items = data['data'] ?? [];
        final parsed = <_GifMediaItem>[];
        for (final item in items) {
          final images = item['images'] as Map?;
          if (images == null) continue;
          final fixedHeight = images['fixed_height'] as Map?;
          final fixedWidth = images['fixed_width'] as Map?;
          final sendUrl = (fixedHeight?['url'] ?? fixedWidth?['url']) as String?;
          final previewUrl = (fixedWidth?['url'] ?? fixedHeight?['url']) as String?;
          if (sendUrl == null || previewUrl == null) continue;

          final w = double.tryParse('${fixedWidth?['width'] ?? fixedHeight?['width'] ?? ''}');
          final h = double.tryParse('${fixedWidth?['height'] ?? fixedHeight?['height'] ?? ''}');
          final ratio = (w != null && h != null && h > 0)
              ? (w / h).clamp(0.68, 1.85)
              : 1.25;

          parsed.add(
            _GifMediaItem(
              url: sendUrl,
              previewUrl: previewUrl,
              aspectRatio: ratio,
            ),
          );
        }

        setState(() {
          _gifResults = parsed;
          _loadingGifs = false;
          _gifError = false;
        });
        return;
      }

      setState(() {
        _loadingGifs = false;
        _gifError = true;
      });
    } catch (_) {
      if (!mounted || token != _gifRequestToken) return;
      setState(() {
        _loadingGifs = false;
        _gifError = true;
      });
    }
  }

  Future<void> _fetchStickers({String? query}) async {
    final token = ++_stickerRequestToken;
    setState(() => _loadingStickers = true);

    final trimmed = (query ?? _searchController.text).trim();
    final isQueryEmpty = trimmed.isEmpty;

    try {
      final Uri url;
      if (isQueryEmpty && _activeStickerCategory == 'Trending') {
        url = Uri.parse(
          'https://api.giphy.com/v1/stickers/trending?api_key=$_giphyApiKey&limit=36&rating=g',
        );
      } else {
        final term = isQueryEmpty ? _activeStickerCategory.toLowerCase() : trimmed;
        url = Uri.parse(
          'https://api.giphy.com/v1/stickers/search?api_key=$_giphyApiKey&q=${Uri.encodeComponent(term)}&limit=36&rating=g',
        );
      }

      final response = await http.get(url).timeout(const Duration(seconds: 7));
      if (!mounted || token != _stickerRequestToken) return;

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final List items = data['data'] ?? [];
        final urls = items
            .map((item) => item['images']?['fixed_height']?['url'] as String?)
            .whereType<String>()
            .toList();

        setState(() {
          _stickerResults = urls.isEmpty && isQueryEmpty ? _fallbackStickers : urls;
          _loadingStickers = false;
        });
        return;
      }
    } catch (_) {}

    if (!mounted || token != _stickerRequestToken) return;
    setState(() {
      if (_stickerResults.isEmpty && isQueryEmpty) {
        _stickerResults = _fallbackStickers;
      }
      _loadingStickers = false;
    });
  }

  void _selectCategory(String cat) {
    HapticFeedback.selectionClick();
    _searchController.clear();
    if (_activeTab == MediaPickerTab.gifs) {
      setState(() => _activeGifCategory = cat);
      _fetchGifs(query: '');
    } else {
      setState(() => _activeStickerCategory = cat);
      _fetchStickers(query: '');
    }
  }

  void _switchTab(MediaPickerTab tab) {
    if (_activeTab == tab) return;
    HapticFeedback.selectionClick();
    _searchController.clear();
    setState(() => _activeTab = tab);
    if (tab == MediaPickerTab.gifs) {
      if (_gifResults.isEmpty) _fetchGifs(query: '');
    } else {
      if (_stickerResults.isEmpty) _fetchStickers(query: '');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final screenHeight = MediaQuery.of(context).size.height;
    final keyboardHeight = MediaQuery.of(context).viewInsets.bottom;
    final sheetHeight = math.min(
      screenHeight * 0.70 + keyboardHeight,
      screenHeight * 0.92,
    );

    return Container(
      height: sheetHeight,
      padding: EdgeInsets.only(bottom: keyboardHeight),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border(
          top: BorderSide(
            color: cs.outlineVariant.withValues(alpha: 0.25),
            width: 0.8,
          ),
        ),
      ),
      child: Column(
        children: [
          // Drag handle
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 10, bottom: 10),
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: cs.outlineVariant.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),

          // Compact header: clean segmented pill + GIPHY badge / close
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 12, 10),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildSegmentedPill(
                        cs: cs,
                        tab: MediaPickerTab.gifs,
                        label: 'GIFs',
                      ),
                      _buildSegmentedPill(
                        cs: cs,
                        tab: MediaPickerTab.stickers,
                        label: 'Stickers',
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                Text(
                  'GIPHY',
                  style: GoogleFonts.inter(
                    color: cs.onSurfaceVariant.withValues(alpha: 0.55),
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.9,
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: cs.onSurfaceVariant,
                  ),
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Close',
                ),
              ],
            ),
          ),

          // Minimal stroke-free search bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Container(
              height: 44,
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(22),
              ),
              child: TextField(
                controller: _searchController,
                onChanged: _onSearchChanged,
                textInputAction: TextInputAction.search,
                style: GoogleFonts.inter(color: cs.onSurface, fontSize: 14),
                decoration: InputDecoration(
                  hintText: _activeTab == MediaPickerTab.gifs
                      ? 'Search GIFs...'
                      : 'Search stickers...',
                  hintStyle: GoogleFonts.inter(
                    color: cs.onSurfaceVariant.withValues(alpha: 0.65),
                    fontSize: 14,
                  ),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    color: cs.onSurfaceVariant,
                    size: 19,
                  ),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          icon: Icon(
                            Icons.close_rounded,
                            color: cs.onSurfaceVariant,
                            size: 17,
                          ),
                          onPressed: () {
                            _searchController.clear();
                            _onSearchChanged('');
                          },
                        )
                      : null,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 11),
                ),
              ),
            ),
          ),

          // Simple flat category pills
          _buildCategoryStrip(cs),
          const SizedBox(height: 10),

          // Results grid
          Expanded(
            child: SafeArea(
              top: false,
              child: _activeTab == MediaPickerTab.gifs
                  ? _buildGifMasonryGrid(cs)
                  : _buildStickerGrid(cs),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentedPill({
    required ColorScheme cs,
    required MediaPickerTab tab,
    required String label,
  }) {
    final isSelected = _activeTab == tab;
    return GestureDetector(
      onTap: () => _switchTab(tab),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected ? cs.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            color: isSelected ? cs.onPrimary : cs.onSurfaceVariant,
            fontSize: 13,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryStrip(ColorScheme cs) {
    final categories =
        _activeTab == MediaPickerTab.gifs ? _gifCategories : _stickerCategories;
    final activeCat = _activeTab == MediaPickerTab.gifs
        ? _activeGifCategory
        : _activeStickerCategory;
    final searchEmpty = _searchController.text.trim().isEmpty;

    return SizedBox(
      height: 32,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: categories.length,
        separatorBuilder: (context, index) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          final cat = categories[index];
          final isSelected = activeCat == cat && searchEmpty;
          return GestureDetector(
            onTap: () => _selectCategory(cat),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 13),
              decoration: BoxDecoration(
                color: isSelected ? cs.primaryContainer : cs.surfaceContainer,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Center(
                child: Text(
                  cat,
                  style: GoogleFonts.inter(
                    color: isSelected
                        ? cs.onPrimaryContainer
                        : cs.onSurfaceVariant,
                    fontSize: 12.5,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildGifMasonryGrid(ColorScheme cs) {
    if (_loadingGifs && _gifResults.isEmpty) {
      return _buildMasonrySkeleton(cs);
    }

    if (_gifError && _gifResults.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.wifi_off_rounded, color: cs.onSurfaceVariant, size: 32),
            const SizedBox(height: 10),
            Text(
              'Couldn\'t load GIFs',
              style: GoogleFonts.inter(
                color: cs.onSurface,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            FilledButton.tonal(
              onPressed: () => _fetchGifs(),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    if (_gifResults.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.gif_box_outlined, color: cs.onSurfaceVariant, size: 34),
            const SizedBox(height: 8),
            Text(
              'No GIFs found',
              style: GoogleFonts.inter(
                color: cs.onSurfaceVariant,
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      );
    }

    final leftColumn = <_GifMediaItem>[];
    final rightColumn = <_GifMediaItem>[];
    double leftHeight = 0;
    double rightHeight = 0;

    for (final item in _gifResults) {
      final normalizedHeight = (1.0 / item.aspectRatio) + 0.08;
      if (leftHeight <= rightHeight) {
        leftColumn.add(item);
        leftHeight += normalizedHeight;
      } else {
        rightColumn.add(item);
        rightHeight += normalizedHeight;
      }
    }

    return Stack(
      children: [
        SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  children: [
                    for (var i = 0; i < leftColumn.length; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      _buildGifTile(cs, leftColumn[i]),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  children: [
                    for (var i = 0; i < rightColumn.length; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      _buildGifTile(cs, rightColumn[i]),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_loadingGifs)
          Positioned(
            top: 0,
            left: 16,
            right: 16,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                minHeight: 2.5,
                backgroundColor: Colors.transparent,
                color: cs.primary,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildMasonrySkeleton(ColorScheme cs) {
    const leftRatios = [1.35, 0.88, 1.45, 1.0];
    const rightRatios = [0.92, 1.42, 0.95, 1.3];

    Widget buildCol(List<double> ratios) {
      return Expanded(
        child: Column(
          children: [
            for (var i = 0; i < ratios.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              AspectRatio(
                aspectRatio: ratios[i],
                child: Container(
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }

    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          buildCol(leftRatios),
          const SizedBox(width: 8),
          buildCol(rightRatios),
        ],
      ),
    );
  }

  Widget _buildGifTile(ColorScheme cs, _GifMediaItem item) {
    return Material(
      color: cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.lightImpact();
          Navigator.pop(context);
          widget.onSelectGif(item.url);
        },
        child: AspectRatio(
          aspectRatio: item.aspectRatio,
          child: CachedNetworkImage(
            imageUrl: item.previewUrl,
            fit: BoxFit.cover,
            placeholder: (context, _) => Container(color: cs.surfaceContainerHigh),
            errorWidget: (context, url, error) => Center(
              child: Icon(
                Icons.broken_image_outlined,
                color: cs.onSurfaceVariant.withValues(alpha: 0.5),
                size: 22,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStickerGrid(ColorScheme cs) {
    if (_loadingStickers && _stickerResults.isEmpty) {
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
        ),
        itemCount: 9,
        itemBuilder: (context, index) => Container(
          decoration: BoxDecoration(
            color: cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      );
    }

    if (_stickerResults.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.auto_awesome_mosaic_outlined,
              color: cs.onSurfaceVariant,
              size: 34,
            ),
            const SizedBox(height: 8),
            Text(
              'No stickers found',
              style: GoogleFonts.inter(
                color: cs.onSurfaceVariant,
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      );
    }

    return Stack(
      children: [
        GridView.builder(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 1.0,
          ),
          itemCount: _stickerResults.length,
          itemBuilder: (context, index) {
            final url = _stickerResults[index];
            return Material(
              color: cs.surfaceContainer.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () {
                  HapticFeedback.lightImpact();
                  Navigator.pop(context);
                  widget.onSelectSticker(url);
                },
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: CachedNetworkImage(
                    imageUrl: url,
                    fit: BoxFit.contain,
                    placeholder: (context, _) => const SizedBox.shrink(),
                    errorWidget: (context, url, error) => Icon(
                      Icons.broken_image_outlined,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.5),
                      size: 20,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        if (_loadingStickers)
          Positioned(
            top: 0,
            left: 16,
            right: 16,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                minHeight: 2.5,
                backgroundColor: Colors.transparent,
                color: cs.primary,
              ),
            ),
          ),
      ],
    );
  }
}

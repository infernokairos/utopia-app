import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Style filter for Google Material Symbols fetched online.
enum GoogleIconStyle {
  rounded,
  outlined,
  filled,
  sharp;

  String get label => switch (this) {
        GoogleIconStyle.rounded => 'Rounded',
        GoogleIconStyle.outlined => 'Outlined',
        GoogleIconStyle.filled => 'Filled',
        GoogleIconStyle.sharp => 'Sharp',
      };
}

/// Metadata for a single Google Material Symbol fetched online.
class GoogleIconSearchEntry {
  final String iconId;
  final String displayName;

  const GoogleIconSearchEntry({
    required this.iconId,
    required this.displayName,
  });
}

/// Online Google Material Icons catalog, live search, SVG fetcher, and
/// per-item custom icon persistence (local + Firestore sync).
class GoogleIconService {
  static final GoogleIconService instance = GoogleIconService._();

  GoogleIconService._({http.Client? client})
      : _client = client ?? http.Client();

  @visibleForTesting
  GoogleIconService.testable({required http.Client client}) : _client = client;

  static const String _prefCustomIcons = 'utopia_custom_google_icons_v1';
  static const String _prefSvgCache = 'utopia_google_svg_cache_v1';
  static const int _maxCachedSvgs = 140;

  // Well-known Explore & Hub icon keys.
  static const String keyExploreAttendance = 'explore.attendance';
  static const String keyExploreCampusChat = 'explore.campus_chat';
  static const String keyExploreAcademics = 'explore.academics';
  static const String keyExploreFriends = 'explore.friends';
  static const String keyExploreProjects = 'explore.projects';

  static String courseKey(String courseName) =>
      'course:${courseName.trim().toLowerCase()}';

  final http.Client _client;

  final ValueNotifier<Map<String, String>> customIconsNotifier =
      ValueNotifier<Map<String, String>>(const {});

  final Map<String, String> _svgMemoryCache = {};
  final Map<String, Future<String?>> _inFlightSvg = {};
  Map<String, List<String>>? _cachedCategories;
  bool _initialized = false;

  /// Loads locally cached custom icons and SVGs, then best-effort syncs
  /// from Firestore if signed in.
  Future<void> ensureInitialized() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawIcons = prefs.getString(_prefCustomIcons);
      if (rawIcons != null && rawIcons.isNotEmpty) {
        final decoded = Map<String, dynamic>.from(jsonDecode(rawIcons) as Map);
        customIconsNotifier.value = decoded.map(
          (k, v) => MapEntry(k, v.toString()),
        );
      }
      final rawSvgs = prefs.getString(_prefSvgCache);
      if (rawSvgs != null && rawSvgs.isNotEmpty) {
        final decoded = Map<String, dynamic>.from(jsonDecode(rawSvgs) as Map);
        for (final entry in decoded.entries) {
          final svg = entry.value.toString();
          if (svg.contains('<svg')) {
            _svgMemoryCache[entry.key] = svg;
          }
        }
      }
    } catch (_) {}

    unawaited(_syncFromFirestore());
  }

  Future<void> _syncFromFirestore() async {
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null || uid.isEmpty) return;
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .get();
      final raw = doc.data()?['customIcons'];
      if (raw is Map) {
        final remote = <String, String>{};
        for (final entry in raw.entries) {
          final val = entry.value?.toString().trim() ?? '';
          if (val.isNotEmpty) {
            remote[entry.key.toString()] = val;
          }
        }
        if (remote.isNotEmpty) {
          final merged = <String, String>{...customIconsNotifier.value, ...remote};
          customIconsNotifier.value = merged;
          await _persistCustomIcons(merged);
        }
      }
    } catch (_) {
      // Offline or running in widget tests without Firebase initialized.
    }
  }

  /// Sets (or clears if [iconId] is null) a custom online Google Icon for [itemKey].
  Future<void> setCustomIcon(String itemKey, String? iconId) async {
    final next = Map<String, String>.from(customIconsNotifier.value);
    if (iconId == null || iconId.trim().isEmpty) {
      next.remove(itemKey);
    } else {
      next[itemKey] = iconId.trim();
      unawaited(getOrFetchSvg(iconId.trim()));
    }
    customIconsNotifier.value = next;
    await _persistCustomIcons(next);
    unawaited(_saveToFirestore(next));
  }

  Future<void> _persistCustomIcons(Map<String, String> icons) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefCustomIcons, jsonEncode(icons));
    } catch (_) {}
  }

  Future<void> _saveToFirestore(Map<String, String> icons) async {
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null || uid.isEmpty) return;
      await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .set({'customIcons': icons}, SetOptions(merge: true));
    } catch (_) {}
  }

  String? getCachedSvgSync(String? iconId) {
    if (iconId == null || iconId.isEmpty) return null;
    return _svgMemoryCache[iconId];
  }

  /// Fetches the SVG markup for [iconId] (e.g. `material-symbols:rocket-launch-rounded`)
  /// from Google Icons / Iconify CDN, caching it in memory & SharedPreferences.
  Future<String?> getOrFetchSvg(String iconId) async {
    final cached = _svgMemoryCache[iconId];
    if (cached != null) return cached;

    final existingFuture = _inFlightSvg[iconId];
    if (existingFuture != null) return existingFuture;

    final future = _fetchSvgFromNetwork(iconId);
    _inFlightSvg[iconId] = future;
    try {
      return await future;
    } finally {
      _inFlightSvg.remove(iconId);
    }
  }

  Future<String?> _fetchSvgFromNetwork(String iconId) async {
    final (prefix, name) = _parseIconId(iconId);
    final primaryUrl = Uri.parse('https://api.iconify.design/$prefix/$name.svg');

    try {
      final resp = await _client
          .get(primaryUrl)
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200 && resp.body.contains('<svg')) {
        await _storeSvg(iconId, resp.body);
        return resp.body;
      }
    } catch (_) {}

    // Fallback to Google's direct gstatic Material Symbols SVG CDN.
    final baseSnake = _baseIconName(name).replaceAll('-', '_');
    final stylePath = name.endsWith('-sharp')
        ? 'materialsymbolssharp'
        : name.endsWith('-rounded') || !name.contains('-outline')
            ? 'materialsymbolsrounded'
            : 'materialsymbolsoutlined';
    final gstaticUrl = Uri.parse(
      'https://fonts.gstatic.com/s/i/short-term/release/$stylePath/$baseSnake/default/24px.svg',
    );
    try {
      final resp = await _client
          .get(gstaticUrl)
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200 && resp.body.contains('<svg')) {
        await _storeSvg(iconId, resp.body);
        return resp.body;
      }
    } catch (_) {}

    return null;
  }

  Future<void> _storeSvg(String iconId, String svg) async {
    _svgMemoryCache[iconId] = svg;
    if (_svgMemoryCache.length > _maxCachedSvgs) {
      final keysToRemove =
          _svgMemoryCache.keys.take(_svgMemoryCache.length - _maxCachedSvgs).toList();
      for (final k in keysToRemove) {
        if (!customIconsNotifier.value.containsValue(k)) {
          _svgMemoryCache.remove(k);
        }
      }
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefSvgCache, jsonEncode(_svgMemoryCache));
    } catch (_) {}
  }

  /// Searches all online Google Material Symbols via Iconify's Google Symbols index.
  Future<List<GoogleIconSearchEntry>> searchIcons(
    String query, {
    GoogleIconStyle style = GoogleIconStyle.rounded,
    int limit = 160,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const [];
    }

    final uri = Uri.https('api.iconify.design', '/search', {
      'query': trimmed,
      'prefix': 'material-symbols',
      'limit': '$limit',
    });

    final resp = await _client.get(uri).timeout(const Duration(seconds: 12));
    if (resp.statusCode != 200) {
      throw Exception('Failed to search Google Icons (${resp.statusCode})');
    }

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final rawIcons = (data['icons'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList();

    return _filterByStyleAndDedupe(rawIcons, style: style);
  }

  /// Fetches the full Google Material Symbols categories map online.
  Future<Map<String, List<String>>> fetchCategories() async {
    if (_cachedCategories != null && _cachedCategories!.isNotEmpty) {
      return _cachedCategories!;
    }

    final uri = Uri.https('api.iconify.design', '/collection', {
      'prefix': 'material-symbols',
    });

    final resp = await _client.get(uri).timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) {
      throw Exception('Could not load Google Icons catalog (${resp.statusCode})');
    }

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final rawCategories = data['categories'] as Map<String, dynamic>? ?? const {};
    final parsed = <String, List<String>>{};
    for (final entry in rawCategories.entries) {
      if (entry.value is List) {
        parsed[entry.key] = (entry.value as List)
            .map((e) => 'material-symbols:${e.toString()}')
            .toList();
      }
    }

    _cachedCategories = parsed;
    return parsed;
  }

  /// Filters raw `material-symbols:<name>` ids by [style], returning one clean
  /// entry per base icon so the grid shows diverse icons instead of 6 variants each.
  List<GoogleIconSearchEntry> filterIconsForStyle(
    List<String> rawIds, {
    required GoogleIconStyle style,
    int maxResults = 96,
  }) {
    return _filterByStyleAndDedupe(rawIds, style: style, maxResults: maxResults);
  }

  List<GoogleIconSearchEntry> _filterByStyleAndDedupe(
    List<String> rawIds, {
    required GoogleIconStyle style,
    int maxResults = 96,
  }) {
    final byBase = <String, List<String>>{};
    for (final id in rawIds) {
      final (_, name) = _parseIconId(id);
      final base = _baseIconName(name);
      byBase.putIfAbsent(base, () => []).add(id);
    }

    final results = <GoogleIconSearchEntry>[];
    for (final entry in byBase.entries) {
      final base = entry.key;
      final variants = entry.value;
      final picked = _pickPreferredVariant(variants, base, style);
      results.add(
        GoogleIconSearchEntry(
          iconId: picked,
          displayName: formatDisplayName(base),
        ),
      );
      if (results.length >= maxResults) break;
    }
    return results;
  }

  String _pickPreferredVariant(
    List<String> variants,
    String base,
    GoogleIconStyle style,
  ) {
    String? findEnding(String suffix) {
      for (final id in variants) {
        final (_, name) = _parseIconId(id);
        if (name == '$base$suffix') return id;
      }
      return null;
    }

    return switch (style) {
      GoogleIconStyle.rounded =>
        findEnding('-outline-rounded') ??
            findEnding('-rounded') ??
            findEnding('-outline') ??
            variants.first,
      GoogleIconStyle.outlined =>
        findEnding('-outline') ??
            findEnding('-outline-rounded') ??
            findEnding('-outline-sharp') ??
            variants.first,
      GoogleIconStyle.filled =>
        findEnding('') ?? findEnding('-rounded') ?? variants.first,
      GoogleIconStyle.sharp =>
        findEnding('-outline-sharp') ??
            findEnding('-sharp') ??
            variants.first,
    };
  }

  static (String prefix, String name) _parseIconId(String iconId) {
    final trimmed = iconId.trim();
    if (trimmed.contains(':')) {
      final idx = trimmed.indexOf(':');
      return (trimmed.substring(0, idx), trimmed.substring(idx + 1));
    }
    return ('material-symbols', trimmed);
  }

  static String _baseIconName(String name) {
    var result = name;
    const suffixes = [
      '-outline-rounded',
      '-outline-sharp',
      '-rounded',
      '-sharp',
      '-outline',
    ];
    for (final suffix in suffixes) {
      if (result.endsWith(suffix)) {
        result = result.substring(0, result.length - suffix.length);
        break;
      }
    }
    return result;
  }

  static String formatDisplayName(String iconIdOrName) {
    final (_, name) = _parseIconId(iconIdOrName);
    final base = _baseIconName(name);
    return base.replaceAll('-', ' ').replaceAll('_', ' ');
  }
}

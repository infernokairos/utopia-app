import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'file_cache_service.dart';

/// On-device PDF page count & PNG rasterization service backed by Android's
/// built-in `PdfRenderer`, with bounded in-memory page caching.
class PdfPreviewService {
  static final PdfPreviewService instance = PdfPreviewService._();
  PdfPreviewService._();

  static const MethodChannel _channel = MethodChannel('utopia_app/pdf_renderer');
  static const int _maxCachedPages = 48;

  final LinkedHashMap<String, Uint8List> _pageCache = LinkedHashMap();
  final Map<String, Future<Uint8List?>> _inFlightRenders = {};

  bool get isNativePdfSupported => !kIsWeb && Platform.isAndroid;

  /// Checks whether [path] starts with a valid `%PDF-` signature within its
  /// first 1 KB so HTML/401 error responses are never passed to `PdfRenderer`.
  Future<bool> isValidPdfFile(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return false;
      final len = await file.length();
      if (len < 5) return false;
      final headerBytes = <int>[];
      await for (final chunk in file.openRead(0, len < 1024 ? len : 1024)) {
        headerBytes.addAll(chunk);
        if (headerBytes.length >= 1024) break;
      }
      final header = String.fromCharCodes(headerBytes);
      return header.contains('%PDF-');
    } catch (_) {
      return false;
    }
  }

  /// Resolves a local file path for a PDF, checking [localPath] first and
  /// falling back to downloading/caching [remoteUrl] if online.
  Future<String?> resolveLocalPdfPath({
    String? localPath,
    String? remoteUrl,
  }) async {
    if (kIsWeb) return null;
    if (localPath != null && localPath.trim().isNotEmpty) {
      final f = File(localPath);
      if (await f.exists() && await f.length() > 0 && await isValidPdfFile(f.path)) {
        return f.path;
      }
    }
    if (remoteUrl != null && remoteUrl.trim().isNotEmpty) {
      final cleanUrl = remoteUrl.trim();
      final cache = FileCacheService();
      var path = await cache.getOrDownload(cleanUrl);
      if (path != null && !await isValidPdfFile(path)) {
        await cache.deleteCached(cleanUrl);
        path = await cache.downloadFile(cleanUrl);
        if (path != null && !await isValidPdfFile(path)) {
          await cache.deleteCached(cleanUrl);
          return null;
        }
      }
      return path;
    }
    return null;
  }

  Future<int> getPageCount(String localPdfPath) async {
    if (!isNativePdfSupported) return 0;
    final count = await _channel.invokeMethod<int>(
      'getPageCount',
      {'path': localPdfPath},
    );
    return count ?? 0;
  }

  Future<List<double>> getPageAspectRatios(String localPdfPath) async {
    if (!isNativePdfSupported) return const [];
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'getPageAspectRatios',
        {'path': localPdfPath},
      );
      if (raw == null) return const [];
      return raw
          .map((e) => (e is num ? e.toDouble() : 1 / 1.414).clamp(0.25, 4.0))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Uint8List? getCachedPage(
    String localPdfPath, {
    required int pageIndex,
    int widthPx = 1080,
  }) {
    final cacheKey = '$localPdfPath#$pageIndex@$widthPx';
    final cached = _pageCache.remove(cacheKey);
    if (cached != null) {
      _pageCache[cacheKey] = cached;
    }
    return cached;
  }

  Future<Uint8List?> renderPage(
    String localPdfPath, {
    required int pageIndex,
    int widthPx = 1080,
  }) async {
    if (!isNativePdfSupported) return null;
    final cacheKey = '$localPdfPath#$pageIndex@$widthPx';
    final cached = _pageCache.remove(cacheKey);
    if (cached != null) {
      // Touch LRU position
      _pageCache[cacheKey] = cached;
      return cached;
    }

    final pending = _inFlightRenders[cacheKey];
    if (pending != null) return pending;

    final future = _renderPageInternal(
      cacheKey: cacheKey,
      localPdfPath: localPdfPath,
      pageIndex: pageIndex,
      widthPx: widthPx,
    ).whenComplete(() {
      _inFlightRenders.remove(cacheKey);
    });
    _inFlightRenders[cacheKey] = future;
    return future;
  }

  Future<Uint8List?> _renderPageInternal({
    required String cacheKey,
    required String localPdfPath,
    required int pageIndex,
    required int widthPx,
  }) async {
    final bytes = await _channel.invokeMethod<Uint8List>(
      'renderPage',
      {
        'path': localPdfPath,
        'pageIndex': pageIndex,
        'widthPx': widthPx,
      },
    );

    if (bytes != null) {
      _pageCache[cacheKey] = bytes;
      while (_pageCache.length > _maxCachedPages) {
        _pageCache.remove(_pageCache.keys.first);
      }
    }
    return bytes;
  }
}

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Parsed link span inside message text.
class ParsedChatLink {
  final int start;
  final int end;
  final String rawText;
  final String url;

  const ParsedChatLink({
    required this.start,
    required this.end,
    required this.rawText,
    required this.url,
  });
}

/// OpenGraph / HTML metadata for a URL shared in chat.
class LinkPreviewData {
  final String url;
  final String host;
  final String? title;
  final String? description;
  final String? imageUrl;
  final String? siteName;

  const LinkPreviewData({
    required this.url,
    required this.host,
    this.title,
    this.description,
    this.imageUrl,
    this.siteName,
  });

  bool get hasRichMetadata =>
      (title != null && title!.isNotEmpty) ||
      (description != null && description!.isNotEmpty) ||
      (imageUrl != null && imageUrl!.isNotEmpty);
}

/// Lightweight, cached link extractor and OpenGraph metadata fetcher for chats.
class LinkMetadataService {
  LinkMetadataService._();

  static final LinkMetadataService instance = LinkMetadataService._();

  static final RegExp _urlRegex = RegExp(
    r'((?:https?:\/\/|www\.)[^\s<>"{}|\\^`\[\]]+)',
    caseSensitive: false,
  );

  final Map<String, LinkPreviewData> _cache = {};
  final Map<String, Future<LinkPreviewData>> _inFlight = {};

  /// Extracts all clickable URLs from [text], trimming unmatched trailing
  /// sentence punctuation (e.g. `.`, `,`, `)`, `!`, `?`).
  static List<ParsedChatLink> extractLinks(String text) {
    if (text.isEmpty) return const [];
    final results = <ParsedChatLink>[];

    for (final match in _urlRegex.allMatches(text)) {
      var raw = match.group(0) ?? '';
      var end = match.end;

      // Trim trailing punctuation that usually belongs to surrounding prose.
      while (raw.isNotEmpty) {
        final last = raw[raw.length - 1];
        if (last == '.' ||
            last == ',' ||
            last == '!' ||
            last == '?' ||
            last == ';' ||
            last == ':' ||
            last == "'" ||
            last == '"') {
          raw = raw.substring(0, raw.length - 1);
          end--;
          continue;
        }
        if (last == ')' &&
            '('.allMatches(raw).length < ')'.allMatches(raw).length) {
          raw = raw.substring(0, raw.length - 1);
          end--;
          continue;
        }
        break;
      }

      if (raw.length < 4) continue;
      final normalized = normalizeUrl(raw);
      if (normalized == null) continue;

      results.add(
        ParsedChatLink(
          start: match.start,
          end: end,
          rawText: raw,
          url: normalized,
        ),
      );
    }

    return results;
  }

  static String? extractFirstUrl(String text) {
    final links = extractLinks(text);
    return links.isEmpty ? null : links.first.url;
  }

  static String? normalizeUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final withScheme =
        trimmed.toLowerCase().startsWith('http://') ||
            trimmed.toLowerCase().startsWith('https://')
        ? trimmed
        : 'https://$trimmed';
    final uri = Uri.tryParse(withScheme);
    if (uri == null || uri.host.isEmpty || !uri.host.contains('.')) {
      return null;
    }
    return uri.toString();
  }

  static String displayHost(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    return uri.host.replaceFirst(RegExp(r'^www\.'), '');
  }

  static String displayPathSummary(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return '';
    final path = uri.path;
    if (path.isEmpty || path == '/') {
      return uri.query.isNotEmpty ? '?${uri.query}' : '';
    }
    final clean = path.length > 48 ? '${path.substring(0, 48)}…' : path;
    return clean;
  }

  LinkPreviewData? getCached(String url) => _cache[url];

  void seedCache(LinkPreviewData data) {
    _cache[data.url] = data;
  }

  static String? youtubeThumbnailFallback(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final host = uri.host.toLowerCase();
    String? videoId;
    if (host == 'youtu.be' || host.endsWith('.youtu.be')) {
      if (uri.pathSegments.isNotEmpty) {
        videoId = uri.pathSegments.first.trim();
      }
    } else if (host.contains('youtube.com')) {
      if (uri.pathSegments.contains('watch')) {
        videoId = uri.queryParameters['v']?.trim();
      } else if (uri.pathSegments.length >= 2 &&
          (uri.pathSegments.first == 'shorts' ||
              uri.pathSegments.first == 'embed' ||
              uri.pathSegments.first == 'live')) {
        videoId = uri.pathSegments[1].trim();
      }
    }
    if (videoId == null ||
        videoId.isEmpty ||
        !RegExp(r'^[A-Za-z0-9_-]{6,20}$').hasMatch(videoId)) {
      return null;
    }
    return 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';
  }

  static String faviconUrl(String url, {int size = 64}) {
    final host = displayHost(url);
    return 'https://www.google.com/s2/favicons?domain=${Uri.encodeComponent(host)}&sz=$size';
  }

  Future<LinkPreviewData> fetchMetadata(String url) {
    final cached = _cache[url];
    if (cached != null) return Future.value(cached);

    final pending = _inFlight[url];
    if (pending != null) return pending;

    final future = _fetchInternal(url).whenComplete(() {
      _inFlight.remove(url);
    });
    _inFlight[url] = future;
    return future;
  }

  Future<LinkPreviewData> _fetchInternal(String url) async {
    final host = displayHost(url);
    final fallback = LinkPreviewData(url: url, host: host);

    try {
      final uri = Uri.tryParse(url);
      if (uri == null) {
        _cache[url] = fallback;
        return fallback;
      }

      final response = await http
          .get(
            uri,
            headers: const {
              'User-Agent':
                  'Mozilla/5.0 (compatible; UtopiaChatPreview/1.0)',
              'Accept': 'text/html,application/xhtml+xml',
            },
          )
          .timeout(const Duration(seconds: 4));

      if (response.statusCode < 200 || response.statusCode >= 400) {
        _cache[url] = fallback;
        return fallback;
      }

      final contentType = (response.headers['content-type'] ?? '').toLowerCase();
      if (contentType.isNotEmpty &&
          !contentType.contains('text/html') &&
          !contentType.contains('application/xhtml')) {
        _cache[url] = fallback;
        return fallback;
      }

      // Only inspect the first 128 KB so <head> OG tags on modern sites are captured.
      final bytes = response.bodyBytes.length > 131072
          ? response.bodyBytes.sublist(0, 131072)
          : response.bodyBytes;
      final html = utf8.decode(bytes, allowMalformed: true);

      final title = _firstNonEmpty([
        _extractMeta(html, 'og:title'),
        _extractMeta(html, 'twitter:title'),
        _extractTitleTag(html),
      ]);
      final description = _firstNonEmpty([
        _extractMeta(html, 'og:description'),
        _extractMeta(html, 'twitter:description'),
        _extractMeta(html, 'description'),
      ]);
      final rawImage = _firstNonEmpty([
        _extractMeta(html, 'og:image'),
        _extractMeta(html, 'og:image:url'),
        _extractMeta(html, 'twitter:image'),
        _extractMeta(html, 'twitter:image:src'),
      ]);
      final siteName = _firstNonEmpty([
        _extractMeta(html, 'og:site_name'),
      ]);

      String? resolvedImage;
      if (rawImage != null && rawImage.isNotEmpty) {
        final resolved = uri.resolve(rawImage);
        if (resolved.scheme == 'http' || resolved.scheme == 'https') {
          resolvedImage = resolved.toString();
        }
      }
      resolvedImage ??= youtubeThumbnailFallback(url);

      final result = LinkPreviewData(
        url: url,
        host: host,
        title: title,
        description: description,
        imageUrl: resolvedImage,
        siteName: siteName,
      );
      _cache[url] = result;
      return result;
    } catch (_) {
      _cache[url] = fallback;
      return fallback;
    }
  }

  static String? _firstNonEmpty(List<String?> candidates) {
    for (final c in candidates) {
      if (c != null && c.trim().isNotEmpty) return c.trim();
    }
    return null;
  }

  static String? _extractTitleTag(String html) {
    final match = RegExp(
      r'<title[^>]*>(.*?)</title>',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(html);
    if (match == null) return null;
    return _cleanHtmlText(match.group(1));
  }

  static String? _extractMeta(String html, String key) {
    final escaped = RegExp.escape(key);
    final patterns = [
      RegExp(
        '<meta[^>]+(?:property|name)\\s*=\\s*["\']$escaped["\'][^>]+content\\s*=\\s*["\']([^"\']*)["\']',
        caseSensitive: false,
        dotAll: true,
      ),
      RegExp(
        '<meta[^>]+content\\s*=\\s*["\']([^"\']*)["\'][^>]+(?:property|name)\\s*=\\s*["\']$escaped["\']',
        caseSensitive: false,
        dotAll: true,
      ),
    ];
    for (final regex in patterns) {
      final match = regex.firstMatch(html);
      if (match != null) {
        final cleaned = _cleanHtmlText(match.group(1));
        if (cleaned != null && cleaned.isNotEmpty) return cleaned;
      }
    }
    return null;
  }

  static String? _cleanHtmlText(String? input) {
    if (input == null) return null;
    var text = input
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&nbsp;', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    text = text.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      final code = int.tryParse(m.group(1) ?? '');
      return code != null ? String.fromCharCode(code) : m.group(0)!;
    });
    return text.isEmpty ? null : text;
  }
}

import 'dart:convert';
import 'package:http/http.dart' as http;

class WordMeaningSuggestion {
  final String partOfSpeech;
  final String meaning;
  final String? example;

  const WordMeaningSuggestion({
    required this.partOfSpeech,
    required this.meaning,
    this.example,
  });
}

class WordLookupResult {
  final String query;
  final String? detectedPartOfSpeech;
  final List<WordMeaningSuggestion> suggestions;
  final List<String> exampleSuggestions;
  final String? phonetic;
  final String? audioUrl;

  const WordLookupResult({
    required this.query,
    this.detectedPartOfSpeech,
    this.suggestions = const [],
    this.exampleSuggestions = const [],
    this.phonetic,
    this.audioUrl,
  });
}

/// Lightweight client-side English dictionary + part-of-speech auto-detector.
/// Uses Free Dictionary API (with examples & audio) + Datamuse (frequency-ordered POS).
class DelveDictionaryService {
  static const Set<String> _supportedPos = {
    'noun',
    'verb',
    'adjective',
    'adverb',
    'idiom',
    'phrase',
    'preposition',
    'conjunction',
    'pronoun',
    'interjection',
  };

  static const Set<String> _prepositions = {
    'about', 'above', 'across', 'after', 'against', 'along', 'among',
    'around', 'at', 'before', 'behind', 'below', 'beneath', 'beside',
    'between', 'beyond', 'by', 'despite', 'down', 'during', 'except',
    'for', 'from', 'in', 'inside', 'into', 'like', 'near', 'of', 'off',
    'on', 'onto', 'out', 'outside', 'over', 'past', 'since', 'through',
    'throughout', 'till', 'to', 'toward', 'towards', 'under', 'underneath',
    'until', 'up', 'upon', 'with', 'within', 'without',
  };

  static const Set<String> _conjunctions = {
    'although', 'and', 'because', 'but', 'for', 'nor', 'or', 'since',
    'so', 'unless', 'whereas', 'whether', 'while', 'yet',
  };

  static const Set<String> _pronouns = {
    'i', 'me', 'my', 'mine', 'you', 'your', 'yours', 'he', 'him', 'his',
    'she', 'her', 'hers', 'it', 'its', 'we', 'us', 'our', 'ours', 'they',
    'them', 'their', 'theirs', 'who', 'whom', 'whose', 'which', 'what',
    'this', 'that', 'these', 'those', 'anyone', 'everyone', 'someone',
  };

  static String? normalizePos(String? raw) {
    if (raw == null) return null;
    final clean = raw.trim().toLowerCase();
    switch (clean) {
      case 'n':
      case 'noun':
        return 'noun';
      case 'v':
      case 'verb':
        return 'verb';
      case 'adj':
      case 'adjective':
        return 'adjective';
      case 'adv':
      case 'adverb':
        return 'adverb';
      case 'prep':
      case 'preposition':
        return 'preposition';
      case 'conj':
      case 'conjunction':
        return 'conjunction';
      case 'pron':
      case 'pronoun':
        return 'pronoun';
      case 'interj':
      case 'interjection':
      case 'exclamation':
        return 'interjection';
      case 'idiom':
        return 'idiom';
      case 'phrase':
        return 'phrase';
      default:
        return _supportedPos.contains(clean) ? clean : null;
    }
  }

  /// Instant offline heuristic for quick feedback while typing.
  static String? guessPartOfSpeech(String input) {
    final trimmed = input.trim().toLowerCase();
    if (trimmed.isEmpty) return null;
    if (trimmed.contains(' ')) return 'phrase';
    if (_prepositions.contains(trimmed)) return 'preposition';
    if (_conjunctions.contains(trimmed)) return 'conjunction';
    if (_pronouns.contains(trimmed)) return 'pronoun';
    if (trimmed.length > 4 && trimmed.endsWith('ly')) return 'adverb';
    if (trimmed.length > 5 &&
        (trimmed.endsWith('tion') ||
            trimmed.endsWith('sion') ||
            trimmed.endsWith('ness') ||
            trimmed.endsWith('ment') ||
            trimmed.endsWith('ity') ||
            trimmed.endsWith('ism') ||
            trimmed.endsWith('ship'))) {
      return 'noun';
    }
    if (trimmed.length > 5 &&
        (trimmed.endsWith('ous') ||
            trimmed.endsWith('ful') ||
            trimmed.endsWith('less') ||
            trimmed.endsWith('able') ||
            trimmed.endsWith('ible') ||
            trimmed.endsWith('ive') ||
            trimmed.endsWith('ish'))) {
      return 'adjective';
    }
    return null;
  }

  static Future<WordLookupResult> lookupWord(
    String rawQuery, {
    http.Client? client,
  }) async {
    final query = rawQuery.trim();
    if (query.isEmpty) {
      return const WordLookupResult(query: '');
    }

    final heuristicPos = guessPartOfSpeech(query);
    if (query.contains(' ')) {
      return WordLookupResult(
        query: query,
        detectedPartOfSpeech: heuristicPos,
      );
    }

    final httpClient = client ?? http.Client();
    final shouldClose = client == null;
    try {
      final lower = query.toLowerCase();
      final encoded = Uri.encodeComponent(lower);

      final responses = await Future.wait([
        httpClient
            .get(Uri.parse(
                'https://api.dictionaryapi.dev/api/v2/entries/en/$encoded'))
            .timeout(const Duration(seconds: 5))
            .catchError((_) => http.Response('', 500)),
        httpClient
            .get(Uri.parse(
                'https://api.datamuse.com/words?sp=$encoded&md=dp&max=1'))
            .timeout(const Duration(seconds: 5))
            .catchError((_) => http.Response('', 500)),
      ]);

      final dictResp = responses[0];
      final datamuseResp = responses[1];

      String? datamuseTagFallbackPos;
      final datamuseSuggestions = <WordMeaningSuggestion>[];

      if (datamuseResp.statusCode == 200) {
        final decoded = jsonDecode(
          utf8.decode(datamuseResp.bodyBytes, allowMalformed: true),
        );
        if (decoded is List && decoded.isNotEmpty) {
          final first = decoded.first as Map<String, dynamic>;
          final wordMatch =
              (first['word'] as String? ?? '').toLowerCase() == lower;
          if (wordMatch) {
            final tags = (first['tags'] as List<dynamic>? ?? const [])
                .map((e) => normalizePos(e.toString()))
                .whereType<String>()
                .toList();
            if (tags.isNotEmpty) {
              datamuseTagFallbackPos = tags.first;
            }
            final defs = first['defs'] as List<dynamic>? ?? const [];
            for (final item in defs) {
              final raw = item.toString();
              final tabIdx = raw.indexOf('\t');
              if (tabIdx <= 0) continue;
              final pos = normalizePos(raw.substring(0, tabIdx));
              var def = raw.substring(tabIdx + 1).trim();
              final lowerDef = def.toLowerCase();
              if (pos == null ||
                  def.isEmpty ||
                  lowerDef.contains('(obsolete)') ||
                  lowerDef.contains('(archaic)')) {
                continue;
              }
              def = def
                  .replaceFirst(
                    RegExp(
                        r'^\((?:ambitransitive|transitive|intransitive)(?:,\s*[^)]*)?\)\s*'),
                    '',
                  )
                  .trim();
              if (def.isEmpty) continue;
              def = def[0].toUpperCase() + def.substring(1);
              datamuseSuggestions.add(
                WordMeaningSuggestion(partOfSpeech: pos, meaning: def),
              );
            }
          }
        }
      }

      final dictSuggestions = <WordMeaningSuggestion>[];
      final examples = <String>[];
      final posScores = <String, int>{};
      String? dictFirstPos;
      String? phonetic;
      String? audioUrl;

      if (datamuseSuggestions.isNotEmpty) {
        final topDefPos = datamuseSuggestions.first.partOfSpeech;
        posScores[topDefPos] = (posScores[topDefPos] ?? 0) + 6;
        for (final s in datamuseSuggestions) {
          posScores[s.partOfSpeech] = (posScores[s.partOfSpeech] ?? 0) + 2;
        }
      }

      if (dictResp.statusCode == 200) {
        final decoded = jsonDecode(
          utf8.decode(dictResp.bodyBytes, allowMalformed: true),
        );
        if (decoded is List && decoded.isNotEmpty) {
          for (final entry in decoded.whereType<Map<String, dynamic>>()) {
            phonetic ??= (entry['phonetic'] as String?)?.trim();
            final phonetics = entry['phonetics'] as List<dynamic>? ?? const [];
            for (final p in phonetics.whereType<Map<String, dynamic>>()) {
              final text = (p['text'] as String?)?.trim();
              final audio = (p['audio'] as String?)?.trim();
              if ((phonetic == null || phonetic.isEmpty) &&
                  text != null &&
                  text.isNotEmpty) {
                phonetic = text;
              }
              if ((audioUrl == null || audioUrl.isEmpty) &&
                  audio != null &&
                  audio.isNotEmpty) {
                audioUrl = audio.startsWith('//') ? 'https:$audio' : audio;
              }
            }

            final meanings = entry['meanings'] as List<dynamic>? ?? const [];
            for (final m in meanings.whereType<Map<String, dynamic>>()) {
              final pos = normalizePos(m['partOfSpeech'] as String?);
              if (pos == null) continue;
              dictFirstPos ??= pos;
              final defs = m['definitions'] as List<dynamic>? ?? const [];
              bool hasExampleForPos = false;
              for (final d in defs.whereType<Map<String, dynamic>>()) {
                final text = (d['definition'] as String? ?? '').trim();
                final ex = (d['example'] as String?)?.trim();
                if (text.isEmpty) continue;
                posScores[pos] = (posScores[pos] ?? 0) + 2;
                if (ex != null && ex.isNotEmpty) {
                  hasExampleForPos = true;
                  if (!examples.contains(ex) && examples.length < 4) {
                    examples.add(ex);
                  }
                }
                dictSuggestions.add(
                  WordMeaningSuggestion(
                    partOfSpeech: pos,
                    meaning: text,
                    example: (ex != null && ex.isNotEmpty) ? ex : null,
                  ),
                );
              }
              if (hasExampleForPos) {
                posScores[pos] = (posScores[pos] ?? 0) + 2;
              }
            }
          }
        }
      }

      String? scoredPos;
      if (posScores.isNotEmpty) {
        final ranked = posScores.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        scoredPos = ranked.first.key;
      }

      final detectedPos =
          scoredPos ?? dictFirstPos ?? datamuseTagFallbackPos ?? heuristicPos;

      final combined = <WordMeaningSuggestion>[
        ...dictSuggestions.where((s) => s.partOfSpeech == detectedPos),
        ...datamuseSuggestions.where((s) => s.partOfSpeech == detectedPos),
        ...dictSuggestions.where((s) => s.partOfSpeech != detectedPos),
        ...datamuseSuggestions.where((s) => s.partOfSpeech != detectedPos),
      ];

      final seenMeanings = <String>{};
      final deduped = <WordMeaningSuggestion>[];
      for (final s in combined) {
        final key = '${s.partOfSpeech}:${s.meaning.toLowerCase()}';
        if (seenMeanings.add(key)) {
          deduped.add(s);
          if (deduped.length >= 10) break;
        }
      }

      return WordLookupResult(
        query: query,
        detectedPartOfSpeech: detectedPos,
        suggestions: deduped,
        exampleSuggestions: examples,
        phonetic: phonetic,
        audioUrl: audioUrl,
      );
    } catch (_) {
      return WordLookupResult(
        query: query,
        detectedPartOfSpeech: heuristicPos,
      );
    } finally {
      if (shouldClose) {
        httpClient.close();
      }
    }
  }
}

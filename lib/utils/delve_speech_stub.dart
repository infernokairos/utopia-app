import 'package:just_audio/just_audio.dart';
import '../services/delve_dictionary_service.dart';

AudioPlayer? _sharedPlayer;
final Map<String, String> _audioUrlCache = {};

/// Pronounces [text] on native platforms by playing Free Dictionary API audio
/// via `just_audio` when available. Returns true if playback started.
Future<bool> speakWord(String text) async {
  final clean = text.trim();
  if (clean.isEmpty) return false;
  try {
    final key = clean.toLowerCase();
    var audioUrl = _audioUrlCache[key];
    if (audioUrl == null) {
      final result = await DelveDictionaryService.lookupWord(clean);
      audioUrl = result.audioUrl;
      if (audioUrl != null && audioUrl.isNotEmpty) {
        _audioUrlCache[key] = audioUrl;
      }
    }
    if (audioUrl == null || audioUrl.isEmpty) {
      return false;
    }
    _sharedPlayer ??= AudioPlayer();
    await _sharedPlayer!.stop();
    await _sharedPlayer!.setUrl(audioUrl);
    await _sharedPlayer!.play();
    return true;
  } catch (_) {
    return false;
  }
}

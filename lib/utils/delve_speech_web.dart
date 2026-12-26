import 'package:web/web.dart' as web;

/// Speaks a vocabulary word aloud using the browser's native Web Speech API.
Future<bool> speakWord(String text) async {
  final clean = text.trim();
  if (clean.isEmpty) return false;
  try {
    final synth = web.window.speechSynthesis;
    synth.cancel();
    final utterance = web.SpeechSynthesisUtterance(clean)
      ..lang = 'en-US'
      ..rate = 0.92;
    synth.speak(utterance);
    return true;
  } catch (_) {
    return false;
  }
}

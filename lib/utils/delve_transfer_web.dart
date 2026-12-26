import 'dart:async';
import 'dart:js_interop';
import 'package:web/web.dart' as web;

/// Triggers a browser file download on Flutter Web. Returns true if downloaded.
Future<bool> downloadTextFile({
  required String filename,
  required String content,
  String mimeType = 'application/json',
}) async {
  final parts = <JSAny>[content.toJS].toJS;
  final blob = web.Blob(parts, web.BlobPropertyBag(type: mimeType));
  final url = web.URL.createObjectURL(blob);
  final anchor = web.document.createElement('a') as web.HTMLAnchorElement
    ..href = url
    ..download = filename
    ..style.display = 'none';
  web.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  web.URL.revokeObjectURL(url);
  return true;
}

/// Opens a browser file picker and reads the chosen text file as UTF-8 string.
Future<String?> pickTextFile({String accept = '.json,.txt,.csv'}) async {
  final completer = Completer<String?>();
  final input = web.document.createElement('input') as web.HTMLInputElement
    ..type = 'file'
    ..accept = accept
    ..style.display = 'none';

  void finish(String? value) {
    if (!completer.isCompleted) completer.complete(value);
    input.remove();
  }

  input.onChange.listen((_) {
    final files = input.files;
    if (files == null || files.length == 0) {
      finish(null);
      return;
    }
    final file = files.item(0);
    if (file == null) {
      finish(null);
      return;
    }
    final reader = web.FileReader();
    reader.onLoadEnd.listen((_) {
      final result = reader.result;
      if (result.isA<JSString>()) {
        finish((result as JSString).toDart);
      } else {
        finish(null);
      }
    });
    reader.readAsText(file);
  });

  web.document.body?.append(input);
  input.click();
  return completer.future;
}

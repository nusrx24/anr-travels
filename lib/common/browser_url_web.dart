import 'dart:async';
import 'dart:js_interop';
import 'package:web/web.dart' as web;

/// Removes the query string (e.g. a one-time setup code) from the address
/// bar and the current history entry, so it is not left in the browser.
void clearAddressBarQuery() {
  final location = web.window.location;
  if (location.search.isEmpty) return;
  web.window.history.replaceState(null, '', location.pathname);
}

/// Opens [url] in a new tab without sending this page as the referrer.
void openInNewTab(String url) {
  web.window.open(url, '_blank', 'noopener,noreferrer');
}

/// Lets the person choose one PNG, JPEG or WebP image from their computer
/// and reads it in the browser (nothing is uploaded here). Null if cancelled.
Future<({String dataUrl, int size, String type})?> pickImageFile() {
  final done = Completer<({String dataUrl, int size, String type})?>();
  void finish(({String dataUrl, int size, String type})? value) {
    if (!done.isCompleted) done.complete(value);
  }
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = 'image/png,image/jpeg,image/webp';
  input.onchange = ((web.Event _) {
    final file = input.files?.item(0);
    if (file == null) return finish(null);
    final reader = web.FileReader();
    reader.onload = ((web.Event _) {
      final result = reader.result;
      finish(result != null && result.isA<JSString>()
          ? (dataUrl: (result as JSString).toDart, size: file.size,
              type: file.type)
          : null);
    }).toJS;
    reader.onerror = ((web.Event _) => finish(null)).toJS;
    reader.readAsDataURL(file);
  }).toJS;
  input.oncancel = ((web.Event _) => finish(null)).toJS;
  input.click();
  return done.future;
}

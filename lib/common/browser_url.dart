// Browser address-bar helpers. On non-web builds they do nothing.
export 'browser_url_stub.dart'
    if (dart.library.js_interop) 'browser_url_web.dart';

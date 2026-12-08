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

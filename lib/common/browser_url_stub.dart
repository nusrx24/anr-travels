/// Removes the query string (e.g. a one-time setup code) from the address
/// bar and browser history. No-op outside the browser.
void clearAddressBarQuery() {}

/// Opens a link in a new browser tab. No-op outside the browser.
void openInNewTab(String url) {}

/// Choosing an image file is only available in the browser.
Future<({String dataUrl, int size, String type})?> pickImageFile() async =>
    null;

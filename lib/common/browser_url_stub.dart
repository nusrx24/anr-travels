import 'package:url_launcher/url_launcher.dart';

/// Removes the query string (e.g. a one-time setup code) from the address
/// bar and browser history. No-op outside the browser.
void clearAddressBarQuery() {}

/// Opens a link in the phone's browser (Android).
void openInNewTab(String url) {
  launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
}

/// Choosing an image file is only available in the browser.
Future<({String dataUrl, int size, String type})?> pickImageFile() async =>
    null;

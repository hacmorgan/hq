// Stand-ins for browser_web.dart off the web (e.g. under `flutter test`), where
// there is no browser to open or save anything in.

String assetUrl(String asset) => asset;

void openInNewTab(String url) {}

void download(String url, String filename) {}

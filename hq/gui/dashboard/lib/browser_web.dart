import 'dart:ui_web' as ui_web;

import 'package:web/web.dart' as web;

/// The URL the browser serves a bundled asset from.
String assetUrl(String asset) => ui_web.assetManager.getAssetUrl(asset);

void openInNewTab(String url) => web.window.open(url, '_blank');

/// Have the browser save [url] as [filename].
void download(String url, String filename) {
  final link = web.HTMLAnchorElement()
    ..href = url
    ..download = filename;
  web.document.body!.append(link);
  link.click();
  link.remove();
}

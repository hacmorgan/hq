// Browser-only helpers. dart:ui_web and package:web don't compile on the VM, so
// `flutter test` gets the stub and the web build gets the real thing.
export 'browser_stub.dart' if (dart.library.js_interop) 'browser_web.dart';

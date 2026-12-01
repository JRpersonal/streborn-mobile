/// The app's version: the `version:` line of pubspec.yaml without the build
/// number. A constant, so no plugin is needed to read it at run time;
/// test/app_version_test.dart fails when the two drift apart.
const appVersion = '0.1.0';

/// What the app appends to its web view's user agent. The speaker's phone
/// page tests for `/\bSTRebornApp\//` and then leaves out what only makes
/// sense in a browser: the "Add to Home screen" tip and its own logo tile.
const appUserAgentMarker = 'STRebornApp/$appVersion';

/// The web view's user agent: the platform's own, with the marker at the end.
/// The platform part stays, so the page still sees the real browser engine.
String appUserAgent(String? platformDefault) {
  final base = (platformDefault ?? '').trim();
  if (base.contains('STRebornApp/')) return base;
  return base.isEmpty ? appUserAgentMarker : '$base $appUserAgentMarker';
}

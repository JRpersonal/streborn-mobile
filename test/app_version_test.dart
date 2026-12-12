import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:streborn_mobile/src/app_version.dart';

/// A browser-like default, as Android's WebView reports one.
const _platformUa =
    'Mozilla/5.0 (Linux; Android 15; Pixel 8) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

void main() {
  group('appUserAgent', () {
    test('appends the marker to the platform user agent', () {
      expect(appUserAgent(_platformUa), '$_platformUa STRebornApp/$appVersion');
      expect(
        RegExp(r'\bSTRebornApp/').hasMatch(appUserAgent(_platformUa)),
        isTrue,
      );
    });

    test('is the marker alone when the platform reports none', () {
      expect(appUserAgent(null), 'STRebornApp/$appVersion');
      expect(appUserAgent('  '), 'STRebornApp/$appVersion');
    });

    test('never appends the marker twice', () {
      final once = appUserAgent(_platformUa);
      expect(appUserAgent(once), once);
    });
  });

  test('appVersion is the version in pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final m = RegExp(
      r'^version:\s*([^+\s]+)',
      multiLine: true,
    ).firstMatch(pubspec);
    expect(m, isNotNull);
    expect(appVersion, m!.group(1));
  });
}

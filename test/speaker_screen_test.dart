import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streborn_mobile/l10n/app_localizations.dart';
import 'package:streborn_mobile/src/app_version.dart';
import 'package:streborn_mobile/src/discovery/speaker.dart';
import 'package:streborn_mobile/src/ui/speaker_screen.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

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

  group('SpeakerScreen', () {
    late _FakePlatform platform;

    setUp(() {
      platform = _FakePlatform();
      WebViewPlatform.instance = platform;
    });

    Future<void> pumpScreen(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: SpeakerScreen(
            speaker: Speaker(host: '192.0.2.10', port: 8888, name: 'Kitchen'),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('marks the user agent before it loads the phone page', (
      tester,
    ) async {
      await pumpScreen(tester);
      final c = platform.controller!;
      expect(c.userAgent, '$_platformUa STRebornApp/$appVersion');
      expect(
        c.calls,
        containsAllInOrder(['getUserAgent', 'setUserAgent', 'loadRequest']),
      );
      expect(
        c.calls.indexOf('setUserAgent'),
        lessThan(c.calls.indexOf('loadRequest')),
      );
      expect(c.loaded, 'http://192.0.2.10:8888/');
    });

    testWidgets('still loads the page when the platform cannot set it', (
      tester,
    ) async {
      platform.uaFails = true;
      await pumpScreen(tester);
      final c = platform.controller!;
      expect(c.userAgent, isNull);
      expect(c.loaded, 'http://192.0.2.10:8888/');
    });
  });
}

// ---- a web view that records what the screen asks of it --------------------

class _FakePlatform extends WebViewPlatform {
  _FakeController? controller;
  bool uaFails = false;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => controller = _FakeController(params, uaFails: uaFails);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => _FakeNavigationDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _FakeWebViewWidget(params);
}

class _FakeController extends PlatformWebViewController {
  _FakeController(super.params, {required this.uaFails})
    : super.implementation();

  final bool uaFails;
  final calls = <String>[];
  String? userAgent;
  String? loaded;

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {}

  @override
  Future<String?> getUserAgent() async {
    calls.add('getUserAgent');
    if (uaFails) throw UnimplementedError('getUserAgent');
    return _platformUa;
  }

  @override
  Future<void> setUserAgent(String? userAgent) async {
    calls.add('setUserAgent');
    this.userAgent = userAgent;
  }

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    calls.add('loadRequest');
    loaded = params.uri.toString();
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {}

  @override
  Future<String?> currentUrl() async => loaded;

  @override
  Future<bool> canGoBack() async => false;

  @override
  Future<void> goBack() async {}
}

class _FakeNavigationDelegate extends PlatformNavigationDelegate {
  _FakeNavigationDelegate(super.params) : super.implementation();

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback onNavigationRequest,
  ) async {}

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async {}

  @override
  Future<void> setOnPageFinished(PageEventCallback onPageFinished) async {}

  @override
  Future<void> setOnHttpError(HttpResponseErrorCallback onHttpError) async {}

  @override
  Future<void> setOnProgress(ProgressCallback onProgress) async {}

  @override
  Future<void> setOnWebResourceError(
    WebResourceErrorCallback onWebResourceError,
  ) async {}

  @override
  Future<void> setOnUrlChange(UrlChangeCallback onUrlChange) async {}

  @override
  Future<void> setOnHttpAuthRequest(
    HttpAuthRequestCallback onHttpAuthRequest,
  ) async {}

  @override
  Future<void> setOnSSlAuthError(SslAuthErrorCallback onSslAuthError) async {}
}

class _FakeWebViewWidget extends PlatformWebViewWidget {
  _FakeWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

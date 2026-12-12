import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streborn_mobile/l10n/app_localizations.dart';
import 'package:streborn_mobile/src/app_version.dart';
import 'package:streborn_mobile/src/discovery/speaker.dart';
import 'package:streborn_mobile/src/ui/page_bridge.dart';
import 'package:streborn_mobile/src/ui/speaker_screen.dart';
import 'package:webview_flutter/webview_flutter.dart' show WebViewWidget;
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

    Future<void> pumpScreen(
      WidgetTester tester, {
      Future<Speaker?> Function(Uri)? onSwitched,
      FileSharer? shareFile,
      ThemeMode themeMode = ThemeMode.light,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          themeMode: themeMode,
          theme: ThemeData(brightness: Brightness.light),
          darkTheme: ThemeData(brightness: Brightness.dark),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: SpeakerScreen(
            speaker: Speaker(host: '192.0.2.10', port: 8888, name: 'Kitchen'),
            onSwitched: onSwitched,
            shareFile: shareFile ?? (_, _) async => true,
          ),
        ),
      );
      await tester.pump();
    }

    /// pumpAndSettle never settles: the loading bar animates until the page
    /// reports it finished.
    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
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

    testWidgets('wires dialogs and the channel before the first load', (
      tester,
    ) async {
      await pumpScreen(tester);
      final c = platform.controller!;
      expect(c.onConfirm, isNotNull);
      expect(c.onAlert, isNotNull);
      expect(c.onPrompt, isNotNull);
      expect(c.channels.keys, contains('STRebornApp'));
      expect(c.calls.indexOf('addJavaScriptChannel'),
          lessThan(c.calls.indexOf('loadRequest')));
    });

    testWidgets('confirm() answers with the user\'s choice', (tester) async {
      await pumpScreen(tester);
      final c = platform.controller!;
      const req = JavaScriptConfirmDialogRequest(
          message: 'Restart the speaker?', url: 'http://192.0.2.10:8888/');

      var answer = c.onConfirm!(req);
      await settle(tester);
      expect(find.text('Restart the speaker?'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(await answer, isTrue);

      answer = c.onConfirm!(req);
      await settle(tester);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(await answer, isFalse);
    });

    testWidgets('alert() shows the message until OK', (tester) async {
      await pumpScreen(tester);
      final done = platform.controller!.onAlert!(
          const JavaScriptAlertDialogRequest(message: 'Done', url: ''));
      await settle(tester);
      expect(find.text('Done'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await settle(tester);
      await done;
      expect(find.text('Done'), findsNothing);
    });

    testWidgets('prompt() returns the text typed', (tester) async {
      await pumpScreen(tester);
      final answer = platform.controller!.onPrompt!(
          const JavaScriptTextInputDialogRequest(
              message: 'Name?', url: '', defaultText: 'Kitchen'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), 'Hall');
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(await answer, 'Hall');
    });

    testWidgets('runs the page script after a speaker page loads', (
      tester,
    ) async {
      await pumpScreen(tester);
      final c = platform.controller!;
      platform.delegate!.finished!('http://192.0.2.10:8888/');
      await tester.pump();
      expect(c.scripts, contains(pageScript()));
    });

    testWidgets('a file from the page goes to the share sheet', (
      tester,
    ) async {
      SaveFileRequest? shared;
      await pumpScreen(tester, shareFile: (f, _) async {
        shared = f;
        return true;
      });
      platform.controller!.channels['STRebornApp']!(jsonEncode({
        'type': 'save',
        'name': 'str-diagnostic-20261212120000.json',
        'mime': 'application/json',
        'data': base64Encode(utf8.encode('{"a":1}')),
      }));
      await tester.pump();
      expect(shared, isNotNull);
      expect(shared!.name, 'str-diagnostic-20261212120000.json');
      expect(utf8.decode(shared!.bytes), '{"a":1}');
    });

    testWidgets('without a share sheet a text file goes to the clipboard', (
      tester,
    ) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      await pumpScreen(tester, shareFile: (_, _) async => false);
      platform.controller!.channels['STRebornApp']!(jsonEncode({
        'type': 'save',
        'name': 'd.json',
        'mime': 'application/json',
        'text': '{"a":1}',
      }));
      await tester.pump();
      await tester.pump();
      expect(copied, '{"a":1}');
      expect(find.textContaining('clipboard'), findsOneWidget);
    });

    testWidgets('hiding blanks the page without a history entry', (
      tester,
    ) async {
      await pumpScreen(tester);
      final c = platform.controller!;
      final loadsBefore = c.calls.where((x) => x == 'loadRequest').length;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(c.scripts.last, "location.replace('about:blank')");
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(c.scripts.last, 'location.replace("http://192.0.2.10:8888/")');
      expect(c.calls.where((x) => x == 'loadRequest').length, loadsBefore);
      expect(c.calls, isNot(contains('loadHtmlString')));
    });

    testWidgets('back skips a blank page left in the history', (tester) async {
      await pumpScreen(tester);
      final c = platform.controller!;
      c.history
        ..clear()
        ..addAll([
          'http://192.0.2.10:8888/',
          'about:blank',
          'http://192.0.2.10:8888/#more',
        ]);
      c.onUrl = platform.delegate!.urlChange;
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump();
      expect(c.history.last, 'http://192.0.2.10:8888/');
      expect(find.byType(SpeakerScreen), findsOneWidget);
    });

    testWidgets('title follows a speaker switch made on the page', (
      tester,
    ) async {
      Uri? asked;
      await pumpScreen(tester, onSwitched: (u) async {
        asked = u;
        return Speaker(host: u.host, port: u.port, name: 'Bedroom');
      });
      expect(find.text('Kitchen'), findsOneWidget);
      platform.delegate!.urlChange!(
          // A private address: documentation addresses (192.0.2.x) are not
          // LAN hosts, so the page could not navigate to one in the app.
          const UrlChange(url: 'http://10.0.0.11:8888/#ui2'));
      await tester.pump();
      await tester.pump();
      expect(asked?.host, '10.0.0.11');
      expect(find.text('Bedroom'), findsOneWidget);
      expect(find.text('Kitchen'), findsNothing);
    });

    testWidgets('the web view sits in a SafeArea on the page colour', (
      tester,
    ) async {
      await pumpScreen(tester, themeMode: ThemeMode.dark);
      expect(
        find.ancestor(
            of: find.byType(WebViewWidget), matching: find.byType(SafeArea)),
        findsOneWidget,
      );
      expect(platform.controller!.background, pageBackgroundDark);
    });
  });
}

// ---- a web view that records what the screen asks of it --------------------

class _FakePlatform extends WebViewPlatform {
  _FakeController? controller;
  _FakeNavigationDelegate? delegate;
  bool uaFails = false;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => controller = _FakeController(params, uaFails: uaFails);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => delegate = _FakeNavigationDelegate(params);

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
  final scripts = <String>[];
  final history = <String>[];
  final channels = <String, void Function(String)>{};
  String? userAgent;
  String? loaded;
  Color? background;
  UrlChangeCallback? onUrl;
  Future<void> Function(JavaScriptAlertDialogRequest)? onAlert;
  Future<bool> Function(JavaScriptConfirmDialogRequest)? onConfirm;
  Future<String> Function(JavaScriptTextInputDialogRequest)? onPrompt;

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
    history.add(loaded!);
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    calls.add('loadHtmlString');
  }

  @override
  Future<void> runJavaScript(String javaScript) async {
    scripts.add(javaScript);
  }

  @override
  Future<void> addJavaScriptChannel(
    JavaScriptChannelParams javaScriptChannelParams,
  ) async {
    calls.add('addJavaScriptChannel');
    channels[javaScriptChannelParams.name] = (m) => javaScriptChannelParams
        .onMessageReceived(JavaScriptMessage(message: m));
  }

  @override
  Future<void> setBackgroundColor(Color color) async => background = color;

  @override
  Future<String?> getTitle() async => null;

  @override
  Future<void> setOnJavaScriptAlertDialog(
    Future<void> Function(JavaScriptAlertDialogRequest request) f,
  ) async => onAlert = f;

  @override
  Future<void> setOnJavaScriptConfirmDialog(
    Future<bool> Function(JavaScriptConfirmDialogRequest request) f,
  ) async => onConfirm = f;

  @override
  Future<void> setOnJavaScriptTextInputDialog(
    Future<String> Function(JavaScriptTextInputDialogRequest request) f,
  ) async => onPrompt = f;

  @override
  Future<String?> currentUrl() async =>
      history.isEmpty ? loaded : history.last;

  @override
  Future<bool> canGoBack() async => history.length > 1;

  @override
  Future<void> goBack() async {
    if (history.length < 2) return;
    history.removeLast();
    onUrl?.call(UrlChange(url: history.last));
  }
}

class _FakeNavigationDelegate extends PlatformNavigationDelegate {
  _FakeNavigationDelegate(super.params) : super.implementation();

  PageEventCallback? finished;
  UrlChangeCallback? urlChange;

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback onNavigationRequest,
  ) async {}

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async {}

  @override
  Future<void> setOnPageFinished(PageEventCallback onPageFinished) async =>
      finished = onPageFinished;

  @override
  Future<void> setOnHttpError(HttpResponseErrorCallback onHttpError) async {}

  @override
  Future<void> setOnProgress(ProgressCallback onProgress) async {}

  @override
  Future<void> setOnWebResourceError(
    WebResourceErrorCallback onWebResourceError,
  ) async {}

  @override
  Future<void> setOnUrlChange(UrlChangeCallback onUrlChange) async =>
      urlChange = onUrlChange;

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

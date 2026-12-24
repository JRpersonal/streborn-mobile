// Store screenshots: renders the real app with demo speakers at each store
// size, in English and German, and writes PNGs. Not part of the normal suite
// (`flutter test` runs test/ only). Run everything with
//
//   python tool/make_screenshots.py
//
// which first captures the speaker's phone page with Playwright
// (tool/shoot_phone_page.mjs), then runs this file
// (`flutter test screenshots/`), then flattens the PNGs to 24-bit RGB under
// store/screenshots/ and copies them where fastlane expects them.
//
// What is real here: every native screen, its theme, its localisation and
// the discovery code (fed by the same fake network the unit tests use). The
// one stand-in is the web view: a widget test cannot run a browser, so a fake
// WebViewPlatform draws the Playwright capture of the phone page in its
// place, at the exact size the web view has on that device.
//
// Demo data only: placeholder names, addresses from 192.0.2.0/24
// (documentation range), placeholder device ids.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streborn_mobile/src/app.dart';
import 'package:streborn_mobile/src/discovery/address.dart';
import 'package:streborn_mobile/src/discovery/prober.dart';
import 'package:streborn_mobile/src/discovery/speaker.dart';
import 'package:streborn_mobile/src/discovery/speaker_store.dart';
import 'package:streborn_mobile/src/platform/device_platform.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../test/support/fakes.dart';

class Device {
  const Device(this.dir, this.pixels, this.dpr, this.platform);

  /// Folder under store/screenshots/.
  final String dir;

  /// The store size in pixels (portrait).
  final Size pixels;
  final double dpr;
  final TargetPlatform platform;
}

/// Keep in step with DEVICES in tool/shoot_phone_page.mjs.
const devices = [
  Device('android', Size(1080, 1920), 2.5, TargetPlatform.android),
  Device('iphone-6.9', Size(1320, 2868), 3, TargetPlatform.iOS),
];

/// Store locale folder and the app locale it is rendered in.
const languages = {'en-US': Locale('en', 'US'), 'de-DE': Locale('de', 'DE')};

/// Page language code used by tool/shoot_phone_page.mjs.
const pageLang = {'en-US': 'en', 'de-DE': 'de'};

/// Demo speaker names per store language. tool/shoot_phone_page.mjs renames
/// the speakers on the captured page the same way.
const speakerNames = {
  'en-US': (
    living: 'Living Room',
    kitchen: 'Kitchen',
    bedroom: 'Bedroom',
    office: 'Office',
  ),
  'de-DE': (
    living: 'Wohnzimmer',
    kitchen: 'Küche',
    bedroom: 'Schlafzimmer',
    office: 'Büro',
  ),
};

final root = Directory.current.path;
String rawDir(Device d, String lang) =>
    '$root/build/store-shots/raw/${d.dir}/$lang';
String pageShot(Device d, String lang, String view) =>
    '$root/build/store-shots/page/${d.dir}/${pageLang[lang]}/$view.png';

void main() {
  setUpAll(() async {
    await _loadFonts();
    WebViewPlatform.instance = _ShotWebViewPlatform();
  });

  for (final d in devices) {
    for (final lang in languages.keys) {
      testWidgets('store screenshots ${d.dir} $lang', (tester) async {
        await _shootAll(tester, d, lang);
      });
    }
  }
}

Future<void> _shootAll(WidgetTester tester, Device d, String lang) async {
  tester.view.physicalSize = d.pixels;
  tester.view.devicePixelRatio = d.dpr;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  tester.platformDispatcher.localesTestValue = [languages[lang]!];
  tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
  debugDefaultTargetPlatformOverride = d.platform;
  // flutter_test draws shadows as black outlines and the app shows the
  // debug banner; a release build has neither.
  debugDisableShadows = false;
  WidgetsApp.debugAllowBannerOverride = false;
  final out = Directory(rawDir(d, lang))..createSync(recursive: true);
  final pages = {
    for (final v in ['play', 'keys', 'find'])
      v: await tester.runAsync(() => _decode(File(pageShot(d, lang, v)))),
  };

  final n = speakerNames[lang]!;
  try {
    // 1. The speaker list: four STR speakers on the demo network.
    final lan = FakeLan()
      ..agent(
        '192.0.2.50:8888',
        agentVersion(version: 'v1.22.3', name: n.living, model: 'SoundTouch 30', deviceId: idA),
      )
      ..agent(
        '192.0.2.51:8888',
        agentVersion(version: 'v1.22.3', name: n.kitchen, model: 'SoundTouch 10', deviceId: idB),
      )
      ..agent(
        '192.0.2.52:17008',
        agentVersion(version: 'v1.22.3',
          name: n.bedroom,
          model: 'SoundTouch Portable',
          deviceId: idC,
        ),
      )
      ..agent(
        '192.0.2.53:8888',
        agentVersion(version: 'v1.22.3',
          name: n.office,
          model: 'SoundTouch 20',
          deviceId: 'AABBCCDDEE04',
        ),
      );
    final store = MemorySpeakerStore()
      ..speakers = [
        for (final (host, port) in [
          ('192.0.2.50', 8888),
          ('192.0.2.51', 8888),
          ('192.0.2.52', 17008),
          ('192.0.2.53', 8888),
        ])
          Speaker(host: host, port: port, lastSeen: DateTime.utc(2026, 11, 20)),
      ];
    await _pumpApp(tester, lan, store, const ValueKey('list'), device: d);
    await _wait(tester, 6);
    expect(find.text(n.living), findsOneWidget);
    await _shoot(tester, out, '01-speakers');

    // 2 to 4. A speaker's page: playing, the keys, finding a station.
    _page.value = pages['play'];
    await tester.tap(find.text(n.living));
    await _wait(tester, 2);
    await _shoot(tester, out, '02-playing');
    _page.value = pages['keys'];
    await tester.pump();
    await _shoot(tester, out, '03-keys');
    _page.value = pages['find'];
    await tester.pump();
    await _shoot(tester, out, '04-find-station');

    // 6. About, from the list.
    await tester.tap(find.byIcon(Icons.arrow_back));
    await _wait(tester, 6);
    await tester.tap(find.byIcon(Icons.info_outline));
    await _wait(tester, 2);
    await _shoot(tester, out, '06-about');

    // 5. First start before any speaker runs STR: the guide, naming the
    // stock speakers the sweep saw.
    final empty = FakeLan()
      ..stock(
        '192.0.2.51',
        name: n.kitchen,
        type: 'SoundTouch 10',
        deviceId: 'AABBCCDDEE11',
      )
      ..stock(
        '192.0.2.53',
        name: n.office,
        type: 'SoundTouch 20',
        deviceId: 'AABBCCDDEE13',
      );
    await _pumpApp(
      tester,
      empty,
      MemorySpeakerStore(),
      const ValueKey('guide'),
      device: d,
      onWifi: true,
    );
    await _wait(tester, 12);
    expect(find.byIcon(Icons.computer_outlined), findsOneWidget);
    await _shoot(tester, out, '05-setup-guide');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  } finally {
    _page.value = null;
    debugDefaultTargetPlatformOverride = null;
    debugDisableShadows = true;
    WidgetsApp.debugAllowBannerOverride = true;
    tester.view.reset();
    tester.platformDispatcher.clearAllTestValues();
  }
}

final _boundary = GlobalKey();

Future<void> _pumpApp(
  WidgetTester tester,
  FakeLan lan,
  SpeakerStore store,
  Key key, {
  required Device device,
  bool onWifi = false,
}) async {
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: StRebornApp(
        key: key,
        services: AppServices(
          mdns: FakeMdnsBrowser(),
          prober: Prober(client: lan.client()),
          store: store,
          localAddresses: () async =>
              onWifi ? const [LocalAddress('wlan0', '192.0.2.5')] : const [],
          requirePrivateLan: false,
          // The hints are worded for the device (the iOS sets name the
          // iPhone's settings path).
          platform: StaticDevicePlatform(device.platform == TargetPlatform.iOS
              ? DeviceKind.iphone
              : DeviceKind.android),
        ),
      ),
    ),
  );
}

/// Lets discovery, timers and page transitions run for [seconds] of fake
/// time. Not pumpAndSettle: the list's progress bar animates while
/// discovery is busy.
Future<void> _wait(WidgetTester tester, int seconds) async {
  for (var i = 0; i < seconds * 4; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

Future<void> _shoot(WidgetTester tester, Directory out, String name) async {
  expect(find.byType(ErrorWidget), findsNothing);
  final boundary =
      _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final dpr = tester.view.devicePixelRatio;
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  File('${out.path}/$name.png').writeAsBytesSync(bytes!);
}

Future<ui.Image> _decode(File f) async {
  if (!f.existsSync()) {
    throw StateError(
      '${f.path} is missing: run tool/shoot_phone_page.mjs '
      '(or tool/make_screenshots.py) first',
    );
  }
  final codec = await ui.instantiateImageCodec(f.readAsBytesSync());
  return (await codec.getNextFrame()).image;
}

// ---- fonts ---------------------------------------------------------------

/// Widget tests draw every glyph as a box unless real fonts are loaded.
/// Roboto and the Material icons come with the Flutter SDK. Roboto also
/// stands in for the iOS system font (San Francisco is not on this machine
/// and may not be redistributed), under the family names the iOS theme asks
/// for.
Future<void> _loadFonts() async {
  final dir = _materialFonts();
  Future<void> family(String name, List<String> files) async {
    final loader = FontLoader(name);
    for (final f in files) {
      final bytes = File('${dir.path}/$f').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }

  const roboto = [
    'roboto-regular.ttf',
    'roboto-medium.ttf',
    'roboto-bold.ttf',
    'roboto-light.ttf',
  ];
  for (final name in [
    'Roboto',
    'CupertinoSystemText',
    'CupertinoSystemDisplay',
    '.SF Pro Text',
    '.SF Pro Display',
  ]) {
    await family(name, roboto);
  }
  await family('MaterialIcons', ['materialicons-regular.otf']);
}

Directory _materialFonts() {
  const rel = 'bin/cache/artifacts/material_fonts';
  final env = Platform.environment['FLUTTER_ROOT'];
  if (env != null && Directory('$env/$rel').existsSync()) {
    return Directory('$env/$rel');
  }
  // flutter_tester lives under <flutter>/bin/cache/artifacts/engine/...
  var d = File(Platform.resolvedExecutable).parent;
  while (d.parent.path != d.path) {
    final fonts = Directory('${d.path}/$rel');
    if (fonts.existsSync()) return fonts;
    d = d.parent;
  }
  throw StateError('Flutter SDK fonts not found; set FLUTTER_ROOT');
}

// ---- the web view stand-in ----------------------------------------------

/// The phone page capture the fake web view shows.
final _page = ValueNotifier<ui.Image?>(null);

class _ShotWebViewPlatform extends WebViewPlatform {
  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => _ShotController(params);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => _ShotNavigationDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _ShotWebViewWidget(params);
}

class _ShotController extends PlatformWebViewController {
  _ShotController(super.params) : super.implementation();

  _ShotNavigationDelegate? _nav;
  String? _url;

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {
    _nav = handler as _ShotNavigationDelegate;
  }

  /// "Loads" at once: the page has finished, so no progress bar shows.
  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    _url = params.uri.toString();
    _nav?.started?.call(_url!);
    _nav?.finished?.call(_url!);
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {}

  @override
  Future<String?> currentUrl() async => _url;

  @override
  Future<bool> canGoBack() async => false;

  @override
  Future<void> goBack() async {}
}

class _ShotNavigationDelegate extends PlatformNavigationDelegate {
  _ShotNavigationDelegate(super.params) : super.implementation();

  PageEventCallback? started;
  PageEventCallback? finished;

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback onNavigationRequest,
  ) async {}

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async =>
      started = onPageStarted;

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
  Future<void> setOnUrlChange(UrlChangeCallback onUrlChange) async {}

  @override
  Future<void> setOnHttpAuthRequest(
    HttpAuthRequestCallback onHttpAuthRequest,
  ) async {}

  @override
  Future<void> setOnSSlAuthError(SslAuthErrorCallback onSslAuthError) async {}
}

class _ShotWebViewWidget extends PlatformWebViewWidget {
  _ShotWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ui.Image?>(
    valueListenable: _page,
    builder: (context, image, _) => SizedBox.expand(
      child: image == null
          ? const ColoredBox(color: Color(0xFFF3F3F4))
          : RawImage(image: image, fit: BoxFit.fill),
    ),
  );
}

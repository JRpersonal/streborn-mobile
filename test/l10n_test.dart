import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streborn_mobile/l10n/app_localizations.dart';
import 'package:streborn_mobile/src/app.dart';
import 'package:streborn_mobile/src/discovery/prober.dart';
import 'package:streborn_mobile/src/discovery/speaker_store.dart';

import 'support/fakes.dart';

/// The phone page's languages (internal/webui/assets/index.html in the main
/// repo). The app speaks every one of them, so a user meets one language
/// from the speaker list to the remote control.
const phonePageLanguages = [
  'en', 'de', 'nl', 'fr', 'es', 'pl', 'tr', 'ar', 'ja', 'lt', 'lv', 'uk', //
  'zh', 'zh_Hant', 'pt', 'sv', 'da', 'nb', 'fi', 'it', 'cs', //
];

/// The tag Android and iOS know a language by: `zh` is Simplified Chinese,
/// `zh_Hant` Traditional; every other code is the same.
String _osTag(String lang) =>
    const {'zh': 'zh-Hans', 'zh_Hant': 'zh-Hant'}[lang] ?? lang;

final _osTags = phonePageLanguages.map(_osTag).toSet();

Locale _locale(String lang) => switch (lang.split('_')) {
      [final l, final script] =>
        Locale.fromSubtags(languageCode: l, scriptCode: script),
      _ => Locale(lang),
    };

Map<String, Map<String, Object?>> _arbs() {
  final out = <String, Map<String, Object?>>{};
  for (final f in Directory('lib/l10n').listSync()) {
    final name = f.uri.pathSegments.last;
    final m = RegExp(r'^app_(\w+)\.arb$').firstMatch(name);
    if (m == null) continue;
    out[m[1]!] =
        jsonDecode(File(f.path).readAsStringSync()) as Map<String, Object?>;
  }
  return out;
}

/// The arguments a message uses: `{name}`, and the selector of
/// `{device, select, ...}` / `{count, plural, ...}`.
Set<String> _args(String message) => {
      for (final m in RegExp(
        r'\{(\w+)\s*(?:\}|,\s*(?:select|plural|selectordinal)\s*,)',
      ).allMatches(message))
        m[1]!,
    };

void main() {
  final arbs = _arbs();
  final en = arbs['en']!;
  final keys = en.keys.where((k) => !k.startsWith('@')).toList();

  test('there is an ARB file for every phone-page language, and no other', () {
    expect(arbs.keys.toSet(), phonePageLanguages.toSet());
    for (final e in arbs.entries) {
      expect(e.value['@@locale'], e.key, reason: 'app_${e.key}.arb');
    }
    expect(
      AppLocalizations.supportedLocales.map((l) => l.toString()).toSet(),
      phonePageLanguages.toSet(),
    );
  });

  test('every ARB has every key, and nothing more', () {
    for (final e in arbs.entries) {
      final own = e.value.keys.where((k) => !k.startsWith('@')).toSet();
      expect(own.difference(keys.toSet()), isEmpty,
          reason: 'extra in app_${e.key}.arb');
      expect(keys.toSet().difference(own), isEmpty,
          reason: 'missing in app_${e.key}.arb');
      for (final k in keys) {
        expect(e.value[k], isA<String>(), reason: '${e.key}.$k');
        expect((e.value[k] as String).trim(), isNotEmpty, reason: '${e.key}.$k');
      }
    }
  });

  test('every translation uses the same placeholders as English', () {
    for (final k in keys) {
      final want = _args(en[k] as String);
      final declared =
          ((en['@$k'] as Map?)?['placeholders'] as Map?)?.keys.toSet() ?? {};
      expect(want, declared, reason: 'en.$k uses what @$k declares');
      for (final e in arbs.entries) {
        expect(_args(e.value[k] as String), want, reason: '${e.key}.$k');
      }
    }
  });

  test('the app name and the legal names stay as they are', () {
    for (final e in arbs.entries) {
      final m = e.value;
      expect(m['appTitle'], 'ST Reborn', reason: e.key);
      expect(m['aboutTrademark'], allOf(contains('SoundTouch'),
          contains('Bose Corporation')), reason: e.key);
      expect(m['aboutCopyright'], allOf(contains('Jens Roggenfelder'),
          contains('Apache License 2.0')), reason: e.key);
    }
  });

  test('iOS lists every language and has its local network text', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    final start = plist.indexOf('<key>CFBundleLocalizations</key>');
    expect(start, isNonNegative);
    final block = plist.substring(start, plist.indexOf('</array>', start));
    final listed = RegExp(r'<string>([\w-]+)</string>')
        .allMatches(block)
        .map((m) => m[1]!)
        .toSet();
    expect(listed, _osTags);

    final proj = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    for (final l in _osTags) {
      final strings = File('ios/Runner/$l.lproj/InfoPlist.strings');
      expect(strings.existsSync(), isTrue, reason: '$l.lproj');
      expect(strings.readAsStringSync(),
          matches(RegExp(r'"NSLocalNetworkUsageDescription" = ".+";')),
          reason: '$l.lproj');
      expect(proj, matches(RegExp('path = "?$l\\.lproj/InfoPlist\\.strings"?;')),
          reason: '$l in the Xcode project');
      expect(proj, matches(RegExp('knownRegions = \\([^)]*\\b$l"?,', dotAll: true)),
          reason: '$l in knownRegions');
    }
  });

  test('Android offers every language as an app language', () {
    final xml =
        File('android/app/src/main/res/xml/locales_config.xml').readAsStringSync();
    final listed = RegExp(r'<locale android:name="([\w-]+)"/>')
        .allMatches(xml)
        .map((m) => m[1]!)
        .toSet();
    expect(listed, _osTags);
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android:localeConfig="@xml/locales_config"'));
  });

  test('a phone set to Chinese gets the script it reads', () {
    Locale pick(Locale phone) => basicLocaleListResolution(
        [phone], AppLocalizations.supportedLocales);
    Locale zh(String script, String country) => Locale.fromSubtags(
        languageCode: 'zh', scriptCode: script, countryCode: country);
    expect(pick(zh('Hans', 'CN')).toString(), 'zh');
    expect(pick(zh('Hant', 'TW')).toString(), 'zh_Hant');
    expect(pick(zh('Hant', 'HK')).toString(), 'zh_Hant');
    expect(pick(const Locale('pt', 'PT')).toString(), 'pt');
  });

  test('the download link opens the website in the app language', () {
    const sitePath = {
      'zh': 'zh-cn', 'zh_Hant': 'zh-tw', 'pt': 'pt-br', 'nb': 'no', //
    };
    for (final e in arbs.entries) {
      final path = e.key == 'en' ? '' : '${sitePath[e.key] ?? e.key}/';
      expect(e.value['guideDownloadUrl'], 'https://st-reborn.de/$path?from=app#download',
          reason: e.key);
    }
  });

  testWidgets('Arabic lays the app out right to left', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('ar')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(StRebornApp(
      services: AppServices(
        mdns: FakeMdnsBrowser(),
        prober: Prober(client: FakeLan().client()),
        store: MemorySpeakerStore(),
        localAddresses: () async => const [],
        requirePrivateLan: false,
      ),
    ));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    final title = find.text('السمّاعات');
    expect(title, findsOneWidget);
    expect(Directionality.of(tester.element(title)), TextDirection.rtl);
    // The refresh and About buttons sit at the left edge in RTL.
    final appBar = tester.getRect(find.byType(AppBar));
    final about = tester.getRect(find.byTooltip('حول التطبيق'));
    expect(about.center.dx, lessThan(appBar.center.dx));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('every language renders the speaker list', (tester) async {
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    for (final lang in phonePageLanguages) {
      tester.platformDispatcher.localesTestValue = [_locale(lang)];
      await tester.pumpWidget(StRebornApp(
        key: ValueKey(lang),
        services: AppServices(
          mdns: FakeMdnsBrowser(),
          prober: Prober(client: FakeLan().client()),
          store: MemorySpeakerStore(),
          localAddresses: () async => const [],
          requirePrivateLan: false,
        ),
      ));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      final title = arbs[lang]!['speakersTitle'] as String;
      expect(find.text(title), findsOneWidget, reason: lang);
      expect(tester.takeException(), isNull, reason: lang);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}

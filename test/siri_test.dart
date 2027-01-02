import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:streborn_mobile/src/discovery/speaker.dart';
import 'package:streborn_mobile/src/discovery/speaker_store.dart';
import 'package:streborn_mobile/src/discovery/stereo_pair.dart';
import 'package:streborn_mobile/src/platform/device_platform.dart';
import 'package:streborn_mobile/src/ui/about_screen.dart';

import 'l10n_test.dart' show phonePageLanguages;
import 'support/fakes.dart';

/// The iPhone's Siri actions (ios/Runner/Siri) run without Flutter. These
/// tests hold the Dart side to what the Swift side reads, and the 20
/// languages to each other.
void main() {
  const siri = 'ios/Runner/Siri';
  final fixture = File('ios/RunnerTests/speakers.v1.json').readAsStringSync().trim();

  List<Speaker> speakers() {
    StereoPair pair() => const StereoPair(
        name: 'Living Room', masterId: idB, memberIds: {idB, idC});
    return [
      Speaker(
          host: '192.0.2.10', port: 8888, ids: {idA, 'AABBCCDDEE11'},
          name: 'Küche', model: 'SoundTouch 20', version: 'v1.24.0',
          lastSeen: DateTime.utc(2026, 12, 24, 18, 30)),
      Speaker(
          host: '192.0.2.11', port: 17008, ids: {idB}, name: 'Left',
          model: 'SoundTouch 10', version: 'v1.24.0',
          lastSeen: DateTime.utc(2026, 12, 24, 18, 29))
        ..pair = pair(),
      Speaker(
          host: '192.0.2.12', port: 8888, ids: {idC}, name: 'Right',
          model: 'SoundTouch 10', version: 'v1.24.0',
          lastSeen: DateTime.utc(2026, 12, 24, 18, 28))
        ..pair = pair(),
      Speaker(
          host: '192.0.2.13', port: 8888, version: 'v0.9.0',
          lastSeen: DateTime.utc(2026, 12, 24, 18, 27)),
    ];
  }

  test('the stored speaker list is what the Swift tests read', () {
    // A change here means Siri no longer reads the list: update
    // SpeakerBook.swift and the fixture together.
    expect(PrefsSpeakerStore.encodeSpeakers(speakers()), fixture);
    expect(
        PrefsSpeakerStore.encodeSpeakers(PrefsSpeakerStore.decodeSpeakers(fixture)),
        fixture,
        reason: 'a restart must not lose the pair');
  });

  test('the list lands in UserDefaults under the key Siri reads', () async {
    // The legacy shared_preferences API writes to UserDefaults.standard under
    // the prefixed key as it is. The async API would use another key.
    final legacy = InMemorySharedPreferencesStore.empty();
    SharedPreferencesStorePlatform.instance = legacy;
    final newer = InMemorySharedPreferencesAsync.empty();
    SharedPreferencesAsyncPlatform.instance = newer;
    await PrefsSpeakerStore().saveSpeakers(speakers());
    final all = await legacy.getAllWithParameters(GetAllParameters(
        filter: PreferencesFilter(prefix: '')));
    final swift = File('$siri/SpeakerBook.swift').readAsStringSync();
    final key = RegExp(r'defaultsKey = "(flutter\.[^"]+)"').firstMatch(swift)![1]!;
    expect(all[key], fixture);
  });

  group('texts', () {
    final entry = RegExp(r'^"((?:[^"\\]|\\.)*)" = "((?:[^"\\]|\\.)*)";$');
    Map<String, String> read(String lang, String table) {
      final dir = const {'zh': 'zh-Hans', 'zh_Hant': 'zh-Hant'}[lang] ?? lang;
      final out = <String, String>{};
      for (final line
          in File('ios/Runner/$dir.lproj/$table.strings').readAsLinesSync()) {
        if (line.isEmpty || line.startsWith('/*')) continue;
        final m = entry.firstMatch(line);
        expect(m, isNotNull, reason: '$dir/$table: $line');
        expect(out.containsKey(m![1]), isFalse, reason: '$dir twice: ${m[1]}');
        out[m[1]!] = m[2]!;
      }
      return out;
    }

    /// `${speaker}`, `%@`, `%lld`, with or without a position.
    List<String> marks(String s) => [
          for (final m in RegExp(r'\$\{\w+\}|%(?:\d\$)?(@|lld)').allMatches(s))
            m[1] ?? m[0]!,
        ]..sort();

    /// The Swift literal as the key iOS looks up.
    String asKey(String literal) => literal
        .replaceAll(r'\(.applicationName)', r'${applicationName}')
        .replaceAllMapped(RegExp(r'\\\(\\\.\$(\w+)\)'), (m) => '\${${m[1]}}');

    for (final table in ['AppShortcuts', 'Localizable']) {
      test('$table.strings is complete in every language', () {
        final en = read('en', table);
        expect(en, isNotEmpty);
        for (final e in en.entries) {
          expect(e.value, e.key);
        }
        for (final lang in phonePageLanguages) {
          final own = read(lang, table);
          expect(own.keys.toSet(), en.keys.toSet(), reason: lang);
          for (final e in own.entries) {
            expect(marks(e.value), marks(e.key), reason: '$lang: ${e.key}');
            expect(e.value, isNot(matches(RegExp('[–—]| - '))),
                reason: '$lang: ${e.key}');
          }
          if (table == 'AppShortcuts') {
            expect(own.values.toSet().length, own.length,
                reason: '$lang: two actions share a phrase');
            // "Turn on {station}" and "turn on {speaker}" would be one
            // sentence to Siri.
            Set<String> with_(String mark) => {
                  for (final v in own.values)
                    if (v.contains('\${$mark}')) v.replaceAll('\${$mark}', '*'),
                };
            expect(with_('station').intersection(with_('speaker')), isEmpty,
                reason: '$lang: a station and a speaker share a phrase');
          }
        }
      });
    }

    test('every phrase in the code has a translation, and no other', () {
      final code = File('$siri/SpeakerShortcuts.swift').readAsStringSync();
      final phrases = [
        for (final m in RegExp(r'^\s+"(.*applicationName\).*)",$', multiLine: true)
            .allMatches(code))
          asKey(m[1]!),
      ];
      expect(phrases.toSet(), read('en', 'AppShortcuts').keys.toSet());
      for (final p in phrases) {
        expect(RegExp(r'\$\{(?!applicationName)').allMatches(p).length,
            lessThanOrEqualTo(1), reason: p);
      }
      expect('AppShortcut('.allMatches(code).length, lessThanOrEqualTo(10));

      // Apple's limit of 1000 counts a phrase once per name it can hold.
      final book = File('$siri/SpeakerBook.swift').readAsStringSync();
      int budget(String name) =>
          int.parse(RegExp('static let $name = (\\d+)').firstMatch(book)![1]!);
      int count(String mark) => phrases.where((p) => p.contains('\${$mark}')).length;
      final station = count('station'), speaker = count('speaker');
      final number = count('number');
      expect(budget('perStation'), station);
      expect(budget('perSpeaker'), speaker);
      expect(budget('fixed'),
          phrases.length - station - speaker - number + number * (12 + 5));
      expect(budget('limit'), lessThanOrEqualTo(900));
      // Six speakers with 71 named keys keep all of them.
      expect(budget('fixed') + 6 * speaker + 71 * station,
          lessThanOrEqualTo(budget('limit')));
    });

    test('Siri knows the ways people ask for a station', () {
      final en = read('en', 'AppShortcuts').keys;
      for (final (start, words) in [
        ('Play', ['with', 'on', 'in']),
        ('Start', ['with']),
        ('Start playing', ['on', 'in']),
      ]) {
        for (final word in words) {
          expect(en, contains('$start \${station} $word \${applicationName}'));
        }
      }
    });

    test('Siri knows the ways people ask for music', () {
      final code = File('$siri/SpeakerShortcuts.swift').readAsStringSync();
      // They must not ask back: all of them resume.
      final resume = code.split('AppShortcut(').singleWhere(
          (s) => s.contains('intent: ResumeIntent()'));
      for (final start in ['Play music', 'Start playing music', 'Start the music']) {
        for (final word in ['with', 'on', 'in']) {
          expect(resume, contains('"$start $word \\(.applicationName)"'));
        }
      }
    });

    test('the about page quotes what Siri or the Shortcuts app really has', () {
      // Siri does not speak these; the text names the Shortcuts actions instead.
      const withoutSiri = {'cs', 'lt', 'lv', 'pl', 'uk'};
      const station = r'Play ${station} with ${applicationName}';
      for (final lang in {'en', ...phonePageLanguages}) {
        final arb = jsonDecode(File('lib/l10n/app_$lang.arb').readAsStringSync())
            as Map<String, dynamic>;
        final about = arb['aboutSiri'] as String;
        expect(about, contains('ST Reborn'), reason: lang);
        expect(about, isNot(matches(RegExp('[–—]| - '))), reason: lang);
        if (withoutSiri.contains(lang)) {
          final own = read(lang, 'Localizable');
          for (final title in
              ['Play station or playlist', 'Louder', 'Play a key', 'Key 11']) {
            expect(about, contains(own[title]), reason: lang);
          }
          continue;
        }
        final own = read(lang, 'AppShortcuts');
        String said(String phrase) =>
            own[phrase]!.replaceAll(r'${applicationName}', 'ST Reborn');
        final lines = about.split('\n');
        expect(lines, hasLength(6), reason: lang);
        expect(lines[0], contains('ST Reborn'), reason: lang);
        expect(lines[1], contains(said(station).replaceAll(r'${station}', 'Radio Paradise')),
            reason: lang);
        expect(lines[2], contains(said(r'Make the music louder with ${applicationName}')),
            reason: lang);
        expect(lines[4], contains(said(r'Play a station with ${applicationName}')),
            reason: lang);
        final key = read(lang, 'Localizable')['Key 11']!;
        expect(lines[5], startsWith(key), reason: lang);
        expect(lines[5],
            contains(said(r'Play ${number} with ${applicationName}').replaceAll(r'${number}', key)),
            reason: lang);
      }
    });

    test('the second row of keys is called 11 to 66', () {
      final en = read('en', 'Localizable').keys;
      for (final lang in phonePageLanguages) {
        final own = read(lang, 'Localizable');
        for (var n = 1; n <= 6; n++) {
          expect(own['Key ${n * 11}'], own['Key 1']!.replaceAll('1', '${n * 11}'), reason: lang);
          expect(own['Key $n twice'], contains('$n'), reason: lang);
        }
      }
      // The former names, with the press below them. 11 is key 1 now.
      final code = File('$siri/SpeakerIntents.swift').readAsStringSync();
      for (final old in [7, 8, 9, 10, 12]) {
        expect(en, contains('Key $old'));
        expect(code, contains('title: "Key $old", subtitle: "Key ${old - 6} twice"'));
      }
    });

    test('"needs a newer STR" names the update card as the page does', () {
      for (final lang in {'en', ...phonePageLanguages}) {
        final arb = jsonDecode(File('lib/l10n/app_$lang.arb').readAsStringSync())
            as Map<String, dynamic>;
        final said = read(lang, 'Localizable')
            .entries
            .singleWhere((e) => e.key.startsWith('%@ needs a newer STR'))
            .value;
        expect(said, contains(arb['agentUpdateOpen'] as String), reason: lang);
        expect(said, isNot(matches(RegExp('[–—]| - '))), reason: lang);
      }
    });

    test('every fixed text in the code has a translation, and no other', () {
      final known = read('en', 'Localizable').keys.toSet();
      // Interpolated texts turn into %@ or %lld; which one, the count of
      // marks cannot tell, so both read as the same here.
      String loose(String s) => s
          .replaceAllMapped(RegExp(r'\\\((?:[^()]|\([^()]*\))*\)'), (_) => '%')
          .replaceAll(RegExp('%@|%lld'), '%');
      final used = <String>{};
      for (final f in ['SpeakerIntents', 'SpeakerShortcuts']) {
        for (final line in File('$siri/$f.swift').readAsLinesSync()) {
          final code = line.trimLeft();
          if (code.startsWith('//') || code.contains('applicationName')) continue;
          for (final m in RegExp(r'"((?:[^"\\]|\\.)*)"').allMatches(code)) {
            used.add(loose(asKey(m[1]!)));
          }
        }
      }
      expect(known.map(loose).toSet().difference(used), isEmpty,
          reason: 'translated but not used');
      final sentence = RegExp('^[A-Z%].*[a-z]');
      expect(
          used
              .where((u) =>
                  sentence.hasMatch(u) && !known.map(loose).contains(u))
              .where((u) => !const {'STANDBY', 'INVALID_SOURCE'}.contains(u)),
          isEmpty,
          reason: 'used but not translated');
    });
  });

  test('the Siri files are part of the app', () {
    final proj = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    for (final f in Directory(siri).listSync()) {
      expect(proj, contains('${f.uri.pathSegments.last} in Sources */,'));
    }
    expect(proj, contains('Localizable.strings in Resources */,'));
    expect(proj, contains('AppShortcuts.strings in Resources */,'));
    for (final lang in phonePageLanguages) {
      final dir = const {'zh': 'zh-Hans', 'zh_Hant': 'zh-Hant'}[lang] ?? lang;
      expect(proj, contains('$dir.lproj/Localizable.strings'));
      expect(proj, contains('$dir.lproj/AppShortcuts.strings'));
    }
  });

  test('the about page names Siri only where it works', () {
    const v = 'Version 27.3 (Build 24D1)';
    expect(AboutScreen.siriKnowsSpeakers(DeviceKind.iphone, v), isTrue);
    expect(AboutScreen.siriKnowsSpeakers(DeviceKind.ipad, v), isTrue);
    expect(AboutScreen.siriKnowsSpeakers(DeviceKind.mac, v), isFalse);
    expect(AboutScreen.siriKnowsSpeakers(DeviceKind.android, v), isFalse);
    expect(
        AboutScreen.siriKnowsSpeakers(
            DeviceKind.iphone, 'Version 15.8.4 (Build 19H390)'),
        isFalse);
  });
}

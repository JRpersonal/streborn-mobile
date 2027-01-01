import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:streborn_mobile/src/ui/navigation_policy.dart';
import 'package:streborn_mobile/src/ui/page_bridge.dart';
import 'package:streborn_mobile/src/ui/page_layout.dart';

void main() {
  group('parseBridgeMessage', () {
    test('reads a base64 file as the injected script sends it', () {
      final m = parseBridgeMessage(jsonEncode({
        'type': 'save',
        'name': 'str-diagnostic-20261212120000.json',
        'mime': 'application/json',
        'data': base64Encode(utf8.encode('{"ok":true}')),
      }));
      expect(m, isA<SaveFileRequest>());
      final r = m as SaveFileRequest;
      expect(r.name, 'str-diagnostic-20261212120000.json');
      expect(r.mime, 'application/json');
      expect(utf8.decode(r.bytes), '{"ok":true}');
      expect(textOf(r), '{"ok":true}');
    });

    test('reads plain text, the simplest form for the page itself', () {
      final m = parseBridgeMessage(jsonEncode(
          {'type': 'save', 'name': 'a.json', 'mime': 'application/json', 'text': 'x'}));
      expect(utf8.decode((m as SaveFileRequest).bytes), 'x');
    });

    test('knows the failure message', () {
      expect(parseBridgeMessage('{"type":"saveFailed","name":""}'),
          isA<SaveFileFailed>());
    });

    test('knows that a key changed', () {
      expect(parseBridgeMessage('{"type":"keys"}'), isA<KeysChanged>());
      expect(
        (parseBridgeMessage('{"type":"running","version":"v1.27.0"}')
                as RunningVersion)
            .version,
        'v1.27.0',
      );
      expect(parseBridgeMessage('{"type":"running"}'), isNull);
      final changes = RegExp(keyChangePath.replaceAll(r'\/', '/'));
      for (final p in [
        '/api/presets', '/api/presets/3', '/api/box/preset-move', //
        '/api/box/preset-swap', '/api/box/preset-copy',
        '/api/box/save-playing', '/api/queue/save-slot',
      ]) {
        expect(changes.hasMatch(p), isTrue, reason: p);
      }
      for (final p in ['/api/play/3', '/api/box/volume', '/api/box/sync-presets']) {
        expect(changes.hasMatch(p), isFalse, reason: p);
      }
      expect(pageScript(), contains('/$keyChangePath/.test(path)'));
    });

    test('the page script reports a changed key once the speaker took it', () {
      // Node comes with the CI machines; the page itself is plain JavaScript.
      final dir = Directory.systemTemp.createTempSync('str-page-script');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/page.js')
        ..writeAsStringSync('''
const posted = [], asked = [];
const el = {classList: {add() {}}, appendChild() {}};
globalThis.window = globalThis;
globalThis.location = {href: 'http://192.0.2.10:8888/', origin: 'http://192.0.2.10:8888'};
globalThis.document = {documentElement: el, head: el, createElement: () => ({}),
  querySelectorAll: () => [], addEventListener() {}};
globalThis.HTMLAnchorElement = function() {};
HTMLAnchorElement.prototype.click = function() {};
Object.defineProperty(globalThis, 'localStorage', {value: {getItem: () => null}});
globalThis.STRebornApp = {postMessage: (m) => posted.push(JSON.parse(m).type)};
globalThis.fetch = (u) => {
  asked.push(u);
  if (u.endsWith('/5')) return Promise.reject(new Error('gone'));
  const r = {ok: !u.endsWith('/9'), from: u};
  r.clone = () => ({json: async () => u.endsWith('/version') ? {version: 'v1.27.0'} : {current: 'v1.16.0'}});
  return Promise.resolve(r);
};
${pageScript()}
(async () => {
  const out = [];
  for (const [u, method] of [
    ['/api/presets'], ['/api/presets/3', 'PUT'], ['/api/presets/3?a=1', 'delete'],
    ['/api/presets/9', 'PUT'], ['/api/presets/5', 'PUT'], ['/api/play/3', 'POST'],
    ['http://192.0.2.10:8888/api/box/preset-move', 'POST'],
    ['http://192.0.2.11:8888/api/agent/self-update'],
    ['/api/agent/self-update'], ['/api/agent/self-update'],
    ['http://192.0.2.11:8888/api/agent/version'],
    ['/api/agent/version'], ['/api/agent/version'],
  ]) {
    const before = posted.length;
    let answer;
    try { answer = (await fetch(u, method && {method})).from === u; } catch (e) { answer = e.message; }
    await new Promise((r) => setTimeout(r, 0));
    out.push([answer, posted.slice(before).join()]);
  }
  console.log(JSON.stringify({out, asked: asked.length}));
})();
''');
      final ProcessResult r;
      try {
        r = Process.runSync('node', [file.path]);
      } on ProcessException {
        markTestSkipped('no node on this machine');
        return;
      }
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(jsonDecode(r.stdout as String), {
        'out': [
          [true, ''], [true, 'keys'], [true, 'keys'], //
          [true, ''], ['gone', ''], [true, ''], [true, 'keys'],
          // Another speaker's version is not this one's; the same one is
          // told once.
          [true, ''], [true, 'running'], [true, ''],
          [true, ''], [true, 'running'], [true, ''],
        ],
        'asked': 13,
      });
    });

    test('drops anything else', () {
      expect(parseBridgeMessage('not json'), isNull);
      expect(parseBridgeMessage('[]'), isNull);
      expect(parseBridgeMessage('{"type":"other"}'), isNull);
      expect(parseBridgeMessage('{"type":"save","name":"a"}'), isNull);
      expect(parseBridgeMessage('{"type":"save","data":"%%%"}'), isNull);
    });
  });

  group('safeFileName', () {
    test('keeps a normal name', () {
      expect(safeFileName('str-diagnostic-1.json'), 'str-diagnostic-1.json');
    });
    test('strips paths and odd characters', () {
      expect(safeFileName('../../etc/passwd'), 'passwd.bin');
      expect(safeFileName(r'C:\x\Küche diag.json'), 'K_che_diag.json');
      expect(safeFileName('.hidden.json'), 'hidden.json');
    });
    test('names an empty one and adds an extension from the type', () {
      expect(safeFileName('', 'application/json'), 'str-file.json');
      expect(safeFileName('log', 'text/plain'), 'log.txt');
    });
    test('caps the length', () {
      expect(safeFileName('${'a' * 300}.json').length, 100);
    });
  });

  group('donation links', () {
    test('are recognised', () {
      expect(isDonationUrl('https://github.com/sponsors/JRpersonal'), isTrue);
      expect(isDonationUrl('https://ko-fi.com/streborn'), isTrue);
      expect(isDonationUrl('https://paypal.me/someone'), isTrue);
      expect(isDonationUrl('https://www.paypal.com/donate'), isTrue);
    });
    test('leave other links alone', () {
      expect(isDonationUrl('https://github.com/JRpersonal/streborn/issues'), isFalse);
      expect(isDonationUrl('https://st-reborn.de/'), isFalse);
      expect(isDonationUrl('https://notpaypal.me.example/'), isFalse);
    });
    test('never open from the app', () {
      expect(decideNavigation('https://ko-fi.com/streborn'), NavDecision.block);
      expect(decideNavigation('https://github.com/sponsors/JRpersonal'),
          NavDecision.block);
      expect(decideNavigation('https://github.com/JRpersonal/streborn'),
          NavDecision.external);
    });
  });

  group('page Back', () {
    test('reads every form a platform answers in', () {
      for (final yes in <Object>[true, 1, 1.0, '1', '1.0', 'true', '"true"']) {
        expect(parsePageBack(yes), isTrue, reason: '$yes');
      }
      for (final no in <Object?>[false, 0, 0.0, '0', 'false', '', 'null', null, '<null>', 23]) {
        expect(parsePageBack(no), isFalse, reason: '$no');
      }
    });
    test('asks strBack, and copes with a page that has none', () {
      expect(pageBackScript, contains("typeof window.strBack === 'function'"));
      expect(pageBackScript, contains('catch'));
    });
  });

  test('the picked layout comes over the channel, anything else is ignored', () {
    PageLayout? layout(String v) => switch (
        parseBridgeMessage('{"type":"layout","value":$v}')) {
      LayoutPicked(:final layout) => layout,
      _ => null,
    };
    expect(layout('"0"'), PageLayout.classic);
    expect(layout('"1"'), PageLayout.ui2);
    expect(layout('"2"'), isNull);
    expect(layout('null'), isNull);
  });

  test('the page script hides the donation card and posts to the channel', () {
    final js = pageScript();
    expect(js, contains('$pageBridgeChannel.postMessage'));
    expect(js, contains('.sponsors'));
    expect(js, contains('#lblSupport'));
    expect(js, contains('HTMLAnchorElement.prototype.click'));
    expect(js, contains('__strAppInjected'));
  });
}

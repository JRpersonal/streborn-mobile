/// What the app adds to the speaker's phone page inside its web view: a
/// JavaScript channel the page can talk to, and a small script injected after
/// every page load.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'page_layout.dart';

/// Name of the JavaScript channel. The page (or the injected script) calls
/// `STRebornApp.postMessage(json)` with one of the messages [parseBridgeMessage]
/// understands.
const pageBridgeChannel = 'STRebornApp';

/// Moves the volume by [delta] through the page's own stepper, so a group or
/// stereo pair moves together and the page's slider follows. Answers the new
/// level, or -1 when the page has not read the level yet (a step from an
/// unknown level would jump) or is not a phone page.
String volumeStepScript(int delta) => '''
(function(){
  try {
    if (typeof stepVol !== 'function' || typeof volLast !== 'number' || volLast < 0) return -1;
    stepVol($delta);
    var v = parseInt(document.getElementById('vol').value, 10);
    return isNaN(v) ? -1 : v;
  } catch (e) { return -1; }
})()''';

/// The level out of [volumeStepScript]'s answer, or null when there is none.
/// Android answers with the JSON text's value, iOS with a number.
int? parseVolumeLevel(Object? raw) {
  final n = raw is num ? raw : num.tryParse('$raw');
  if (n == null || n < 0 || n > 100) return null;
  return n.round();
}

/// Asks the page to undo its innermost step (close a menu or an editor, one
/// library folder up, back to its Play tab). Answers 1 when it did; 0 when
/// there was none, or on a page from an older agent without `strBack`.
const pageBackScript = '''
(function(){
  try {
    return typeof window.strBack === 'function' && window.strBack() === true ? 1 : 0;
  } catch (e) { return 0; }
})()''';

/// Whether [pageBackScript] answered that the page took the Back. The answer
/// comes as a number, a bool or their text, depending on the platform.
bool parsePageBack(Object? raw) {
  if (raw is bool) return raw;
  if (raw is num) return raw == 1;
  final s = '$raw'.replaceAll('"', '').trim();
  return s == 'true' || num.tryParse(s) == 1;
}

/// Opens the page's own update card: a press on its More tab, which makes the
/// page look for an update, then a scroll to the card. Installs nothing. The
/// tab and the card carry these ids in every release since v1.0.13. Cards
/// above it appear a moment later and push it down, so it scrolls once more
/// unless the user has touched the page by then. Answers 1 when the card is
/// open, 0 on a page that has none (an older STR), -1 when the page is not
/// there.
const openUpdateScript = '''
(function(){
  try {
    var tab = document.getElementById('tabMore');
    if (!tab) return -1;
    var card = document.getElementById('suCard');
    if (!card) return 0;
    var touched = false;
    ['touchstart', 'wheel', 'keydown'].forEach(function(t){
      document.addEventListener(t, function(){ touched = true; }, {once: true, passive: true});
    });
    tab.click();
    function show(){ if (!touched) card.scrollIntoView({block: 'center'}); }
    show();
    setTimeout(show, 800);
    return 1;
  } catch (e) { return -1; }
})()''';

/// [openUpdateScript]'s answer, -1 when there is none.
int parseOpenUpdate(Object? raw) =>
    (raw is num ? raw : num.tryParse('$raw'))?.round() ?? -1;

/// Largest file the page may hand over (the diagnostic file is well below
/// 1 MB; this only keeps a broken page from filling the phone).
const maxBridgeFileBytes = 16 * 1024 * 1024;

/// Hosts of the donation links on the phone page. Neither store allows them
/// inside the app (App Store 3.1.1, Play Payments policy), so the injected
/// CSS hides them and [isDonationUrl] keeps a link that slips through from
/// opening.
const donationHosts = ['github.com/sponsors', 'ko-fi.com', 'paypal.me', 'paypal.com'];

/// True for a link to one of the donation pages.
bool isDonationUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.scheme.startsWith('http')) return false;
  final host = uri.host.toLowerCase();
  final hostAndPath = '$host${uri.path.toLowerCase()}';
  for (final d in donationHosts) {
    if (d.contains('/')) {
      if (hostAndPath == d || hostAndPath.startsWith('$d/') ||
          hostAndPath.startsWith('www.$d')) {
        return true;
      }
    } else if (host == d || host.endsWith('.$d')) {
      return true;
    }
  }
  return false;
}

/// CSS that hides the donation card and links. STR's page puts them in a
/// `.card` holding `#lblSupport` and a `.sponsors` row; newer agents hide it
/// themselves in the app (`html.inapp`), this covers the older ones.
const donationHidingCss =
    '.sponsors,#lblSupport,'
    'a[href*="github.com/sponsors"],a[href*="ko-fi.com"],'
    'a[href*="paypal.me"],a[href*="paypal.com"]{display:none!important}'
    '.card:has(> .sponsors),.card:has(> #lblSupport){display:none!important}';

/// Paths of the agent that change what lies on a key, as a JavaScript pattern:
/// save, rename and empty, move, swap, copy to other speakers, and saving what
/// plays.
const keyChangePath =
    r'^\/api\/(presets(\/\d+)?|box\/(preset-(move|swap|copy)|save-playing)|queue\/save-slot)$';

/// The script run after every page load (`onPageFinished`). Idempotent: a
/// second run on the same document does nothing.
///
///  * Hides the donation card (CSS above, plus a script pass for web views
///    without `:has()`).
///  * Turns file downloads into a message to the app. The phone page saves
///    its diagnostic file by clicking a temporary `<a download href="blob:…">`,
///    which a web view silently ignores. The script catches that click (also
///    a programmatic `a.click()` on a detached link), reads the blob and posts
///    it as `{"type":"save","name":…,"mime":…,"data":<base64>}`; the app then
///    offers to save or share it.
///  * Reports the picked layout as `{"type":"layout","value":"0"|"1"}`, at
///    the load and whenever a tap changed it.
///  * Reports `{"type":"keys"}` once the speaker has taken a change of its
///    keys ([keyChangePath]). It only looks at the page's own requests and
///    sends none.
///  * Reports `{"type":"running","version":"v1.27.0"}` when the speaker tells
///    its page which STR it runs, at the first answer and after an update, so
///    the app's "newer STR" hint goes away by itself. Every page asks that
///    while it loads and every few seconds; its update card asks too.
String pageScript() => '''
(function(){
  if (window.__strAppInjected) return;
  window.__strAppInjected = true;
  try { document.documentElement.classList.add('inapp'); } catch (e) {}
  try {
    var st = document.createElement('style');
    st.id = 'str-app-style';
    st.textContent = ${jsonEncode(donationHidingCss)};
    (document.head || document.documentElement).appendChild(st);
  } catch (e) {}
  try {
    var sp = document.querySelectorAll('.sponsors, #lblSupport');
    for (var i = 0; i < sp.length; i++) {
      var c = sp[i].closest ? sp[i].closest('.card') : null;
      (c || sp[i]).style.display = 'none';
    }
  } catch (e) {}
  function post(m) {
    try { $pageBridgeChannel.postMessage(JSON.stringify(m)); } catch (e) {}
  }
  function save(a) {
    var href = String(a.href || '');
    if (!/^(blob|data):/i.test(href)) return false;
    var name = a.getAttribute('download') || '';
    fetch(href).then(function(r){ return r.blob(); }).then(function(b){
      var fr = new FileReader();
      fr.onload = function(){
        var s = String(fr.result || '');
        post({type: 'save', name: name, mime: b.type || '', data: s.slice(s.indexOf(',') + 1)});
      };
      fr.onerror = function(){ post({type: 'saveFailed', name: name}); };
      fr.readAsDataURL(b);
    }).catch(function(){ post({type: 'saveFailed', name: name}); });
    return true;
  }
  try {
    var click = HTMLAnchorElement.prototype.click;
    HTMLAnchorElement.prototype.click = function(){
      if (this.hasAttribute('download') && save(this)) return;
      return click.apply(this, arguments);
    };
  } catch (e) {}
  document.addEventListener('click', function(e){
    var t = e.target;
    var a = t && t.closest ? t.closest('a[download]') : null;
    if (a && save(a)) { e.preventDefault(); e.stopPropagation(); }
  }, true);
  try {
    var ask = window.fetch, running = '';
    window.fetch = function(u, o){
      var sent = ask.apply(this, arguments);
      try {
        var method = String((o && o.method) || (u && u.method) || 'GET').toUpperCase();
        var url = new URL(String((u && u.url) || u), location.href), path = url.pathname;
        if (method !== 'GET' && /$keyChangePath/.test(path)) {
          sent.then(function(r){ if (r.ok) post({type: 'keys'}); }, function(){});
        }
        if ((path === '/api/agent/version' || path === '/api/agent/self-update') && url.origin === location.origin) {
          sent.then(function(r){ return r.ok ? r.clone().json() : null; }).then(function(s){
            var v = s && (s.current || s.version);
            if (typeof v !== 'string' || !v || v === running) return;
            running = v;
            post({type: 'running', version: v});
          }).catch(function(){});
        }
      } catch (e) {}
      return sent;
    };
  } catch (e) {}
  var layout = null;
  function tellLayout() {
    var v = null;
    try { v = localStorage.getItem('str.ui2Preview'); } catch (e) {}
    if (v === layout || (v !== '0' && v !== '1')) return;
    layout = v;
    post({type: 'layout', value: v});
  }
  tellLayout();
  document.addEventListener('click', function(){ setTimeout(tellLayout, 0); }, true);
})();
''';

/// A message from the page.
sealed class BridgeMessage {
  const BridgeMessage();
}

/// The page wants to save a file: offer it to the user.
class SaveFileRequest extends BridgeMessage {
  const SaveFileRequest(this.name, this.mime, this.bytes);
  final String name;
  final String mime;
  final Uint8List bytes;
}

/// The page tried to save a file and could not read it.
class SaveFileFailed extends BridgeMessage {
  const SaveFileFailed();
}

/// The layout in use on the page, when the user has picked one.
class LayoutPicked extends BridgeMessage {
  const LayoutPicked(this.layout);
  final PageLayout layout;
}

/// A key of the speaker holds something else now.
class KeysChanged extends BridgeMessage {
  const KeysChanged();
}

/// The STR version the speaker runs now, as it told its page.
class RunningVersion extends BridgeMessage {
  const RunningVersion(this.version);
  final String version;
}

/// Parses one channel message. Accepts the file either as base64 (`data`,
/// what the injected script sends) or as plain text (`text`, the simplest
/// thing for the page to send itself). Returns null for anything else.
BridgeMessage? parseBridgeMessage(String raw) {
  if (raw.length > maxBridgeFileBytes * 2) return null;
  Object? m;
  try {
    m = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  if (m is! Map) return null;
  final type = m['type'];
  if (type == 'saveFailed') return const SaveFileFailed();
  if (type == 'keys') return const KeysChanged();
  if (type == 'running') {
    final v = m['version'];
    return v is String && v.isNotEmpty && v.length <= 64
        ? RunningVersion(v)
        : null;
  }
  if (type == 'layout') {
    final layout = PageLayout.of(m['value']);
    return layout == null ? null : LayoutPicked(layout);
  }
  if (type != 'save') return null;
  final mime = m['mime'] is String && (m['mime'] as String).isNotEmpty
      ? m['mime'] as String
      : 'application/octet-stream';
  Uint8List bytes;
  if (m['data'] is String) {
    try {
      bytes = base64Decode(m['data'] as String);
    } on FormatException {
      return null;
    }
  } else if (m['text'] is String) {
    bytes = Uint8List.fromList(utf8.encode(m['text'] as String));
  } else {
    return null;
  }
  if (bytes.length > maxBridgeFileBytes) return null;
  final name = safeFileName(m['name'] is String ? m['name'] as String : '', mime);
  return SaveFileRequest(name, mime, bytes);
}

/// A file name safe on every platform: no path, only letters, digits, dot,
/// dash and underscore, at most 100 characters, and an extension.
String safeFileName(String name, [String mime = '']) {
  var n = name.split(RegExp(r'[/\\]')).last;
  n = n.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  n = n.replaceAll(RegExp(r'^[._]+'), '');
  if (n.length > 100) n = n.substring(n.length - 100);
  if (n.isEmpty) n = 'str-file';
  if (!n.contains('.')) {
    final m = mime.toLowerCase();
    n += m.contains('json')
        ? '.json'
        : (m.startsWith('text/') ? '.txt' : '.bin');
  }
  return n;
}

/// Text to fall back to when sharing fails (copied to the clipboard), or
/// null when the file is not text.
String? textOf(SaveFileRequest r) {
  final m = r.mime.toLowerCase();
  if (!(m.startsWith('text/') || m.contains('json') || m.contains('xml'))) {
    return null;
  }
  try {
    return utf8.decode(r.bytes);
  } on FormatException {
    return null;
  }
}

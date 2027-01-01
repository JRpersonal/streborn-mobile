import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../l10n/app_localizations.dart';
import '../app_version.dart';
import '../discovery/agent_version.dart';
import '../discovery/speaker.dart';
import '../platform/app_review.dart';
import '../platform/device_platform.dart';
import '../platform/home_network.dart';
import 'navigation_policy.dart';
import 'page_bridge.dart';
import 'page_layout.dart';
import 'remote_nav.dart';
import 'wifi_hint.dart';

/// Shares a file from the page (the system share sheet). Returns
/// false when that did not work. [origin] is where an iPad or Mac anchors
/// the share popover.
typedef FileSharer = Future<bool> Function(SaveFileRequest file, Rect? origin);

/// The real [FileSharer]: share_plus (UIActivityViewController on iOS and
/// on a Mac, the Android share sheet). The file goes through the app's
/// temporary directory; nothing else keeps it.
Future<bool> shareWithSystem(SaveFileRequest file, Rect? origin) async {
  final result = await SharePlus.instance.share(ShareParams(
    files: [XFile.fromData(file.bytes, mimeType: file.mime, name: file.name)],
    fileNameOverrides: [file.name],
    sharePositionOrigin: origin,
  ));
  return result.status != ShareResultStatus.unavailable;
}

/// Background of the phone page in its light and dark theme (its
/// `theme-color`). The web view and the strips around it use it, so neither
/// a blank page nor a slow first paint flashes white in dark mode.
const pageBackgroundLight = Color(0xFFF4F4F5);
const pageBackgroundDark = Color(0xFF1A1A1A);

Color pageBackground(Brightness b) =>
    b == Brightness.dark ? pageBackgroundDark : pageBackgroundLight;

/// The page's bar at the bottom (its `--card`). The strip under the page, by
/// the home indicator or the gesture bar, continues it.
const pageBarLight = Color(0xFFFFFFFF);
const pageBarDark = Color(0xFF242424);

Color pageBar(Brightness b) =>
    b == Brightness.dark ? pageBarDark : pageBarLight;

/// Shows the speaker's own phone page (served by the agent at `/`).
///
/// Power rule: the phone page polls its speaker while it is open. A page
/// left running in a backgrounded app would keep the speaker out of deep
/// standby all night, so when the app is hidden the page is replaced by a
/// blank one, and loaded again when the app comes back.
class SpeakerScreen extends StatefulWidget {
  const SpeakerScreen({
    super.key,
    required this.speaker,
    this.onSwitched,
    this.shareFile = shareWithSystem,
    this.platform,
    this.answers,
    this.network,
    this.layouts,
    this.review,
  });

  final Speaker speaker;

  /// Called when the page moved to another speaker through its own speaker
  /// switcher, with that speaker's page address. Returns the speaker (the
  /// list screen remembers it as the last one), or null when unknown.
  final Future<Speaker?> Function(Uri page)? onSwitched;

  final FileSharer shareFile;

  /// Delivers the phone's volume keys, which move the speaker's volume
  /// while this screen is open.
  final DevicePlatform? platform;

  /// Whether the speaker at this page address answers now. While the page
  /// could not be loaded this is asked every few seconds, and the page loads
  /// by itself once the speaker (or the phone's Wi-Fi) is back.
  final Future<bool> Function(Uri page)? answers;

  /// Tells when the phone has left the Wi-Fi, which no page of a speaker
  /// survives.
  final HomeNetwork? network;

  /// Carries the page's layout from speaker to speaker.
  final PageLayoutStore? layouts;

  /// Asks for a store review once, after the app has proven useful.
  final ReviewAsker? review;

  @override
  State<SpeakerScreen> createState() => _SpeakerScreenState();
}

class _SpeakerScreenState extends State<SpeakerScreen> {
  static const _blankHtml = '<!doctype html><title></title>';

  /// Speakers whose "update STR" hint was closed in this run of the app
  /// (key and version), so reopening one does not show it again. A new
  /// version, or the next app start, brings it back.
  static final _outdatedClosed = <String>{};

  late final WebViewController _web;
  late final AppLifecycleListener _life;

  /// The speaker the page shows now; changes when the user switches speaker
  /// on the page itself.
  late Speaker _speaker = widget.speaker;

  /// The page's own title while the switched-to speaker is being looked up.
  String? _pageTitle;

  /// Where to go back to after a blank-out (the page may have followed a
  /// link to another speaker).
  late Uri _resumeUrl = widget.speaker.pageUrl;
  bool _blanked = false;

  /// The speakers shown before this one, oldest first: Back goes through
  /// them. The web view's own history is no use for that, it also holds the
  /// blank pages and reloads from every time the app was in the background.
  final _trail = <Uri>[];

  /// How long Back waits for the page. A page that hangs must not hold the
  /// user on this screen.
  static const _pageBackTimeout = Duration(seconds: 1);
  bool _askingPage = false;

  static const _retryEvery = Duration(seconds: 5);
  Timer? _retryTimer;
  bool _retrying = false;
  bool _loading = true;
  bool _failed = false;
  late bool _offline = widget.network?.missing ?? false;
  late bool _signIn = widget.network?.signIn ?? false;
  bool _routed = false;
  Color? _bg;
  String _switchingTo = '';

  /// The version a page told last, and the address of that page.
  (String, String)? _told;

  /// The user asked for the update card before the page was there.
  bool _updateWanted = false;

  /// The speaker and version ([_outdatedKey]) whose page has no update card.
  String? _noUpdateCard;
  final _bodyKey = GlobalKey();

  /// On a TV the remote's arrows and OK move a frame over the page.
  late final bool _tv = widget.platform?.kind == DeviceKind.tv;
  final _pageFocus = FocusNode(debugLabel: 'page');
  bool _askingRemote = false;

  StreamSubscription<int>? _volumeSub;

  /// The level a volume key has just set, shown for a moment.
  int? _volumeShown;
  Timer? _volumeTimer;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: _onNavigation,
        onPageStarted: (_) {
          if (mounted && !_blanked) {
            setState(() {
              _loading = true;
              _failed = false;
            });
          }
        },
        onPageFinished: (url) => unawaited(_onPageFinished(url)),
        onUrlChange: (c) => _onUrl(c.url),
        onWebResourceError: (e) {
          if ((e.isForMainFrame ?? true) && !_blanked && mounted) {
            setState(() {
              _loading = false;
              _failed = true;
            });
            _retryTimer ??= Timer.periodic(_retryEvery, (_) => _retry());
          }
        },
      ));
    // The app already keeps the page clear of the system bars. Android's web
    // view reports the same bars to the page once more, and the page then
    // leaves an empty strip at the top and above the navigation bar.
    if (_web.platform case final AndroidWebViewController android) {
      unawaited(_quietly(() => android.setInsetsForWebContentToIgnore(const [
            AndroidWebViewInsets.systemBars,
            AndroidWebViewInsets.displayCutout,
          ])));
    }
    unawaited(_start());
    widget.network?.addListener(_onNetwork);
    _routed = widget.network?.routed ?? false;
    if (_offline) unawaited(_askAnyway());
    _volumeSub = widget.platform?.volumeKeys.listen(_onVolumeKey);
    unawaited(widget.platform?.captureVolumeKeys(true));
    _life = AppLifecycleListener(onHide: _pause, onShow: _resume);
  }

  /// Without Wi-Fi the hint covers the page. With Wi-Fi back a page that was
  /// loaded goes on by itself, one that was not loads again, also once the
  /// traffic really goes over it ([HomeNetwork.routed]).
  void _onNetwork() {
    if (!mounted) return;
    final offline = widget.network!.missing;
    final back = _offline && !offline;
    final moved = widget.network!.routed && !_routed;
    _routed = widget.network!.routed;
    if (offline != _offline) {
      setState(() => _offline = offline);
      if (offline) unawaited(_askAnyway());
    }
    // Only a page that did not load mentions it, next to "Try again".
    final signIn = widget.network!.signIn;
    if (signIn != _signIn) setState(() => _signIn = signIn);
    if (offline || _blanked) return;
    if ((back || moved) && (_failed || _loading) || back && _tv) {
      unawaited(_reload());
    }
  }

  /// One question to the speaker, in case the hint is wrong: an answer takes
  /// it away ([HomeNetwork.speakerAnswered]).
  Future<void> _askAnyway() =>
      _quietly(() async => widget.answers?.call(_resumeUrl));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bg = pageBackground(Theme.of(context).brightness);
    if (bg != _bg) {
      _bg = bg;
      unawaited(_quietly(() => _web.setBackgroundColor(bg)));
    }
  }

  /// Marks the user agent as the app's, wires the page's JavaScript dialogs
  /// and the app channel, then loads the page. The marker has to be in place
  /// before the first load: the page reads it once, in its `<head>`, and
  /// hides its browser-only parts (the "Add to Home screen" tip, its logo
  /// tile) from it.
  Future<void> _start() async {
    try {
      final ua = await _web.getUserAgent();
      await _web.setUserAgent(appUserAgent(ua));
    } catch (_) {
      // A platform that cannot report or set the user agent still gets the
      // page, only as a browser would see it.
    }
    await _quietly(() => _web.setOnJavaScriptAlertDialog(_onAlert));
    await _quietly(() => _web.setOnJavaScriptConfirmDialog(_onConfirm));
    await _quietly(() => _web.setOnJavaScriptTextInputDialog(_onPrompt));
    await _quietly(() => _web.addJavaScriptChannel(pageBridgeChannel,
        onMessageReceived: (m) => unawaited(_onBridgeMessage(m.message))));
    await _quietly(() async {
      final layout = await widget.layouts?.load();
      if (layout != null) {
        _resumeUrl = _resumeUrl.replace(fragment: layout.fragment);
      }
    });
    // Hidden meanwhile: _resume loads the page when the app is shown again.
    if (!mounted || _blanked) return;
    await _web.loadRequest(_resumeUrl);
  }

  /// Runs [f], ignoring a platform that does not offer it (tests, an old
  /// web view).
  static Future<void> _quietly(Future<void> Function() f) async {
    try {
      await f();
    } catch (_) {}
  }

  @override
  void dispose() {
    widget.review?.pageGone();
    widget.network?.removeListener(_onNetwork);
    unawaited(widget.platform?.captureVolumeKeys(false));
    unawaited(_volumeSub?.cancel());
    _volumeTimer?.cancel();
    _retryTimer?.cancel();
    _pageFocus.dispose();
    _life.dispose();
    super.dispose();
  }

  FutureOr<NavigationDecision> _onNavigation(NavigationRequest req) {
    switch (decideNavigation(req.url, isMainFrame: req.isMainFrame)) {
      case NavDecision.inApp:
        return NavigationDecision.navigate;
      case NavDecision.external:
        unawaited(launchUrl(Uri.parse(req.url),
            mode: LaunchMode.externalApplication));
        return NavigationDecision.prevent;
      case NavDecision.block:
        return NavigationDecision.prevent;
    }
  }

  /// After every load: the app's script (donation card, file downloads),
  /// and on another speaker's page its title until that speaker is known.
  Future<void> _onPageFinished(String url) async {
    if (!mounted) return;
    setState(() => _loading = false);
    _onUrl(url);
    final uri = Uri.tryParse(url);
    if (_blanked || uri == null || !uri.scheme.startsWith('http')) return;
    if (!_failed) widget.review?.pageShown();
    await _quietly(() => _web.runJavaScript(pageScript()));
    if (_updateWanted && !_failed) unawaited(_openUpdate());
    if (_tv && _pageFocus.hasFocus) {
      await _quietly(() => _web.runJavaScript(remoteEnterScript));
    }
    if (_onOtherSpeaker(uri)) {
      String? t;
      try {
        t = (await _web.getTitle())?.trim();
      } catch (_) {}
      if (mounted && t != null && t.isNotEmpty && t != 'ST Reborn') {
        setState(() => _pageTitle = t);
      }
    }
  }

  /// The hint is for a speaker that answered `/api/agent/version` (every
  /// speaker the list opens did, in this discovery run) with a version below
  /// [minAgentVersion] or one that cannot be read.
  AgentUpdate get _update {
    if (!_speaker.verified || _outdatedClosed.contains(_outdatedKey)) {
      return AgentUpdate.none;
    }
    final u = agentUpdate(_speaker.version);
    // The page has shown that it cannot update the speaker.
    return u != AgentUpdate.none && _noUpdateCard == _outdatedKey
        ? AgentUpdate.byComputer
        : u;
  }

  String get _outdatedKey => '${_speaker.key}@${_speaker.version}';

  void _closeOutdated() => setState(() => _outdatedClosed.add(_outdatedKey));

  /// Opens the update card on the speaker's page. A page that is still loading
  /// opens it once it is there, one that did not load is loaded first.
  Future<void> _openUpdate() async {
    _updateWanted = false;
    if (_loading || _failed || _blanked) {
      _updateWanted = true;
      if (_failed && !_loading) await _reload();
      return;
    }
    // On a TV the remote goes on with the page.
    if (_tv) _pageFocus.requestFocus();
    var opened = -1;
    try {
      opened = parseOpenUpdate(await _web
          .runJavaScriptReturningResult(openUpdateScript)
          .timeout(_pageBackTimeout));
    } catch (_) {}
    if (opened == 0 && mounted) setState(() => _noUpdateCard = _outdatedKey);
  }

  bool _onOtherSpeaker(Uri uri) =>
      uri.host != _speaker.host || uri.port != _speaker.port;

  /// Follows the page's address: keeps the address to resume at, and
  /// notices a switch to another speaker.
  void _onUrl(String? url) {
    if (url == null || _blanked) return;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !uri.scheme.startsWith('http') ||
        decideNavigation(url) != NavDecision.inApp) {
      return;
    }
    // [_back] has already set the address it goes to, so it adds nothing.
    if (uri.host != _resumeUrl.host || uri.port != _resumeUrl.port) {
      _trail.add(_resumeUrl);
    }
    _resumeUrl = uri;
    if (_onOtherSpeaker(uri)) unawaited(_switchedTo(uri));
  }

  Future<void> _switchedTo(Uri uri) async {
    final key = '${uri.host}:${uri.port}';
    if (_switchingTo == key) return;
    _switchingTo = key;
    Speaker? s;
    try {
      s = await widget.onSwitched?.call(uri);
    } catch (_) {
      s = null;
    }
    if (!mounted || _switchingTo != key) return;
    _switchingTo = '';
    final next =
        s ?? Speaker(host: uri.host, port: uri.port, name: _pageTitle ?? '');
    if (_told case (final at, final version) when at == uri.authority) {
      next.version = version;
    }
    setState(() {
      _updateWanted = false;
      _speaker = next;
      _pageTitle = null;
    });
  }

  // ---- JavaScript dialogs -------------------------------------------------
  // Without handlers a web view answers confirm() with false and drops
  // alert(), so restart, self-update, fleet update and Deezer disconnect on
  // the page did nothing in the app.

  Future<void> _onAlert(JavaScriptAlertDialogRequest r) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(r.message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(MaterialLocalizations.of(ctx).okButtonLabel),
          ),
        ],
      ),
    );
  }

  Future<bool> _onConfirm(JavaScriptConfirmDialogRequest r) async {
    if (!mounted) return false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final ml = MaterialLocalizations.of(ctx);
        return AlertDialog(
          content: Text(r.message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(ml.cancelButtonLabel),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(ml.okButtonLabel),
            ),
          ],
        );
      },
    );
    return ok ?? false;
  }

  /// prompt(): the platform interface has no "cancelled", so cancel answers
  /// with an empty string.
  Future<String> _onPrompt(JavaScriptTextInputDialogRequest r) async {
    if (!mounted) return '';
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) =>
          _PromptDialog(message: r.message, initial: r.defaultText ?? ''),
    );
    return text ?? '';
  }

  // ---- files from the page ----------------------------------------------

  Future<void> _onBridgeMessage(String raw) async {
    final msg = parseBridgeMessage(raw);
    if (msg == null || !mounted) return;
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    switch (msg) {
      case LayoutPicked(:final layout):
        await _quietly(() async => widget.layouts?.save(layout));
      case RunningVersion(:final version):
        // The page tells it once, maybe before [_switchedTo] knows the speaker.
        _told = (_resumeUrl.authority, version);
        if (_speaker.version != version && !_onOtherSpeaker(_resumeUrl)) {
          // The same object the speaker list holds.
          setState(() => _speaker.version = version);
        }
      case KeysChanged():
        await widget.platform?.keysChanged();
      case SaveFileFailed():
        messenger.showSnackBar(SnackBar(content: Text(l.fileSaveFailed)));
      case SaveFileRequest():
        if (await _saveHere(msg, l, messenger) || !mounted) return;
        var ok = false;
        try {
          ok = await widget.shareFile(msg, _shareOrigin());
        } catch (_) {
          ok = false;
        }
        if (ok || !mounted) return;
        // No share sheet: a text file (the diagnostic is JSON) still reaches
        // the user through the clipboard.
        final text = textOf(msg);
        if (text != null) {
          await Clipboard.setData(ClipboardData(text: text));
          messenger.showSnackBar(SnackBar(content: Text(l.fileCopied)));
        } else {
          messenger.showSnackBar(SnackBar(content: Text(l.fileSaveFailed)));
        }
    }
  }

  /// Asks whether to save the file on this device or to share it. Android's
  /// share sheet cannot save a file, so somebody who wants to attach it in the
  /// browser had no way to get at it (streborn#2962); Apple's can. False when
  /// it is to be shared.
  Future<bool> _saveHere(SaveFileRequest file, AppLocalizations l,
      ScaffoldMessengerState messenger) async {
    final platform = widget.platform;
    if (platform == null || platform.kind.isApple) return false;
    for (;;) {
      if (!mounted) return true;
      final save = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (ctx) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                  child: Text(file.name, textDirection: TextDirection.ltr,
                      style: Theme.of(ctx).textTheme.bodySmall),
                ),
                ListTile(
                  autofocus: platform.kind == DeviceKind.tv,
                  leading: const Icon(Icons.save_alt),
                  title: Text(l.fileSaveHere(platform.kind.name)),
                  onTap: () => Navigator.pop(ctx, true),
                ),
                ListTile(
                  leading: const Icon(Icons.share_outlined),
                  title: Text(l.fileShare),
                  onTap: () => Navigator.pop(ctx, false),
                ),
              ],
            ),
          ),
        ),
      );
      if (save == null) return true; // closed: neither of the two
      if (!save) return false;
      switch (await platform.saveFile(file.name, file.mime, file.bytes)) {
        case SaveOutcome.saved:
          messenger.showSnackBar(SnackBar(content: Text(l.fileSaved)));
          return true;
        case SaveOutcome.failed:
          messenger.showSnackBar(SnackBar(content: Text(l.fileSaveFailed)));
          return true;
        case SaveOutcome.unavailable:
          return false;
        case SaveOutcome.cancelled:
          // Back to the question: making the file again takes the speaker long.
      }
    }
  }

  /// The upper half of the web view's area, for the share popover on iPad
  /// and Mac (they need an anchor; phones ignore it).
  Rect? _shareOrigin() {
    final box = _bodyKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) return null;
    final o = box.localToGlobal(Offset.zero);
    return Rect.fromLTWH(o.dx, o.dy, box.size.width, box.size.height / 2);
  }

  // ---- volume keys --------------------------------------------------------

  Future<void> _onVolumeKey(int delta) async {
    if (_blanked || _failed || !mounted) return;
    int? level;
    try {
      level = parseVolumeLevel(
          await _web.runJavaScriptReturningResult(volumeStepScript(delta)));
    } catch (_) {}
    if (level == null || !mounted) return;
    setState(() => _volumeShown = level);
    _volumeTimer?.cancel();
    _volumeTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _volumeShown = null);
    });
  }

  // ---- TV remote ----------------------------------------------------------

  static final _remoteKeys = {
    LogicalKeyboardKey.arrowUp: RemoteKey.up,
    LogicalKeyboardKey.arrowDown: RemoteKey.down,
    LogicalKeyboardKey.arrowLeft: RemoteKey.left,
    LogicalKeyboardKey.arrowRight: RemoteKey.right,
    LogicalKeyboardKey.select: RemoteKey.ok,
    LogicalKeyboardKey.enter: RemoteKey.ok,
    LogicalKeyboardKey.numpadEnter: RemoteKey.ok,
    LogicalKeyboardKey.gameButtonA: RemoteKey.ok,
    LogicalKeyboardKey.mediaPlayPause: RemoteKey.playPause,
    LogicalKeyboardKey.mediaPlay: RemoteKey.playPause,
    LogicalKeyboardKey.mediaPause: RemoteKey.playPause,
    LogicalKeyboardKey.mediaStop: RemoteKey.stop,
    LogicalKeyboardKey.mediaTrackNext: RemoteKey.next,
    LogicalKeyboardKey.mediaFastForward: RemoteKey.next,
    LogicalKeyboardKey.mediaTrackPrevious: RemoteKey.previous,
    LogicalKeyboardKey.mediaRewind: RemoteKey.previous,
  };

  KeyEventResult _onRemoteKey(FocusNode _, KeyEvent e) {
    final key = _remoteKeys[e.logicalKey];
    if (key == null || _failed || _offline) return KeyEventResult.ignored;
    // A held arrow repeats, a held OK does not press again.
    if (e is KeyDownEvent ||
        (e is KeyRepeatEvent && key.index < RemoteKey.ok.index)) {
      unawaited(_remote(key));
    }
    return KeyEventResult.handled;
  }

  Future<void> _remote(RemoteKey key) async {
    // One key at a time: a slow page drops repeats instead of piling them up.
    if (_askingRemote || _blanked || _loading) return;
    _askingRemote = true;
    RemoteAnswer a;
    try {
      a = parseRemoteAnswer(await _web
          .runJavaScriptReturningResult(remoteKeyScript(key))
          .timeout(_pageBackTimeout));
    } catch (_) {
      a = const RemoteDone();
    } finally {
      _askingRemote = false;
    }
    if (!mounted) return;
    switch (a) {
      case RemoteDone():
        break;
      case RemoteEdge():
        if (_pageFocus.hasFocus) {
          _pageFocus.focusInDirection(TraversalDirection.up);
        }
      case RemoteText(:final label, :final value):
        final text = await showDialog<String>(
          context: context,
          builder: (_) => _PromptDialog(message: label, initial: value),
        );
        if (text != null) {
          await _quietly(() => _web.runJavaScript(remoteTextScript(text)));
        }
      case RemoteChoice(:final label, :final options, :final selected):
        final i = await showDialog<int>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: label.isEmpty ? null : Text(label),
            children: [
              for (final (i, o) in options.indexed)
                ListTile(
                  autofocus: i == (selected < 0 ? 0 : selected),
                  selected: i == selected,
                  title: Text(o),
                  onTap: () => Navigator.of(ctx).pop(i),
                ),
            ],
          ),
        );
        if (i != null) {
          await _quietly(() => _web.runJavaScript(remoteChoiceScript(i)));
        }
    }
  }

  /// The page itself. On a TV the app keeps the keys: the web view never gets
  /// the focus, the node around it does.
  Widget _page() {
    final web = WebViewWidget(controller: _web);
    if (!_tv) return web;
    return Focus(
      focusNode: _pageFocus,
      autofocus: true,
      onKeyEvent: _onRemoteKey,
      onFocusChange: (on) => unawaited(_quietly(() =>
          _web.runJavaScript(on ? remoteEnterScript : remoteLeaveScript))),
      child: ExcludeFocus(child: web),
    );
  }

  Widget _hint() => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: WifiHint.page(platform: widget.platform!),
        ),
      );

  // ---- lifecycle -----------------------------------------------------------

  Future<void> _pause() async {
    if (_blanked) return;
    _blanked = true;
    widget.review?.pageGone();
    _stopRetrying();
    unawaited(widget.platform?.captureVolumeKeys(false));
    try {
      final cur = await _web.currentUrl();
      final uri = cur == null ? null : Uri.tryParse(cur);
      if (uri != null &&
          decideNavigation(cur!) == NavDecision.inApp &&
          uri.scheme.startsWith('http')) {
        _resumeUrl = uri;
      }
    } catch (_) {}
    if (!_blanked) return; // shown again while we asked for the URL
    // Unloading the page stops its scripts, timers and requests for good,
    // on both platforms, which a mere pause does not guarantee.
    try {
      await _web.runJavaScript("location.replace('about:blank')");
    } catch (_) {
      await _quietly(() => _web.loadHtmlString(_blankHtml));
    }
  }

  Future<void> _resume() async {
    if (!_blanked) return;
    _blanked = false;
    unawaited(widget.platform?.captureVolumeKeys(true));
    await _web.loadRequest(_resumeUrl);
  }

  Future<void> _reload() async {
    _stopRetrying();
    setState(() {
      _failed = false;
      _loading = true;
    });
    await _web.loadRequest(_resumeUrl);
  }

  void _stopRetrying() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  Future<void> _retry() async {
    final answers = widget.answers;
    if (answers == null || _retrying) return;
    _retrying = true;
    final page = _resumeUrl;
    var ok = false;
    try {
      ok = await answers(page);
    } catch (_) {
    } finally {
      _retrying = false;
    }
    if (ok && mounted && _failed && !_blanked && page == _resumeUrl) {
      await _reload();
    }
  }

  /// The system Back: the page undoes its innermost step first. With none
  /// left it goes to the speaker shown before, then to the speaker list.
  Future<void> _back() async {
    if (_askingPage) return;
    if (!_blanked && !_failed && !_offline) {
      _askingPage = true;
      var handled = false;
      try {
        handled = parsePageBack(await _web
            .runJavaScriptReturningResult(pageBackScript)
            .timeout(_pageBackTimeout));
      } catch (_) {
        // No answer: leave as before.
      } finally {
        _askingPage = false;
      }
      // Meanwhile the arrow may have left this screen, or a dialog opened.
      if (handled || !mounted || ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
    }
    if (_trail.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    _resumeUrl = _trail.removeLast();
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        backgroundColor: pageBackground(Theme.of(context).brightness),
        // A TV has little height: the page's own header names the speaker and
        // switches it, and the remote has a Back key.
        appBar: _tv ? null : AppBar(
          toolbarHeight: 48,
          leading: IconButton(
            tooltip: l.switchSpeaker,
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: Text(_pageTitle ?? _speaker.displayName),
          actions: [
            IconButton(
              tooltip: l.reload,
              icon: const Icon(Icons.refresh),
              onPressed: _reload,
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(2),
            child: _loading && !_offline
                ? const LinearProgressIndicator(minHeight: 2)
                : const SizedBox(height: 2),
          ),
        ),
        // The app bar covers the top inset; this keeps the page clear of the
        // gesture bar, the home indicator and side cut-outs (Android 15+
        // draws edge to edge at target 35 and up).
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (!_failed && !_offline)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: MediaQuery.paddingOf(context).bottom,
                child: ColoredBox(
                  key: const ValueKey('bar-strip'),
                  color: pageBar(Theme.of(context).brightness),
                ),
              ),
            SafeArea(
              key: _bodyKey,
              top: _tv,
              child: Column(
                children: [
                  if (_tv && _loading && !_offline) const LinearProgressIndicator(minHeight: 2),
                  if (_update case final u when u != AgentUpdate.none)
                    _OutdatedBanner(
                      update: u,
                      onOpen: _offline ? null : _openUpdate,
                      onClose: _tv ? null : _closeOutdated,
                    ),
                  Expanded(
                    // A remote reaches the hint's button only without the page.
                    child: _failed || (_tv && _offline)
                        ? (_offline
                            ? _hint()
                            : _LoadFailed(
                                signIn: _signIn ? widget.platform : null,
                                onRetry: _reload,
                                onSwitch: () => Navigator.of(context).pop(),
                              ))
                        : Stack(
                            children: [
                              _page(),
                              if (_offline)
                                Positioned.fill(
                                  child: ColoredBox(
                                    color: pageBackground(
                                        Theme.of(context).brightness),
                                    child: _hint(),
                                  ),
                                ),
                              if (_volumeShown case final v?)
                                _VolumeLevel(level: v),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The speaker's volume after a press of the phone's volume keys: the
/// page's slider may be scrolled out of sight.
class _VolumeLevel extends StatelessWidget {
  const _VolumeLevel({required this.level});

  final int level;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: Align(
        alignment: Alignment.topCenter,
        child: Card(
          key: const ValueKey('volume-level'),
          margin: const EdgeInsets.all(12),
          color: scheme.inverseSurface,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(level == 0 ? Icons.volume_off : Icons.volume_up,
                    color: scheme.onInverseSurface),
                const SizedBox(width: 12),
                SizedBox(
                  width: 140,
                  child: LinearProgressIndicator(value: level / 100),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 32,
                  child: Text('$level',
                      textAlign: TextAlign.end,
                      style: TextStyle(color: scheme.onInverseSurface)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PromptDialog extends StatefulWidget {
  const _PromptDialog({required this.message, required this.initial});

  final String message;
  final String initial;

  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ml = MaterialLocalizations.of(context);
    return AlertDialog(
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.message),
          TextField(
            controller: _text,
            autofocus: true,
            onSubmitted: (v) => Navigator.of(context).pop(v),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(ml.cancelButtonLabel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_text.text),
          child: Text(ml.okButtonLabel),
        ),
      ],
    );
  }
}

/// "There is a newer STR for this speaker": a strip above the page, never in
/// its way. Closing it hides it for this speaker until the app starts again.
class _OutdatedBanner extends StatelessWidget {
  const _OutdatedBanner(
      {required this.update, required this.onOpen, required this.onClose});

  final AgentUpdate update;

  /// Opens the update card on the page; null while that cannot work.
  final VoidCallback? onOpen;

  /// Null on a TV, where Up from the page leads to the one other button.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Material(
      key: const ValueKey('agent-outdated'),
      color: scheme.secondaryContainer,
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 4, 8),
          child: Row(
            children: [
              Icon(Icons.system_update, color: scheme.onSecondaryContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      switch (update) {
                        AgentUpdate.byComputer => l.agentUpdateByComputer,
                        AgentUpdate.unknown => l.agentUpdateUnknown,
                        _ => l.agentUpdateHere,
                      },
                      style: TextStyle(color: scheme.onSecondaryContainer),
                    ),
                    if (update != AgentUpdate.byComputer)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(top: 4),
                        child: FilledButton(
                          onPressed: onOpen,
                          child: Text(l.agentUpdateOpen),
                        ),
                      ),
                  ],
                ),
              ),
              if (onClose != null) IconButton(
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                icon: const Icon(Icons.close),
                color: scheme.onSecondaryContainer,
                onPressed: onClose,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LoadFailed extends StatelessWidget {
  const _LoadFailed(
      {required this.onRetry, required this.onSwitch, this.signIn});

  /// Set when the Wi-Fi waits for a sign-in, the likely reason.
  final DevicePlatform? signIn;

  final VoidCallback onRetry;
  final VoidCallback onSwitch;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (signIn case final platform?)
              WifiHint.card(platform: platform, signIn: true)
            else
              Icon(Icons.wifi_off,
                  size: 48, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 16),
            Text(l.pageLoadFailed, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: onRetry, child: Text(l.tryAgain)),
            TextButton(onPressed: onSwitch, child: Text(l.switchSpeaker)),
          ],
        ),
      ),
    );
  }
}

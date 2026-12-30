import 'dart:async';
import 'dart:io' show Platform;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/app_localizations.dart';
import '../discovery/discovery_controller.dart';
import '../discovery/speaker.dart';
import '../discovery/stock.dart';
import '../platform/app_review.dart';
import '../platform/device_platform.dart';
import 'about_screen.dart';
import 'add_speaker_dialog.dart';
import 'page_layout.dart';
import 'readable_width.dart';
import 'speaker_screen.dart';
import 'wifi_hint.dart';

/// The native speaker list: what discovery found, merged, with refresh,
/// manual add and About.
///
/// Discovery runs only while this screen is on top AND the app is in the
/// foreground. Opening a speaker or sending the app to the background stops
/// it; coming back starts one fresh run.
class SpeakerListScreen extends StatefulWidget {
  const SpeakerListScreen(
      {super.key,
      required this.controller,
      this.reviews = const SystemStoreReviews()});

  final DiscoveryController controller;
  final StoreReviews reviews;

  @override
  State<SpeakerListScreen> createState() => _SpeakerListScreenState();
}

class _SpeakerListScreenState extends State<SpeakerListScreen> {
  /// How long after start a speaker may still open by itself: the only one
  /// there is, or the one tapped while Wi-Fi was off. Past that the user is
  /// looking at the list and a page popping up would be a surprise.
  static const _autoOpenWindow = Duration(seconds: 8);

  /// How long the only known speaker waits, once it has answered, for a second
  /// one to show up. Opening ends the search, so a new speaker the first one
  /// knows about would otherwise never get onto the list.
  static const _secondSpeakerGrace = Duration(milliseconds: 500);

  /// The same while a speaker known by name is still being asked: long enough
  /// for one that takes all of [Prober.verifyTimeout].
  static const _pendingSpeakerGrace = Duration(milliseconds: 2000);

  late final AppLifecycleListener _life;
  bool _onSpeaker = false;
  bool _userActed = false;

  /// A speaker was opened in an earlier session. Before that the list comes
  /// first, whatever is on it.
  bool _openedBefore = false;

  /// Tapped while Wi-Fi was off: opens once it answers.
  Speaker? _tapped;
  Timer? _autoOpenTimer;
  Timer? _graceTimer;
  bool _wasOffline = false;

  /// Wi-Fi is back, but the traffic does not go over it yet.
  bool _waitForRoute = false;

  DiscoveryController get _c => widget.controller;

  /// A TV has no review dialog.
  late final ReviewAsker? _review = _c.platform.kind == DeviceKind.tv
      ? null
      : ReviewAsker(widget.reviews);

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(
      onHide: () {
        _endGrace();
        if (!_onSpeaker) unawaited(_c.stop());
      },
      onShow: () {
        if (!_onSpeaker && mounted) unawaited(_c.start());
      },
      // Also after a look at the quick settings, which hide nothing.
      onResume: () => unawaited(_c.network.check()),
    );
    _c.network.addListener(_onNetwork);
    unawaited(_c.network.check());
    unawaited(_boot());
  }

  Future<void> _boot() async {
    Speaker? last;
    try {
      last = await _c.loadLastChosen();
    } catch (_) {}
    if (!mounted) return;
    if (last != null) {
      _openedBefore = true;
      // Make sure it is on the list (and so re-verified) even if the
      // remembered list lost it.
      _c.registry.addRemembered([last]);
      _startAutoOpen();
    }
    await _c.start();
  }

  void _startAutoOpen() {
    _endAutoOpen();
    _c.registry.addListener(_checkAutoOpen);
    _autoOpenTimer = Timer(_autoOpenWindow, _endAutoOpen);
  }

  /// Wi-Fi is back: carry on where the hint stood in the way, with the
  /// speaker tapped meanwhile or the only one.
  void _onNetwork() {
    final offline = _c.network.missing;
    if (_wasOffline && !offline && mounted) {
      ScaffoldMessenger.of(context).clearSnackBars();
      _carryOn();
      _waitForRoute = !_c.network.routed;
    } else if (offline) {
      _waitForRoute = false;
    } else if (_waitForRoute && _c.network.routed) {
      _waitForRoute = false;
      _carryOn();
    }
    _wasOffline = offline;
  }

  void _carryOn() {
    if ((_tapped != null || _openedBefore) &&
        !_userActed &&
        !_onSpeaker &&
        mounted) {
      _startAutoOpen();
    }
  }

  void _checkAutoOpen() {
    if (_userActed || _onSpeaker || !mounted) return;
    final tapped = _tapped;
    if (tapped != null) {
      final s = _c.registry.find(tapped);
      if (s != null && s.verified) unawaited(_open(s));
      return;
    }
    if (_onlySpeaker == null) {
      _endGrace();
    } else {
      const step = Duration(milliseconds: 100);
      _graceTimer ??= Timer.periodic(step, (t) {
        final waited = step * t.tick;
        if (waited < _secondSpeakerGrace ||
            (_c.awaitingSpeakers && waited < _pendingSpeakerGrace)) {
          return;
        }
        _endGrace();
        final s = _onlySpeaker;
        if (s != null && !_userActed && !_onSpeaker && mounted) {
          unawaited(_open(s));
        }
      });
    }
  }

  /// The speaker that opens without a tap: the only one of this home, known
  /// from an earlier session and answering now. With more than one the app
  /// stays in the list.
  Speaker? get _onlySpeaker {
    final s = _c.registry.onlySpeaker;
    return s != null &&
            s.verified &&
            s.sources.contains(DiscoverySource.lastKnown)
        ? s
        : null;
  }

  void _endGrace() {
    _graceTimer?.cancel();
    _graceTimer = null;
  }

  void _endAutoOpen() {
    _endGrace();
    _autoOpenTimer?.cancel();
    _autoOpenTimer = null;
    _c.registry.removeListener(_checkAutoOpen);
  }

  @override
  void dispose() {
    _endAutoOpen();
    _c.network.removeListener(_onNetwork);
    _life.dispose();
    super.dispose();
  }

  Future<void> _open(Speaker s) async {
    // The search takes a moment to stop. A second tap meanwhile, or a tap
    // while a speaker opens by itself, must not put a second page on top.
    if (_onSpeaker) return;
    _userActed = true;
    _tapped = null;
    _endAutoOpen();
    _onSpeaker = true;
    await _c.stop();
    unawaited(_c.rememberChosen(s));
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SpeakerScreen(
          speaker: s,
          onSwitched: _switchedTo,
          platform: _c.platform,
          answers: (page) => _c.answers(page.host, page.port),
          network: _c.network,
          layouts: const PageLayoutStore(),
          review: _review),
    ));
    _onSpeaker = false;
    if (mounted) unawaited(_c.start());
  }

  /// The user moved to another speaker on the phone page itself: that one
  /// is now the last chosen.
  Future<Speaker?> _switchedTo(Uri page) async {
    final s = await _c.speakerAt(page.host, page.port);
    if (s != null) unawaited(_c.rememberChosen(s));
    return s;
  }

  Future<void> _tap(Speaker s) async {
    _userActed = true;
    if (s.verified) {
      await _open(s);
      return;
    }
    if (_c.network.missing) {
      await _tapOffline(s);
      return;
    }
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(content: Text(l.checking(s.displayName))));
    final v = await _c.verifyOne(s);
    if (!mounted) return;
    messenger.hideCurrentSnackBar();
    if (v != null) {
      await _open(v);
    } else {
      messenger.showSnackBar(
          SnackBar(
              content: Text(_c.signInNeeded
                  ? l.signInTitle
                  : l.speakerNotAnswering(s.displayName))));
    }
  }

  /// A tap while the Wi-Fi hint is up says so again right away. The speaker is
  /// still asked, in case the hint is wrong, and opens once Wi-Fi is back.
  Future<void> _tapOffline(Speaker s) async {
    _userActed = false;
    _tapped = s;
    final l = AppLocalizations.of(context);
    final kind = _c.platform.kind;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(l.noWifiTitle(deviceArg(kind))),
        action: canOpenWifiSettings(kind)
            ? SnackBarAction(
                label: wifiSettingsLabel(l, kind),
                onPressed: () => unawaited(_c.platform.openWifiSettings()))
            : null,
      ));
    final v = await _c.verifyOne(s);
    // Another one may have been tapped meanwhile.
    if (v != null &&
        mounted &&
        !_userActed &&
        !_onSpeaker &&
        _tapped?.sameSpeaker(s) == true) {
      await _open(v);
    }
  }

  Future<void> _refresh() {
    _userActed = true;
    unawaited(_c.network.check());
    return _c.refresh();
  }

  Future<void> _add() async {
    _userActed = true;
    final added = await showDialog<Speaker>(
      context: context,
      builder: (_) => AddSpeakerDialog(controller: _c),
    );
    if (added != null && mounted) await _open(added);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_c, _c.registry]),
      builder: (context, _) {
        final speakers = _c.registry.entries;
        final offline = _c.network.missing;
        return Scaffold(
          appBar: AppBar(
            title: Text(l.speakersTitle),
            actions: [
              IconButton(
                tooltip: l.refresh,
                icon: const Icon(Icons.refresh),
                onPressed: _c.scanning ? null : _refresh,
              ),
              IconButton(
                tooltip: l.about,
                icon: const Icon(Icons.info_outline),
                onPressed: () {
                  _userActed = true;
                  Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => AboutScreen(
                          reviews: _c.platform.kind == DeviceKind.tv
                              ? null
                              : widget.reviews,
                          showSiri: AboutScreen.siriKnowsSpeakers(_c.platform.kind,
                              Platform.operatingSystemVersion))));
                },
              ),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(4),
              child: _c.busy && !offline
                  ? const LinearProgressIndicator(minHeight: 4)
                  : const SizedBox(height: 4),
            ),
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _add,
            icon: const Icon(Icons.add),
            label: Text(l.addSpeaker),
          ),
          body: RefreshIndicator(
            onRefresh: _refresh,
            child: speakers.isEmpty
                ? (_c.showFirstRunGuide
                    ? _FirstRunGuide(controller: _c, onSearchAgain: _refresh)
                    : _EmptyState(controller: _c))
                : ListView(
                    padding: readable(context, const EdgeInsets.only(bottom: 96)),
                    children: [
                      if (offline)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                          child: WifiHint.card(platform: _c.platform),
                        )
                      else if (_c.signInNeeded)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                          child: WifiHint.card(
                              platform: _c.platform, signIn: true),
                        )
                      else if (_c.localNetworkDenied)
                        _LocalNetworkDenied(controller: _c),
                      if (_c.scanning && !offline) _StatusLine(text: l.scanning),
                      for (final (i, s) in speakers.indexed)
                        _SpeakerTile(
                          speaker: s,
                          partner: _c.registry.partnerOf(s),
                          // A remote needs a place to start.
                          autofocus:
                              i == 0 &&
                              !offline &&
                              _c.platform.kind == DeviceKind.tv,
                          onTap: () => _tap(s),
                        ),
                      // Only once nobody is being asked any more: a speaker
                      // with STR may answer as its firmware first.
                      if (!_c.busy && _c.stockSpeakers.isNotEmpty)
                        _StockLine(controller: _c),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

class _SpeakerTile extends StatelessWidget {
  const _SpeakerTile(
      {required this.speaker,
      required this.onTap,
      this.partner,
      this.autofocus = false});

  final Speaker speaker;

  /// The other half of a stereo pair: the tile then stands for both.
  final Speaker? partner;
  final bool autofocus;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = speaker;
    final p = partner;
    final pairName = (s.pair ?? p?.pair)?.name ?? '';
    final title = p == null
        ? s.displayName
        : pairName.isNotEmpty
            ? pairName
            : '${s.displayName} + ${p.displayName}';
    final lines = <String>[
      if (p != null) l.stereoPair(s.displayName, p.displayName),
      [if (s.model.isNotEmpty) s.model, s.address].join(' · '),
      if (!s.verified)
        s.lastSeen == null
            ? l.notAnswering
            : l.lastSeen(DateFormat.yMMMd(Localizations.localeOf(context).toString())
                .add_Hm()
                .format(s.lastSeen!.toLocal())),
    ];
    final dim = !s.verified;
    return Opacity(
      opacity: dim ? 0.6 : 1,
      child: ListTile(
        autofocus: autofocus,
        leading: Icon(Icons.speaker, color: dim ? null : theme.colorScheme.primary),
        title: Text(title),
        subtitle: Text(lines.join('\n')),
        isThreeLine: lines.length > 1,
        trailing: Icon(dim ? Icons.history : Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text(text, style: Theme.of(context).textTheme.bodySmall),
      );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.controller});
  final DiscoveryController controller;

  @override
  Widget build(BuildContext context) {
    final offline = controller.network.missing;
    if (offline || controller.signInNeeded) {
      return ListView(
        padding: readable(context, const EdgeInsets.fromLTRB(24, 64, 24, 96)),
        children: [
          WifiHint.page(platform: controller.platform, signIn: !offline),
        ],
      );
    }
    final l = AppLocalizations.of(context);
    final t = Theme.of(context).textTheme;
    final device = deviceArg(controller.platform.kind);
    final String status;
    if (controller.noLanAddress) {
      status = l.noLanAddress(device);
    } else if (controller.scanning) {
      status = l.scanning;
    } else {
      status = '${l.emptyHint(device)}\n\n${l.guestNetworkHint}';
    }
    // A ListView, not a Column, so pull to refresh works on an empty list.
    return ListView(
      padding: readable(context, const EdgeInsets.fromLTRB(24, 64, 24, 96)),
      children: [
        Icon(Icons.speaker_group_outlined,
            size: 64, color: Theme.of(context).colorScheme.outline),
        const SizedBox(height: 16),
        Text(
          controller.busy ? l.searching : l.emptyTitle,
          style: t.titleMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        if (controller.localNetworkDenied)
          _LocalNetworkDenied(controller: controller)
        else
          Text(status, style: t.bodyMedium, textAlign: TextAlign.center),
        if (controller.vpnActive) ...[
          const SizedBox(height: 16),
          _HintCard(icon: Icons.vpn_lock_outlined, text: l.vpnHint),
        ],
      ],
    );
  }
}

/// iOS or macOS refused local network access: say where to allow it, and on
/// an iPhone or iPad offer to open the app's settings page (it has the switch).
class _LocalNetworkDenied extends StatelessWidget {
  const _LocalNetworkDenied({required this.controller});
  final DiscoveryController controller;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final kind = controller.platform.kind;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        children: [
          _HintCard(
            icon: Icons.lock_outline,
            text: l.localNetworkDenied(deviceArg(kind)),
          ),
          if (kind == DeviceKind.iphone || kind == DeviceKind.ipad) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.settings_outlined),
              label: Text(l.openSettings),
              onPressed: () => controller.platform.openSettings(),
            ),
          ],
        ],
      ),
    );
  }
}

class _HintCard extends StatelessWidget {
  const _HintCard({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: theme.colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
          ],
        ),
      ),
    );
  }
}

void _openDownload(AppLocalizations l) => unawaited(
  launchUrl(
    Uri.parse(l.guideDownloadUrl),
    mode: LaunchMode.externalApplication,
  ),
);

/// Offers the download link in the system share sheet (mail, messages,
/// AirDrop, a note). It opens on the computer, so it goes without the mark
/// that tells the website the visitor came from this app.
Future<void> _sendLink(BuildContext context) async {
  final l = AppLocalizations.of(context);
  final url = l.guideDownloadUrl.replaceFirst('?from=app', '');
  // An iPad anchors the share popover at the button.
  final box = context.findRenderObject() as RenderBox?;
  final origin = box == null || !box.hasSize
      ? null
      : box.localToGlobal(Offset.zero) & box.size;
  try {
    await SharePlus.instance.share(
      ShareParams(text: url, sharePositionOrigin: origin),
    );
  } catch (_) {
    _openDownload(l);
  }
}

String _namesOf(List<StockSpeaker> stock) =>
    stock.map((s) => s.displayName).join(', ');

/// How STR gets onto a speaker, and the buttons for it. That happens on a
/// computer: on a phone or tablet the link has to travel there, so sharing it
/// comes before opening it here.
class _GetStr extends StatelessWidget {
  const _GetStr({required this.kind});
  final DeviceKind kind;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final onComputer = kind == DeviceKind.mac;
    final download = Text(l.guideDownload);
    // Two lines in a long language or a narrow dialog keep off the edge.
    final roomy = FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          onComputer ? l.guideBody : l.guideOnComputer,
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        const SizedBox(height: 16),
        if (!onComputer && kind != DeviceKind.tv) ...[
          Builder(
            builder: (context) => FilledButton.icon(
              style: roomy,
              icon: const Icon(Icons.share_outlined),
              label: Text(l.guideSendLink),
              onPressed: () => unawaited(_sendLink(context)),
            ),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            icon: const Icon(Icons.open_in_new),
            label: download,
            onPressed: () => _openDownload(l),
          ),
        ] else
          FilledButton.icon(
            style: roomy,
            icon: const Icon(Icons.open_in_new),
            label: download,
            onPressed: () => _openDownload(l),
          ),
      ],
    );
  }
}

/// Under the list: speakers on this network that do not run STR yet. A tap
/// says how it gets onto them.
class _StockLine extends StatelessWidget {
  const _StockLine({required this.controller});
  final DiscoveryController controller;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final title = l.guideStockTitle(_namesOf(controller.stockSpeakers));
    return ListTile(
      leading: Icon(Icons.speaker_outlined, color: muted),
      title: Text(title, style: TextStyle(color: muted)),
      trailing: Icon(Icons.help_outline, color: muted),
      onTap: () => unawaited(
        showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            scrollable: true,
            content: _GetStr(kind: controller.platform.kind),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(MaterialLocalizations.of(context).closeButtonLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown when a full discovery round found no STR speaker and none is
/// remembered: most likely the app was installed before STR was put on any
/// speaker. A SoundTouch speaker without STR on the network is the
/// answer, so its name is the heading. Otherwise the two cases stand below
/// each other: STR is not on the speaker yet, or it is and the network hides
/// it. "Search again" and (through the screen's button) "Add speaker" stay in
/// reach.
class _FirstRunGuide extends StatelessWidget {
  const _FirstRunGuide({required this.controller, required this.onSearchAgain});

  final DiscoveryController controller;
  final Future<void> Function() onSearchAgain;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final t = theme.textTheme;
    final stock = controller.stockSpeakers;
    final kind = controller.platform.kind;
    final device = deviceArg(kind);
    final heading = t.titleLarge;
    return ListView(
      padding: readable(context, const EdgeInsets.fromLTRB(24, 24, 24, 96)),
      children: [
        Icon(
          stock.isEmpty ? Icons.speaker_group_outlined : Icons.speaker,
          size: 56,
          color: theme.colorScheme.primary,
        ),
        const SizedBox(height: 16),
        // No home network (mobile data, an IPv6-only network): the guide
        // still explains the app, and this says why nothing could be found.
        if (controller.network.missing) ...[
          WifiHint.card(platform: controller.platform),
          const SizedBox(height: 16),
        ] else if (controller.signInNeeded) ...[
          WifiHint.card(platform: controller.platform, signIn: true),
          const SizedBox(height: 16),
        ] else if (controller.noLanAddress) ...[
          _HintCard(icon: Icons.lan_outlined, text: l.noLanAddress(device)),
          const SizedBox(height: 16),
        ],
        if (controller.vpnActive) ...[
          _HintCard(icon: Icons.vpn_lock_outlined, text: l.vpnHint),
          const SizedBox(height: 16),
        ],
        Text(
          stock.isEmpty
              ? l.guideNotYetTitle
              : l.guideStockTitle(_namesOf(stock)),
          style: heading,
        ),
        const SizedBox(height: 8),
        _GetStr(kind: kind),
        const SizedBox(height: 16),
        const Divider(),
        const SizedBox(height: 16),
        Text(l.guideAlreadyTitle, style: heading),
        const SizedBox(height: 8),
        // A stock speaker answered: then the wrong Wi-Fi is not the question.
        if (stock.isEmpty) ...[
          Text(
            controller.noLanAddress
                ? l.guideAlreadySetUp(device)
                : '${l.guideAlreadySetUp(device)} ${l.guestNetworkHint}',
            style: t.bodyLarge,
          ),
          const SizedBox(height: 8),
        ],
        Text(l.guideByAddress(l.addSpeaker), style: t.bodyLarge),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          icon: const Icon(Icons.refresh),
          label: Text(l.refresh),
          onPressed: onSearchAgain,
        ),
      ],
    );
  }
}
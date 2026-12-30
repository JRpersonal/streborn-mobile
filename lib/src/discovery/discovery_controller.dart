import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../platform/device_platform.dart';
import '../platform/home_network.dart';
import 'address.dart';
import 'agent_info.dart';
import 'mdns.dart';
import 'prober.dart';
import 'registry.dart';
import 'speaker.dart';
import 'speaker_store.dart';
import 'stock.dart';

/// Lists the phone's IPv4 interface addresses.
typedef LocalAddressLister = Future<List<LocalAddress>> Function();

/// The real [LocalAddressLister]: dart:io's interface list. Works on Android
/// and iOS without a plugin or a location permission (the Wi-Fi SSID would
/// need one; the address does not).
Future<List<LocalAddress>> listLocalIPv4() async {
  final ifaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4, includeLoopback: false);
  return [
    for (final i in ifaces)
      for (final a in i.addresses) LocalAddress(i.name, a.address),
  ];
}

enum ManualAddOutcome { invalidAddress, notAnAgent, added }

class ManualAddResult {
  const ManualAddResult(this.outcome, [this.speaker]);
  final ManualAddOutcome outcome;
  final Speaker? speaker;
}

/// Runs discovery. Five mechanisms feed one [SpeakerRegistry]:
///
///  1. mDNS browse of `_streborn._tcp` and `_soundtouchstick._tcp`.
///  2. Peer expansion: every agent that answers is asked for its
///     `/api/peers`, and those addresses are probed. Agents know each other,
///     so one hit usually brings the whole house.
///  3. Subnet sweep of the phone's /24 on ports 8888 and 17008, when nothing
///     was verified [mdnsFallbackDelay] after start, or right away on an
///     explicit refresh.
///  4. Speakers remembered from earlier sessions, listed at once and
///     re-verified.
///  5. Manual entry ([addManual]).
///
/// Every candidate counts only after `/api/agent/version` answered as an STR
/// agent.
///
/// Alongside, the same run notes stock SoundTouch speakers that do not run
/// STR yet ([stockSpeakers]), for the first-run guide: the mDNS browse also
/// covers the firmware's own `_soundtouch._tcp`, and while nothing is listed
/// the sweep also asks `:8090/info`. A speaker found that way is checked for
/// an agent first and goes onto the STR list when it has one; only a speaker
/// without an agent counts as stock.
///
/// Nothing here repeats on a timer: a run is started by the list
/// screen appearing, by a refresh, or by the app returning to the
/// foreground, and [stop] ends all of it, including the mDNS browse and its
/// multicast lock. Speakers must be able to reach deep standby, and an app
/// that keeps asking them for status all night prevents that.
class DiscoveryController extends ChangeNotifier {
  DiscoveryController({
    required this.registry,
    required this.prober,
    required this.mdns,
    required this.store,
    LocalAddressLister? localAddresses,
    this.mdnsFallbackDelay = const Duration(seconds: 4),
    this.mdnsWindow = const Duration(seconds: 30),
    this.scanConcurrency = 24,
    this.persistDelay = const Duration(seconds: 1),
    this.requirePrivateLan = true,
    DevicePlatform? platform,
  })  : _localAddresses = localAddresses ?? listLocalIPv4,
        platform = platform ?? StaticDevicePlatform() {
    _accessSub = this.platform.localNetwork.listen(_onAccess);
    network = HomeNetwork(this.platform, _localAddresses,
        requirePrivate: requirePrivateLan)
      ..addListener(_onNetwork);
  }

  final SpeakerRegistry registry;
  final Prober prober;
  final MdnsBrowser mdns;
  final SpeakerStore store;
  final LocalAddressLister _localAddresses;

  /// What the app runs on, and the local network permission (Apple only).
  final DevicePlatform platform;

  /// Whether the device is on a network a speaker can be on at all.
  late final HomeNetwork network;
  HomeNetworkState _networkState = HomeNetworkState.unknown;
  bool _networkRouted = false;
  bool _networkSignIn = false;

  /// How long mDNS gets before the subnet sweep starts when nothing answered.
  final Duration mdnsFallbackDelay;

  /// How long one mDNS browse runs. Browsing is not free for the speakers
  /// (each query wakes their radio), so it is bounded even while the list is
  /// on screen. A refresh browses again.
  final Duration mdnsWindow;

  final int scanConcurrency;
  final Duration persistDelay;

  /// Sweep only RFC 1918 networks. Off only in tests, which use 192.0.2.x.
  final bool requirePrivateLan;

  int _gen = 0;
  bool _active = false;
  bool _roundDone = false;
  bool _rememberedLoaded = false;
  bool _scanning = false;
  bool _noLan = false;
  bool _vpn = false;
  bool _lanDenied = false;

  /// This run has started asking the speakers it knows.
  bool _knownAsked = false;
  late final StreamSubscription<LocalNetworkAccess> _accessSub;
  int _inflight = 0;
  Timer? _fallbackTimer;
  Timer? _mdnsTimer;
  Timer? _persistTimer;
  StreamSubscription<MdnsSighting>? _mdnsSub;

  /// One probe per host per run, shared by every mechanism.
  final Map<String, Future<AgentHit?>> _probes = {};
  final Set<String> _expanded = {};

  /// Hosts asked in this run whether they are half of a stereo pair.
  final Set<String> _pairAsked = {};

  /// Stock speakers of this run by [StockSpeaker.key], and the hosts already
  /// checked for being one (at most once per run).
  final Map<String, StockSpeaker> _stock = {};
  final Set<String> _stockChecked = {};

  /// Speakers another STR speaker named in this run. They run STR, also when
  /// their own agent did not answer the phone, so they never count as stock.
  final Set<String> _peerHosts = {};
  final Set<String> _peerIds = {};

  /// True while a run is active (between [start] and [stop]).
  bool get active => _active;

  /// True while something is actually being asked: show a progress bar.
  bool get busy =>
      _active && (_inflight > 0 || _scanning || (_fallbackTimer?.isActive ?? false));

  bool get scanning => _scanning;

  int _asking = 0;

  /// True while a speaker this run knows by name has not answered yet: one
  /// remembered, named by another speaker, or announced as STR over mDNS.
  bool get awaitingSpeakers => _asking > 0;

  Future<void> _awaited(int gen, Future<void> f) async {
    if (gen != _gen) return f;
    _asking++;
    try {
      await f;
    } finally {
      // A later run counts from zero.
      if (gen == _gen) _asking--;
    }
  }

  /// The last sweep found no private IPv4 address on a Wi-Fi or Ethernet
  /// interface: the device is on no home network (mobile data only, or an
  /// IPv6-only network such as Apple's review network). Not with a VPN: that
  /// may well lead home.
  bool get noLanAddress => _noLan && !_vpn;

  /// The last sweep saw a VPN interface with an IPv4 address. A VPN often
  /// routes the home network away, so the speakers stay invisible. Not over
  /// mobile data, where it is the only way home.
  bool get vpnActive => _vpn && !_noLan;

  /// Show that this Wi-Fi waits for a sign-in. Only a hint, the search goes on:
  /// a home router whose internet is down can look the same, so the speakers
  /// known by name are heard first, and any SoundTouch speaker that answers
  /// takes the hint away.
  bool get signInNeeded =>
      network.signIn &&
      _knownAsked &&
      !awaitingSpeakers &&
      !registry.anyVerified &&
      stockSpeakers.isEmpty;

  /// The OS refused local network access (iOS / macOS local network
  /// privacy). Nothing on the LAN can be reached until the user allows it.
  bool get localNetworkDenied => _lanDenied;

  /// True once this run's subnet sweep has finished (or found no LAN to
  /// sweep). Reset by every [start].
  bool get roundDone => _roundDone;

  /// SoundTouch speakers seen in this run that did not answer as STR. A
  /// speaker on the STR list, by address or by device id, is never in here.
  List<StockSpeaker> get stockSpeakers {
    final strHosts = {..._peerHosts};
    final strIds = {..._peerIds};
    for (final s in registry.speakers) {
      strHosts.add(s.host);
      strIds.addAll(s.ids);
    }
    final out = [
      for (final s in _stock.values)
        if (!strHosts.contains(s.host) &&
            (s.deviceId.isEmpty || !strIds.contains(s.deviceId)))
          s,
    ];
    out.sort((a, b) =>
        a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
    return out;
  }

  /// Whether the list screen should send the user to the desktop app: no STR
  /// speaker found and none remembered, after a full round including the
  /// sweep, with nothing still being asked. Also on a device without a home
  /// network address (the guide then adds a network hint): a store reviewer
  /// on an IPv6-only network must see what the app is for. Not while local
  /// network access is refused; then the problem is the permission.
  bool get showFirstRunGuide =>
      registry.isEmpty && _roundDone && !busy && !_lanDenied;

  /// Starts a discovery run, ending any previous one. [forceScan] sweeps the
  /// subnet right away instead of waiting for mDNS to come up empty (pull to
  /// refresh).
  Future<void> start({bool forceScan = false}) async {
    final stopped = stop();
    final asked = _gen;
    await stopped;
    // Started again or stopped meanwhile: that call has the say. Two runs at
    // once would leave a browse behind that nobody ends.
    if (asked != _gen) return;
    final gen = ++_gen;
    _asking = 0;
    _active = true;
    _noLan = false;
    _lanDenied = false;
    _knownAsked = false;
    _roundDone = false;
    _probes.clear();
    _again.clear();
    _expanded.clear();
    _pairAsked.clear();
    _stock.clear();
    _stockChecked.clear();
    _peerHosts.clear();
    _peerIds.clear();
    registry.markAllUnverified();
    _notify();
    unawaited(_quietly(platform.startLocalNetworkCheck));

    if (!_rememberedLoaded) {
      _rememberedLoaded = true;
      try {
        registry.addRemembered(await store.loadSpeakers());
      } catch (_) {}
      if (gen != _gen) return;
    }

    // 4. Remembered (and anything already listed): re-verify each address.
    for (final s in registry.speakers) {
      _track(_awaited(gen, _verifyKnown(gen, s)));
    }
    _knownAsked = true;
    _notify();

    // 1. mDNS (the STR types and the firmware's own), bounded to
    //    [mdnsWindow].
    _mdnsSub = mdns.sightings.listen((sig) => _track(
        stockServiceTypes.contains(sig.serviceType)
            ? _onSighting(gen, sig)
            : _awaited(gen, _onSighting(gen, sig))));
    _track(_startMdns());
    _mdnsTimer = Timer(mdnsWindow, () {
      if (gen == _gen) unawaited(_stopMdns());
    });

    // 3. Subnet sweep.
    if (forceScan) {
      _track(_scan(gen));
    } else {
      _fallbackTimer = Timer(mdnsFallbackDelay, () {
        if (gen == _gen && !registry.anyVerified) _track(_scan(gen));
        _notify();
      });
    }
  }

  /// Pull to refresh: browse again and sweep the subnet now.
  Future<void> refresh() => start(forceScan: true);

  /// Ends the run: no more probes, no mDNS, no multicast lock. In-flight
  /// requests finish within their timeout and their answers are dropped.
  Future<void> stop() async {
    _gen++;
    _asking = 0;
    final wasActive = _active;
    _active = false;
    _scanning = false;
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
    _mdnsTimer?.cancel();
    _mdnsTimer = null;
    await _stopMdns();
    if (wasActive) unawaited(_quietly(platform.stopLocalNetworkCheck));
    if (_persistTimer?.isActive ?? false) {
      _persistTimer!.cancel();
      await _persist();
    }
    if (wasActive) _notify();
  }

  /// 5. Manual entry: parse, probe, and add when it is an STR agent.
  Future<ManualAddResult> addManual(String input) async {
    final hp = parseManualAddress(input);
    if (hp == null) {
      return const ManualAddResult(ManualAddOutcome.invalidAddress);
    }
    final hit = await prober.probe(hp.host,
        preferredPort: hp.port, timeout: Prober.verifyTimeout);
    if (hit == null) return const ManualAddResult(ManualAddOutcome.notAnAgent);
    network.speakerAnswered();
    final s = registry.recordVerified(
        host: hit.host,
        port: hit.port,
        info: hit.info,
        source: DiscoverySource.manual);
    await _persist();
    if (_active) _track(_expandPeers(_gen, hit));
    return ManualAddResult(ManualAddOutcome.added, s);
  }

  /// Checks one speaker right now (a tap on a "last seen" entry). Returns the
  /// verified speaker, or null when it does not answer as itself.
  Future<Speaker?> verifyOne(Speaker s) async {
    final hit = await prober.probe(s.host,
        preferredPort: s.port, timeout: Prober.verifyTimeout);
    if (hit == null) return null;
    network.speakerAnswered();
    final probe = Speaker(host: hit.host, port: hit.port, ids: hit.info.ids);
    if (!probe.sameSpeaker(s)) return null;
    final v = registry.recordVerified(
        host: hit.host,
        port: hit.port,
        info: hit.info,
        source: DiscoverySource.lastKnown);
    _schedulePersist();
    return v;
  }

  /// Asks the speaker at this address now, whatever the list knows.
  Future<bool> answers(String host, int port) async {
    final hit = await prober.probe(host,
        preferredPort: port, timeout: Prober.verifyTimeout);
    if (hit != null) network.speakerAnswered();
    return hit != null;
  }

  /// The speaker whose phone page is at [host]:[port]: the user moved there
  /// through the page's own speaker switcher. A verified entry on the list
  /// answers at once; otherwise the agent is asked once (one request, no
  /// repeat) and recorded. Falls back to a remembered entry with that
  /// address, or null when nothing is known and the agent does not answer.
  Future<Speaker?> speakerAt(String host, int port) async {
    for (final s in registry.speakers) {
      if (s.verified && s.host == host && s.port == port) return s;
    }
    AgentHit? hit;
    try {
      hit = await prober.probe(host,
          preferredPort: port, timeout: Prober.verifyTimeout);
    } catch (_) {
      hit = null;
    }
    if (hit != null) {
      network.speakerAnswered();
      final s = registry.recordVerified(
          host: hit.host,
          port: hit.port,
          info: hit.info,
          source: DiscoverySource.peer);
      _schedulePersist();
      return s;
    }
    for (final s in registry.speakers) {
      if (s.host == host) return s;
    }
    return null;
  }

  Future<Speaker?> loadLastChosen() => store.loadLastChosen();

  Future<void> rememberChosen(Speaker s) => store.saveLastChosen(s);

  // ---- mechanisms -------------------------------------------------------

  Future<void> _startMdns() async {
    try {
      await mdns.start(const [...strServiceTypes, ...stockServiceTypes]);
    } catch (_) {
      // No mDNS (permission refused on iOS, no Wi-Fi): the other mechanisms
      // still run, and the sweep takes over after [mdnsFallbackDelay].
    }
  }

  /// Stops the platform browse first, so the multicast lock is released as
  /// early as possible, then drops the subscription. Late sightings that
  /// still arrive are discarded by the run-generation check.
  Future<void> _stopMdns() async {
    final sub = _mdnsSub;
    _mdnsSub = null;
    try {
      await mdns.stop();
    } catch (_) {}
    // Not awaited: a broadcast subscription is gone the moment cancel is
    // called, and the future it returns belongs to the root zone, so waiting
    // on it only delays stop() (and, in widget tests, never completes).
    unawaited(sub?.cancel());
  }

  Future<void> _verifyKnown(int gen, Speaker s) async {
    final hit = await _probeOnce(s.host, s.port, Prober.verifyTimeout);
    if (hit == null || gen != _gen) return;
    _accept(gen, hit, DiscoverySource.lastKnown);
  }

  Future<void> _onSighting(int gen, MdnsSighting sig) async {
    final hosts = sig.addresses.isNotEmpty
        ? sig.addresses
        : [if (sig.hostName != null) sig.hostName!];
    if (stockServiceTypes.contains(sig.serviceType)) {
      if (hosts.isEmpty || registry.isVerifiedHost(hosts.first)) return;
      await _checkStock(gen, hosts.first, DiscoverySource.mdns,
          fallbackName: sig.instanceName);
      return;
    }
    for (final host in hosts) {
      if (gen != _gen) return;
      final hit = await _probeOnce(host, sig.port, Prober.verifyTimeout);
      if (hit == null || gen != _gen) continue;
      _accept(gen, hit, DiscoverySource.mdns,
          txt: sig.txt, fallbackName: sig.instanceName);
      return;
    }
  }

  Future<void> _expandPeers(int gen, AgentHit from) async {
    if (!_expanded.add(from.host)) return;
    final peers = await prober.peers(from.host, from.port);
    if (gen != _gen) return;
    for (final p in peers) {
      _peerHosts.add(p.host);
      final id = normalizeDeviceId(p.deviceId);
      if (id.isNotEmpty) _peerIds.add(id);
    }
    _notify();
    await Future.wait([
      for (final p in peers)
        () async {
          var hit = await _probeOnce(p.host, p.port, Prober.verifyTimeout);
          if (hit == null && p.reachable && gen == _gen) {
            hit = await _probeAgain(p.host, p.port);
          }
          if (hit == null || gen != _gen) return;
          _accept(gen, hit, DiscoverySource.peer, fallbackName: p.name);
        }(),
    ]);
  }

  Future<void> _scan(int gen) async {
    if (_scanning) return;
    _scanning = true;
    _notify();
    try {
      List<LocalAddress> locals;
      try {
        locals = await _localAddresses();
      } catch (_) {
        locals = const [];
      }
      if (gen != _gen) return;
      _vpn = hasVpnInterface(locals);
      final own = pickLanAddress(locals, requirePrivate: requirePrivateLan);
      if (own == null) {
        _noLan = true;
        return;
      }
      // Port 8090 is the speaker firmware's own API. It is asked only while
      // the list is empty, to name stock speakers in the first-run guide.
      final pairs = [
        for (final h in subnetHosts(own, requirePrivate: requirePrivateLan))
          for (final p in const [...strPorts, stockPort]) (h, p),
      ];
      await runBounded<(String, int)>(pairs, scanConcurrency, (pair) async {
        final (host, port) = pair;
        if (registry.isVerifiedHost(host) || _probes.containsKey(host)) return;
        if (port == stockPort) {
          if (!registry.isEmpty || _stockChecked.contains(host)) return;
          final info = await prober.stockInfo(host);
          if (info == null || gen != _gen) return;
          await _checkStock(gen, host, DiscoverySource.scan, info: info);
          return;
        }
        final hit = await prober.probePort(host, port);
        if (hit == null || gen != _gen) return;
        _accept(gen, hit, DiscoverySource.scan);
      }, cancelled: () => gen != _gen);
    } finally {
      if (gen == _gen) {
        _scanning = false;
        _roundDone = true;
        _notify();
      }
    }
  }

  /// A SoundTouch speaker showed up at [host] (mDNS `_soundtouch._tcp`, or
  /// `:8090/info` in the sweep). It runs the speaker firmware either way, so
  /// it is asked for an STR agent first: with one it joins the STR list,
  /// without one it is noted as stock. Once per host per run.
  Future<void> _checkStock(int gen, String host, DiscoverySource source,
      {StockInfo? info, String fallbackName = ''}) async {
    if (!_stockChecked.add(host)) return;
    final hit = await _probeOnce(host, null, Prober.verifyTimeout);
    if (gen != _gen) return;
    if (hit != null) {
      _accept(gen, hit, source, fallbackName: fallbackName);
      return;
    }
    info ??= await prober.stockInfo(host, timeout: Prober.verifyTimeout);
    if (gen != _gen || (info == null && fallbackName.isEmpty)) return;
    if (info != null) network.speakerAnswered();
    // The firmware answers, so the speaker is there. A busy speaker's agent
    // can take longer than the first question allowed (streborn #2890).
    final late = await _probeAgain(host, null);
    if (gen != _gen) return;
    if (late != null) {
      _accept(gen, late, source, fallbackName: fallbackName);
      return;
    }
    final s = StockSpeaker(
      host: host,
      name: info?.name ?? '',
      type: info?.type ?? '',
      deviceId: info?.deviceId ?? '',
    ).withFallbackName(fallbackName);
    _stock[s.key] = s;
    _notify();
  }

  // ---- plumbing ---------------------------------------------------------

  /// The OS answered about local network access. A "granted" after a
  /// "denied" in the same run means the user just allowed it (the iOS prompt,
  /// or the switch in Settings): the run so far saw nothing, so start again.
  void _onAccess(LocalNetworkAccess a) {
    if (_disposed) return;
    final wasDenied = _lanDenied;
    _lanDenied = a == LocalNetworkAccess.denied;
    if (wasDenied != _lanDenied) _notify();
    if (wasDenied && !_lanDenied && _active) unawaited(refresh());
  }

  /// Wi-Fi came or went, the traffic has moved to it, or its sign-in is done: what the run has seen
  /// so far is no longer true. The first answer after the start only says how
  /// things are.
  void _onNetwork() {
    final before = _networkState;
    _networkState = network.state;
    final moved = network.routed && !_networkRouted ||
        _networkSignIn && !network.signIn;
    _networkRouted = network.routed;
    _networkSignIn = network.signIn;
    if ((before != _networkState || moved) &&
        before != HomeNetworkState.unknown &&
        _networkState != HomeNetworkState.unknown &&
        _active) {
      unawaited(start());
    } else {
      _notify();
    }
  }

  static Future<void> _quietly(Future<void> Function() f) async {
    try {
      await f();
    } catch (_) {}
  }

  bool _disposed = false;

  /// In-flight requests outlive [stop] and [dispose] by up to their timeout;
  /// their completion must not notify a disposed controller.
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<AgentHit?> _probeOnce(String host, int? port, Duration timeout) =>
      _probes.putIfAbsent(
          host, () => prober.probe(host, preferredPort: port, timeout: timeout));

  /// Asks a host once more, patiently, after [_probeOnce] came back empty.
  /// Shared like the first question, so two mechanisms do not both ask.
  final Map<String, Future<AgentHit?>> _again = {};

  Future<AgentHit?> _probeAgain(String host, int? port) =>
      _again.putIfAbsent(
          host,
          () => prober.probe(host,
              preferredPort: port, timeout: Prober.patientTimeout));

  void _accept(int gen, AgentHit hit, DiscoverySource source,
      {TxtRecord txt = TxtRecord.empty, String fallbackName = ''}) {
    if (gen != _gen) return;
    network.speakerAnswered();
    _probes.putIfAbsent(hit.host, () => Future.value(hit));
    registry.recordVerified(
        host: hit.host,
        port: hit.port,
        info: hit.info,
        source: source,
        txt: txt,
        fallbackName: fallbackName);
    _schedulePersist();
    _track(_awaited(gen, _expandPeers(gen, hit)));
    // Only the SoundTouch 10 can pair, no other speaker needs the question.
    if (hit.info.model.contains('SoundTouch 10')) {
      _track(_askPair(gen, hit));
    }
  }

  Future<void> _askPair(int gen, AgentHit hit) async {
    if (!_pairAsked.add(hit.host)) return;
    final r = await prober.stereoPair(hit.host, hit.port);
    if (gen != _gen || !r.answered) return;
    registry.setPair(hit.host, r.pair);
    _schedulePersist();
  }

  void _track(Future<void> f) {
    _inflight++;
    _notify();
    f.catchError((_) {}).whenComplete(() {
      _inflight--;
      _notify();
    });
  }

  void _schedulePersist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(persistDelay, () => unawaited(_persist()));
  }

  Future<void> _persist() async {
    try {
      await store.saveSpeakers(
          registry.speakers.where((s) => s.lastSeen != null).toList());
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _gen++;
    unawaited(_accessSub.cancel());
    network.dispose();
    _fallbackTimer?.cancel();
    _mdnsTimer?.cancel();
    _persistTimer?.cancel();
    unawaited(_stopMdns());
    super.dispose();
  }
}

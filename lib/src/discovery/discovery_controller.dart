import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'address.dart';
import 'agent_info.dart';
import 'mdns.dart';
import 'prober.dart';
import 'registry.dart';
import 'speaker.dart';
import 'speaker_store.dart';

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
/// agent. Nothing here repeats on a timer: a run is started by the list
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
  }) : _localAddresses = localAddresses ?? listLocalIPv4;

  final SpeakerRegistry registry;
  final Prober prober;
  final MdnsBrowser mdns;
  final SpeakerStore store;
  final LocalAddressLister _localAddresses;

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
  bool _rememberedLoaded = false;
  bool _scanning = false;
  bool _noLan = false;
  int _inflight = 0;
  Timer? _fallbackTimer;
  Timer? _mdnsTimer;
  Timer? _persistTimer;
  StreamSubscription<MdnsSighting>? _mdnsSub;

  /// One probe per host per run, shared by every mechanism.
  final Map<String, Future<AgentHit?>> _probes = {};
  final Set<String> _expanded = {};

  /// True while a run is active (between [start] and [stop]).
  bool get active => _active;

  /// True while something is actually being asked: show a progress bar.
  bool get busy =>
      _active && (_inflight > 0 || _scanning || (_fallbackTimer?.isActive ?? false));

  bool get scanning => _scanning;

  /// The last sweep found no Wi-Fi/LAN address on the phone.
  bool get noLanAddress => _noLan;

  /// Starts a discovery run, ending any previous one. [forceScan] sweeps the
  /// subnet right away instead of waiting for mDNS to come up empty (pull to
  /// refresh).
  Future<void> start({bool forceScan = false}) async {
    await stop();
    final gen = ++_gen;
    _active = true;
    _noLan = false;
    _probes.clear();
    _expanded.clear();
    registry.markAllUnverified();
    _notify();

    if (!_rememberedLoaded) {
      _rememberedLoaded = true;
      try {
        registry.addRemembered(await store.loadSpeakers());
      } catch (_) {}
      if (gen != _gen) return;
    }

    // 4. Remembered (and anything already listed): re-verify each address.
    for (final s in registry.speakers) {
      _track(_verifyKnown(gen, s));
    }

    // 1. mDNS, bounded to [mdnsWindow].
    _mdnsSub = mdns.sightings.listen((sig) => _track(_onSighting(gen, sig)));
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
    final wasActive = _active;
    _active = false;
    _scanning = false;
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
    _mdnsTimer?.cancel();
    _mdnsTimer = null;
    await _stopMdns();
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

  Future<Speaker?> loadLastChosen() => store.loadLastChosen();

  Future<void> rememberChosen(Speaker s) => store.saveLastChosen(s);

  // ---- mechanisms -------------------------------------------------------

  Future<void> _startMdns() async {
    try {
      await mdns.start(strServiceTypes);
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
    await sub?.cancel();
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
    await Future.wait([
      for (final p in peers)
        () async {
          final hit = await _probeOnce(p.host, p.port, Prober.verifyTimeout);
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
      final own = pickLanAddress(locals, requirePrivate: requirePrivateLan);
      if (own == null) {
        _noLan = true;
        return;
      }
      final pairs = [
        for (final h in subnetHosts(own, requirePrivate: requirePrivateLan))
          for (final p in strPorts) (h, p),
      ];
      await runBounded<(String, int)>(pairs, scanConcurrency, (pair) async {
        final (host, port) = pair;
        if (registry.isVerifiedHost(host) || _probes.containsKey(host)) return;
        final hit = await prober.probePort(host, port);
        if (hit == null || gen != _gen) return;
        _accept(gen, hit, DiscoverySource.scan);
      }, cancelled: () => gen != _gen);
    } finally {
      if (gen == _gen) {
        _scanning = false;
        _notify();
      }
    }
  }

  // ---- plumbing ---------------------------------------------------------

  bool _disposed = false;

  /// In-flight requests outlive [stop] and [dispose] by up to their timeout;
  /// their completion must not notify a disposed controller.
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<AgentHit?> _probeOnce(String host, int? port, Duration timeout) =>
      _probes.putIfAbsent(
          host, () => prober.probe(host, preferredPort: port, timeout: timeout));

  void _accept(int gen, AgentHit hit, DiscoverySource source,
      {TxtRecord txt = TxtRecord.empty, String fallbackName = ''}) {
    if (gen != _gen) return;
    _probes.putIfAbsent(hit.host, () => Future.value(hit));
    registry.recordVerified(
        host: hit.host,
        port: hit.port,
        info: hit.info,
        source: source,
        txt: txt,
        fallbackName: fallbackName);
    _schedulePersist();
    _track(_expandPeers(gen, hit));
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
    _fallbackTimer?.cancel();
    _mdnsTimer?.cancel();
    _persistTimer?.cancel();
    unawaited(_stopMdns());
    super.dispose();
  }
}

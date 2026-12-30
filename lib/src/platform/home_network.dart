import 'dart:async';

import 'package:flutter/foundation.dart';

import '../discovery/address.dart';
import 'device_platform.dart';

enum HomeNetworkState { unknown, connected, missing }

/// Whether the device is on a network a speaker can be on: Wi-Fi, a cable, a
/// VPN, or the hotspot it runs itself. Whether that network has internet does
/// not matter. In doubt the answer is never [HomeNetworkState.missing].
///
/// [links] is what the system reports. It leaves out the device's own hotspot,
/// and on Apple systems VPNs, so the interface [addresses] are looked at too.
HomeNetworkState homeNetworkState(
    List<NetworkLink>? links, List<LocalAddress>? addresses,
    {required bool apple, bool requirePrivate = true}) {
  if (links == null) return HomeNetworkState.unknown;
  if (links.any((l) => l.kind != NetworkKind.mobile)) {
    return HomeNetworkState.connected;
  }
  if (addresses == null) return HomeNetworkState.unknown;
  final mobile = {for (final l in links) l.interfaceName.toLowerCase()};
  if (hasLocalInterface(addresses,
      except: mobile, requirePrivate: requirePrivate)) {
    return HomeNetworkState.connected;
  }
  // Android names its VPNs itself. Apple systems keep tunnels of their own,
  // but give only a VPN an IPv4 address, and speakers have no other.
  if (apple && hasVpnInterface(addresses)) return HomeNetworkState.connected;
  return HomeNetworkState.missing;
}

/// Whether the only way to a speaker is a Wi-Fi with a sign-in page. A cable, a
/// VPN or a second Wi-Fi may lead home, so then the answer is no.
bool onlySignInWifi(List<NetworkLink>? links) {
  final home = [...?links?.where((l) => l.kind != NetworkKind.mobile)];
  return home.isNotEmpty &&
      home.every((l) => l.kind == NetworkKind.wifi && l.signIn);
}

/// Follows [homeNetworkState]. The system calls when a network comes or goes;
/// nothing here asks on a timer.
class HomeNetwork extends ChangeNotifier {
  HomeNetwork(this._platform, this._addresses,
      {this.requirePrivate = true,
      this.settleDelay = const Duration(seconds: 2)}) {
    _sub = _platform.networks.listen(_update);
  }

  final DevicePlatform _platform;
  final Future<List<LocalAddress>> Function() _addresses;
  final bool requirePrivate;

  /// How long an interface may take to get or lose its address. Without a
  /// network that settles the question the addresses are read once more then.
  final Duration settleDelay;
  Timer? _settle;
  late final StreamSubscription<List<NetworkLink>?> _sub;

  HomeNetworkState _state = HomeNetworkState.unknown;
  bool _answered = false;
  bool _routed = false;
  bool _signIn = false;
  bool _disposed = false;
  int _turn = 0;

  HomeNetworkState get state => _state;

  /// Whether the app's traffic goes over a home network the system reports.
  /// On Android this follows [state] with a delay of up to some seconds, and
  /// what was asked before went out over mobile data.
  bool get routed => _routed;

  /// [onlySignInWifi]. It is still [HomeNetworkState.connected]: a home router
  /// without internet can look the same, and its speakers answer.
  bool get signIn => _signIn;

  /// Show the Wi-Fi hint: no network a speaker can be on, and no speaker has
  /// proven otherwise.
  bool get missing => _state == HomeNetworkState.missing && !_answered;

  /// Asks the system now and has it report changes from here on. Called when
  /// the app comes to the front: Android stops reporting while it is away,
  /// and never reports the phone's own hotspot.
  Future<void> check() async => _update(await _platform.currentNetworks());

  /// A speaker answered. Whatever the networks look like, it can be reached.
  void speakerAnswered() {
    if (!missing) return;
    _answered = true;
    notifyListeners();
  }

  Future<void> _update(List<NetworkLink>? links) async {
    _settle?.cancel();
    // Then the addresses decide, and they lag: a hotspot is still coming up,
    // or the Wi-Fi just left has not lost its address yet. Once, no poll.
    if (!_disposed &&
        links != null &&
        links.every((l) => l.kind == NetworkKind.mobile)) {
      _settle = Timer(settleDelay, () => unawaited(_decide(links)));
    }
    await _decide(links);
  }

  Future<void> _decide(List<NetworkLink>? links) async {
    final turn = ++_turn;
    List<LocalAddress>? addresses;
    try {
      addresses = await _addresses();
    } catch (_) {}
    if (_disposed || turn != _turn) return;
    final next = homeNetworkState(links, addresses,
        apple: _platform.kind.isApple, requirePrivate: requirePrivate);
    final routed = next == HomeNetworkState.connected &&
        links!.any((l) => l.kind != NetworkKind.mobile && l.isDefault != false);
    final signIn = onlySignInWifi(links);
    if (next == _state && routed == _routed && signIn == _signIn) return;
    if (next != _state) _answered = false;
    _state = next;
    _routed = routed;
    _signIn = signIn;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _settle?.cancel();
    unawaited(_sub.cancel());
    super.dispose();
  }
}

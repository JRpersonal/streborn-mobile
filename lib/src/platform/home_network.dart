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

/// Follows [homeNetworkState]. The system calls when a network comes or goes;
/// nothing here asks on a timer.
class HomeNetwork extends ChangeNotifier {
  HomeNetwork(this._platform, this._addresses, {this.requirePrivate = true}) {
    _sub = _platform.networks.listen(_update);
  }

  final DevicePlatform _platform;
  final Future<List<LocalAddress>> Function() _addresses;
  final bool requirePrivate;
  late final StreamSubscription<List<NetworkLink>?> _sub;

  HomeNetworkState _state = HomeNetworkState.unknown;
  bool _answered = false;
  bool _disposed = false;
  int _turn = 0;

  HomeNetworkState get state => _state;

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
    final turn = ++_turn;
    List<LocalAddress>? addresses;
    try {
      addresses = await _addresses();
    } catch (_) {}
    if (_disposed || turn != _turn) return;
    final next = homeNetworkState(links, addresses,
        apple: _platform.kind.isApple, requirePrivate: requirePrivate);
    if (next == _state) return;
    _state = next;
    _answered = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_sub.cancel());
    super.dispose();
  }
}

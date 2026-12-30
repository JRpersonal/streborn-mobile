import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streborn_mobile/src/discovery/address.dart';
import 'package:streborn_mobile/src/platform/device_platform.dart';
import 'package:streborn_mobile/src/platform/home_network.dart';

const wifi = NetworkLink(NetworkKind.wifi, 'wlan0');
const mobile = NetworkLink(NetworkKind.mobile, 'rmnet_data0');
const vpn = NetworkLink(NetworkKind.vpn, 'tun0');

const wifiAddress = LocalAddress('wlan0', '192.0.2.5');
const mobileAddress = LocalAddress('rmnet_data0', '198.51.100.7');
const vpnAddress = LocalAddress('tun0', '203.0.113.2');

void main() {
  HomeNetworkState of(List<NetworkLink>? links, List<LocalAddress>? addresses,
          {bool apple = false}) =>
      homeNetworkState(links, addresses, apple: apple, requirePrivate: false);

  group('Android', () {
    for (final (name, links, addresses, want) in <(
      String,
      List<NetworkLink>?,
      List<LocalAddress>?,
      HomeNetworkState
    )>[
      ('Wi-Fi', [wifi], [wifiAddress], HomeNetworkState.connected),
      ('Wi-Fi without an address yet', [wifi], [], HomeNetworkState.connected),
      ('Wi-Fi and mobile data', [mobile, wifi], [mobileAddress, wifiAddress],
          HomeNetworkState.connected),
      ('a cable', [const NetworkLink(NetworkKind.wired, 'eth0')], [],
          HomeNetworkState.connected),
      ('a VPN over Wi-Fi', [wifi, vpn], [wifiAddress, vpnAddress],
          HomeNetworkState.connected),
      ('a VPN over mobile data', [mobile, vpn], [mobileAddress, vpnAddress],
          HomeNetworkState.connected),
      ('a network of a new kind', [const NetworkLink(NetworkKind.other)], [],
          HomeNetworkState.connected),
      ('the phone is the hotspot', [mobile],
          [mobileAddress, const LocalAddress('swlan0', '192.0.2.1')],
          HomeNetworkState.connected),
      ('mobile data only', [mobile], [mobileAddress], HomeNetworkState.missing),
      ('mobile data on an interface of any name',
          [const NetworkLink(NetworkKind.mobile, 'Radio0')],
          [const LocalAddress('radio0', '192.0.2.7')], HomeNetworkState.missing),
      ('nothing at all', [], [], HomeNetworkState.missing),
      ('the system does not say', null, [], HomeNetworkState.unknown),
      ('no list of addresses', [mobile], null, HomeNetworkState.unknown),
    ]) {
      test('$name: ${want.name}', () => expect(of(links, addresses), want));
    }
  });

  group('iPhone', () {
    const cell = NetworkLink(NetworkKind.mobile, 'pdp_ip0');
    const cellAddress = LocalAddress('pdp_ip0', '198.51.100.7');

    test('a VPN is known by its IPv4 address', () {
      expect(
          of([cell], [cellAddress, const LocalAddress('utun4', '203.0.113.2')],
              apple: true),
          HomeNetworkState.connected);
    });

    test('mobile data only, and nothing', () {
      // The tunnels iOS keeps for itself have no IPv4 address, so they are
      // not on this list at all.
      expect(of([cell], [cellAddress], apple: true), HomeNetworkState.missing);
      expect(of([], [], apple: true), HomeNetworkState.missing);
    });

    test('the iPhone is the hotspot, or on a Wi-Fi iOS does not prefer', () {
      for (final name in ['bridge100', 'en0']) {
        expect(of([cell], [cellAddress, LocalAddress(name, '192.0.2.1')],
                apple: true),
            HomeNetworkState.connected);
      }
    });
  });

  test('only private addresses count, a carrier may hand out public ones', () {
    expect(hasLocalInterface(const [LocalAddress('any0', '198.51.100.7')]),
        isFalse);
  });

  test('what the native side sends parses', () {
    final links = parseNetworkLinks([
      {'kind': 'mobile', 'interface': 'rmnet_data0', 'default': true},
      {'kind': 'new thing'},
      {'kind': 'wifi', 'signIn': true},
    ])!;
    expect(links.map((l) => l.kind), [NetworkKind.mobile, NetworkKind.other, NetworkKind.wifi]);
    expect(links.first.interfaceName, 'rmnet_data0');
    expect(links.map((l) => l.isDefault), [true, null, null]);
    expect(links.map((l) => l.signIn), [false, false, true]);
    expect(parseNetworkLinks(null), isNull);
    expect(parseNetworkLinks(const []), isEmpty);
  });

  testWidgets('Android reports changes over the channel, and errors are unknown',
      (tester) async {
    const channel = MethodChannel('de.streborn.app/platform');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'networks') throw PlatformException(code: 'x');
      return call.method == 'openWifiSettings';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final p = await ChannelDevicePlatform.detect();
    expect(await p.currentNetworks(), isNull);
    expect(await p.openWifiSettings(), isTrue);
    final next = p.networks.first;
    await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('networks', [
          {'kind': 'wifi', 'interface': 'wlan0'}
        ])),
        (_) {});
    expect((await next)!.single.kind, NetworkKind.wifi);
  });

  group('addresses that lag', () {
    const settle = Duration(milliseconds: 60);
    late List<LocalAddress> addresses;
    late StaticDevicePlatform p;
    late HomeNetwork n;
    var reads = 0;

    setUp(() {
      reads = 0;
      p = StaticDevicePlatform();
      n = HomeNetwork(p, () async {
        reads++;
        return addresses;
      }, requirePrivate: false, settleDelay: settle);
      addTearDown(n.dispose);
    });

    test('a hotspot that is still coming up', () async {
      addresses = [mobileAddress];
      p.links = [mobile];
      await n.check();
      expect(n.missing, isTrue);
      addresses = [mobileAddress, const LocalAddress('swlan0', '192.0.2.1')];
      await Future<void>.delayed(settle * 2);
      expect(n.state, HomeNetworkState.connected);
    });

    test('a Wi-Fi that is gone but still has its address', () async {
      addresses = [wifiAddress];
      p.links = [wifi];
      await n.check();
      p.changeNetworks([mobile]);
      await Future<void>.delayed(Duration.zero);
      expect(n.missing, isFalse);
      addresses = [mobileAddress];
      await Future<void>.delayed(settle * 2);
      expect(n.missing, isTrue);
      // Read once more, not again and again.
      final before = reads;
      await Future<void>.delayed(settle * 4);
      expect(reads, before);
    });
  });

  test('on Android the traffic follows a new Wi-Fi later', () async {
    final p = StaticDevicePlatform()..links = [mobile];
    final n = HomeNetwork(p, () async => const [], requirePrivate: false);
    addTearDown(n.dispose);
    await n.check();
    p.changeNetworks(const [
      NetworkLink(NetworkKind.mobile, 'rmnet_data0', true),
      NetworkLink(NetworkKind.wifi, 'wlan0', false),
    ]);
    await Future<void>.delayed(Duration.zero);
    expect((n.missing, n.routed), (false, false));
    p.changeNetworks(const [
      NetworkLink(NetworkKind.mobile, 'rmnet_data0', false),
      NetworkLink(NetworkKind.wifi, 'wlan0', true),
    ]);
    await Future<void>.delayed(Duration.zero);
    expect(n.routed, isTrue);
  });

  test('a speaker that answers takes the hint away until the network changes',
      () async {
    final p = StaticDevicePlatform()..links = [mobile];
    final n = HomeNetwork(p, () async => const [], requirePrivate: false);
    addTearDown(n.dispose);
    expect(n.missing, isFalse);
    await n.check();
    expect(n.missing, isTrue);
    n.speakerAnswered();
    expect(n.missing, isFalse);
    await n.check();
    expect(n.missing, isFalse);
    p.changeNetworks([wifi]);
    await Future<void>.delayed(Duration.zero);
    expect(n.state, HomeNetworkState.connected);
    p.changeNetworks(const []);
    await Future<void>.delayed(Duration.zero);
    expect(n.missing, isTrue);
  });
}

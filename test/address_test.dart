import 'package:flutter_test/flutter_test.dart';
import 'package:streborn_mobile/src/discovery/address.dart';
import 'package:streborn_mobile/src/ui/navigation_policy.dart';

void main() {
  group('subnetHosts (/24 sweep list)', () {
    final hosts = subnetHosts('192.0.2.77', requirePrivate: false);

    test('253 addresses: .1 to .254 without our own', () {
      expect(hosts.length, 253);
      expect(hosts.first, '192.0.2.1');
      expect(hosts.last, '192.0.2.254');
    });

    test('skips network, broadcast and own address', () {
      expect(hosts, isNot(contains('192.0.2.0')));
      expect(hosts, isNot(contains('192.0.2.255')));
      expect(hosts, isNot(contains('192.0.2.77')));
      expect(hosts.toSet().length, hosts.length);
    });

    test('own address at either end', () {
      final low = subnetHosts('192.0.2.1', requirePrivate: false);
      expect(low.first, '192.0.2.2');
      expect(low.length, 253);
      final high = subnetHosts('192.0.2.254', requirePrivate: false);
      expect(high.last, '192.0.2.253');
      expect(high.length, 253);
    });

    test('only private networks by default', () {
      // TEST-NET addresses stand in for "not a home network" here.
      expect(subnetHosts('192.0.2.77'), isEmpty);
      expect(subnetHosts('203.0.113.9'), isEmpty);
    });

    test('rejects invalid input', () {
      for (final bad in ['', 'abc', '192.0.2', '192.0.2.300', '192.0.2.077']) {
        expect(subnetHosts(bad, requirePrivate: false), isEmpty, reason: bad);
      }
    });
  });

  group('isPrivateIPv4 / isLanHost', () {
    // Range-boundary values of RFC 1918, not anybody's network.
    test('RFC 1918 boundaries', () {
      expect(isPrivateIPv4('10.0.0.1'), isTrue);
      expect(isPrivateIPv4('172.16.0.1'), isTrue);
      expect(isPrivateIPv4('172.31.255.254'), isTrue);
      expect(isPrivateIPv4('172.32.0.1'), isFalse);
      expect(isPrivateIPv4('172.15.255.255'), isFalse);
      expect(isPrivateIPv4('192.168.0.1'), isTrue);
      expect(isPrivateIPv4('192.0.2.1'), isFalse);
      expect(isPrivateIPv4('100.64.0.1'), isFalse);
    });

    test('LAN hosts for the web view', () {
      expect(isLanHost('10.0.0.1'), isTrue);
      expect(isLanHost('169.254.10.20'), isTrue);
      expect(isLanHost('speaker.local'), isTrue);
      expect(isLanHost('str-0000b2'), isTrue);
      expect(isLanHost('st-reborn.de'), isFalse);
      expect(isLanHost('203.0.113.5'), isFalse);
      expect(isLanHost(''), isFalse);
    });
  });

  group('parseManualAddress', () {
    test('plain address and host:port', () {
      expect(parseManualAddress('192.0.2.10'), const HostPort('192.0.2.10'));
      expect(parseManualAddress(' 192.0.2.10:17008 '),
          const HostPort('192.0.2.10', 17008));
    });

    test('pasted phone page URLs', () {
      expect(parseManualAddress('http://192.0.2.10:8888/'),
          const HostPort('192.0.2.10', 8888));
      expect(parseManualAddress('HTTP://192.0.2.10/#now'),
          const HostPort('192.0.2.10'));
      expect(parseManualAddress('192.0.2.10:8888/api/agent/version?x=1'),
          const HostPort('192.0.2.10', 8888));
    });

    test('host names, lower-cased', () {
      expect(parseManualAddress('Kitchen-Speaker.local'),
          const HostPort('kitchen-speaker.local'));
      expect(parseManualAddress('str-0000b2:17008'),
          const HostPort('str-0000b2', 17008));
      expect(parseManualAddress('speaker.local.'),
          const HostPort('speaker.local'));
    });

    test('rejects what is not an address', () {
      for (final bad in [
        '',
        '   ',
        'https://192.0.2.10',
        'ftp://192.0.2.10',
        '192.0.2.10:0',
        '192.0.2.10:65536',
        '192.0.2.10:',
        '192.0.2.10:abc',
        '192.0.2.256',
        '192.0.2',
        'user@192.0.2.10',
        '[2001:db8::1]:8888',
        '2001:db8::1',
        'my speaker',
        '-bad-.local',
        'under_score.local',
        ':8888',
      ]) {
        expect(parseManualAddress(bad), isNull, reason: bad);
      }
    });
  });

  group('ports', () {
    test('both STR ports, the hint first', () {
      expect(portsToTry(null), [8888, 17008]);
      expect(portsToTry(17008), [17008, 8888]);
      expect(portsToTry(8080), [8080, 8888, 17008]);
      expect(portsToTry(0), [8888, 17008]);
    });
  });

  group('pickLanAddress', () {
    test('prefers Wi-Fi, skips cellular and VPN', () {
      final got = pickLanAddress(const [
        LocalAddress('rmnet_data0', '192.0.2.40'),
        LocalAddress('tun0', '192.0.2.41'),
        LocalAddress('wlan0', '192.0.2.23'),
      ], requirePrivate: false);
      expect(got, '192.0.2.23');
    });

    test('null when only a carrier address exists', () {
      expect(
          pickLanAddress(const [LocalAddress('pdp_ip0', '100.64.1.2')]), isNull);
      expect(pickLanAddress(const [LocalAddress('wlan0', '192.0.2.23')]),
          isNull,
          reason: 'not RFC 1918, so not swept by default');
      expect(pickLanAddress(const []), isNull);
    });

    test('falls back to an unknown interface', () {
      expect(
          pickLanAddress(const [LocalAddress('mystery0', '192.0.2.9')],
              requirePrivate: false),
          '192.0.2.9');
    });
  });

  group('web view navigation policy', () {
    test('speaker pages stay in the app', () {
      expect(decideNavigation('http://169.254.0.1:8888/'), NavDecision.inApp);
      expect(decideNavigation('http://speaker.local:17008/'), NavDecision.inApp);
      expect(decideNavigation('about:blank'), NavDecision.inApp);
    });

    test('the internet goes to the browser', () {
      expect(decideNavigation('https://st-reborn.de/'), NavDecision.external);
      expect(decideNavigation('http://203.0.113.5/'), NavDecision.external);
      expect(decideNavigation('mailto:user@example.com'), NavDecision.external);
    });

    test('sub-frames are not bounced to the browser', () {
      expect(decideNavigation('https://example.com/', isMainFrame: false),
          NavDecision.inApp);
    });

    test('other schemes are blocked', () {
      expect(decideNavigation('intent://x#Intent;end'), NavDecision.block);
      expect(decideNavigation('file:///etc/hosts'), NavDecision.block);
      expect(decideNavigation('javascript:alert(1)'), NavDecision.block);
    });
  });

  test('hasVpnInterface sees tunnels with an IPv4 address only', () {
    expect(hasVpnInterface(const [LocalAddress('wlan0', '192.0.2.5')]), isFalse);
    expect(
        hasVpnInterface(const [
          LocalAddress('wlan0', '192.0.2.5'),
          LocalAddress('tun0', '10.8.0.2'),
        ]),
        isTrue);
    expect(hasVpnInterface(const [LocalAddress('utun3', '100.64.0.2')]), isTrue);
    expect(hasVpnInterface(const [LocalAddress('wg0', '10.2.0.2')]), isTrue);
    expect(hasVpnInterface(const [LocalAddress('utun0', 'fe80::1')]), isFalse);
  });
}

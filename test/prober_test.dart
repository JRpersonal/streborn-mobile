import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:streborn_mobile/src/discovery/prober.dart';

import 'support/fakes.dart';

void main() {
  test('tries 8888, then 17008 (BCO chassis answer only there)', () async {
    final lan = FakeLan()..agent('192.0.2.10:17008', agentVersion(deviceId: idA));
    final hit = await Prober(client: lan.client()).probe('192.0.2.10');
    expect(hit, isNotNull);
    expect(hit!.port, 17008);
    expect(hit.info.deviceId, idA);
    expect(lan.requests, [
      '192.0.2.10:8888/api/agent/version',
      '192.0.2.10:17008/api/agent/version',
    ]);
  });

  test('the hinted port goes first', () async {
    final lan = FakeLan()..agent('192.0.2.10:17008', agentVersion());
    await Prober(client: lan.client()).probe('192.0.2.10', preferredPort: 17008);
    expect(lan.requests, ['192.0.2.10:17008/api/agent/version']);
  });

  test('something else on 8888 is not listed', () async {
    final lan = FakeLan()..foreign('192.0.2.20:8888', '{"version":"2.1"}');
    expect(await Prober(client: lan.client()).probe('192.0.2.20'), isNull);
  });

  test('non-200 answers are not agents', () async {
    final client = MockClient((_) async =>
        http.Response(jsonEncode(agentVersion()), 404));
    expect(await Prober(client: client).probePort('192.0.2.10', 8888), isNull);
  });

  test('a slow answer times out', () async {
    final client = MockClient((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return http.Response(jsonEncode(agentVersion()), 200);
    });
    final hit = await Prober(client: client).probePort('192.0.2.10', 8888,
        timeout: const Duration(milliseconds: 50));
    expect(hit, isNull);
  });

  group('peers', () {
    test('parses the agent peer list', () async {
      final lan = FakeLan()
        ..agent('192.0.2.10:8888', agentVersion(), peerList: [
          {
            'name': 'Bedroom',
            'url': 'http://192.0.2.11:17008/',
            'deviceID': 'aa:bb:cc:dd:ee:02',
            'ip': '192.0.2.11',
            'reachable': true,
          },
          {'name': 'Dimmed', 'url': 'http://192.0.2.12:8888/', 'reachable': false},
          {'name': 'Broken'},
          'garbage',
        ]);
      final peers = await Prober(client: lan.client()).peers('192.0.2.10', 8888);
      expect(peers, hasLength(2));
      expect(peers[0].host, '192.0.2.11');
      expect(peers[0].port, 17008);
      expect(peers[0].deviceId, idB);
      expect(peers[0].name, 'Bedroom');
      expect(peers[1].host, '192.0.2.12');
      expect(peers[1].reachable, isFalse);
    });

    test('anything but a list is no peers', () {
      expect(PeerLink.parseList('{}'), isEmpty);
      expect(PeerLink.parseList('<html>'), isEmpty);
      expect(PeerLink.parseList('[]'), isEmpty);
    });
  });

  test('runBounded never exceeds its limit and stops on cancel', () async {
    var inFlight = 0, peak = 0, done = 0;
    await runBounded<int>(List.generate(50, (i) => i), 4, (_) async {
      inFlight++;
      peak = inFlight > peak ? inFlight : peak;
      await Future<void>.delayed(const Duration(milliseconds: 2));
      inFlight--;
      done++;
    });
    expect(peak, 4);
    expect(done, 50);

    var started = 0;
    await runBounded<int>(List.generate(50, (i) => i), 4, (_) async {
      started++;
    }, cancelled: () => started >= 10);
    expect(started, lessThan(50));
  });
}

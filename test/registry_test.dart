import 'package:flutter_test/flutter_test.dart';
import 'package:streborn_mobile/src/discovery/agent_info.dart';
import 'package:streborn_mobile/src/discovery/registry.dart';
import 'package:streborn_mobile/src/discovery/speaker.dart';

import 'support/fakes.dart';

AgentInfo info({String? id, String? boxId, String name = '', String model = ''}) =>
    AgentInfo(
      version: 'v1.9.2',
      build: 'b',
      friendlyName: name,
      model: model,
      deviceId: id ?? '',
      boxDeviceId: boxId ?? '',
    );

void main() {
  late SpeakerRegistry reg;
  setUp(() => reg = SpeakerRegistry(clock: () => DateTime.utc(2026, 11, 25)));

  group('de-duplication across mechanisms', () {
    test('mDNS, peer and scan sightings of one speaker are one entry', () {
      reg.recordVerified(
          host: '192.0.2.10',
          port: 8888,
          info: info(id: idA, name: 'Kitchen'),
          source: DiscoverySource.mdns);
      reg.recordVerified(
          host: '192.0.2.10',
          port: 8888,
          info: info(id: idA, name: 'Kitchen'),
          source: DiscoverySource.peer);
      reg.recordVerified(
          host: '192.0.2.10',
          port: 17008,
          info: info(id: idA, name: 'Kitchen'),
          source: DiscoverySource.scan);
      expect(reg.speakers, hasLength(1));
      final s = reg.speakers.single;
      expect(s.sources, {
        DiscoverySource.mdns,
        DiscoverySource.peer,
        DiscoverySource.scan,
      });
      expect(s.port, 17008, reason: 'the latest verified address wins');
    });

    test('the same id at a new address moves the entry (DHCP renumbering)', () {
      reg.recordVerified(
          host: '192.0.2.10', port: 8888, info: info(id: idA), source: DiscoverySource.scan);
      reg.recordVerified(
          host: '192.0.2.99', port: 8888, info: info(id: idA), source: DiscoverySource.mdns);
      expect(reg.speakers.single.host, '192.0.2.99');
    });

    test('deviceID and boxDeviceID link sightings', () {
      reg.recordVerified(
          host: '192.0.2.10', port: 8888, info: info(id: idA), source: DiscoverySource.scan);
      // A peer list names the speaker by the firmware id; the agent then
      // reports both.
      reg.recordVerified(
          host: '192.0.2.10',
          port: 8888,
          info: info(id: idA, boxId: idB),
          source: DiscoverySource.peer);
      reg.recordVerified(
          host: '192.0.2.10', port: 8888, info: info(id: idB), source: DiscoverySource.mdns);
      expect(reg.speakers, hasLength(1));
      expect(reg.speakers.single.ids, {idA, idB});
    });

    test('different ids at the same address are different speakers', () {
      reg.addRemembered([
        Speaker(host: '192.0.2.10', port: 8888, ids: {idA}, name: 'Old'),
      ]);
      reg.recordVerified(
          host: '192.0.2.10',
          port: 8888,
          info: info(id: idB, name: 'New'),
          source: DiscoverySource.scan);
      expect(reg.speakers, hasLength(2));
      expect(reg.speakers.first.name, 'New', reason: 'verified sorts first');
      expect(reg.speakers.last.verified, isFalse);
    });

    test('an agent without ids is matched by host', () {
      reg.recordVerified(
          host: '192.0.2.10', port: 8888, info: info(), source: DiscoverySource.scan);
      reg.recordVerified(
          host: '192.0.2.10', port: 17008, info: info(), source: DiscoverySource.peer);
      reg.recordVerified(
          host: '192.0.2.11', port: 8888, info: info(), source: DiscoverySource.scan);
      expect(reg.speakers, hasLength(2));
    });

    test('a sighting can bridge two records the list held apart', () {
      reg.addRemembered([
        Speaker(host: '192.0.2.10', port: 8888, name: 'No id yet'),
        Speaker(host: '192.0.2.50', port: 8888, ids: {idA}, name: 'Kitchen'),
      ]);
      expect(reg.speakers, hasLength(2));
      reg.recordVerified(
          host: '192.0.2.10', port: 8888, info: info(id: idA), source: DiscoverySource.mdns);
      expect(reg.speakers, hasLength(1));
      expect(reg.speakers.single.host, '192.0.2.10');
    });

    test('TXT ids stand in when the version answer has none', () {
      reg.recordVerified(
          host: '192.0.2.10',
          port: 8888,
          info: info(),
          source: DiscoverySource.mdns,
          txt: const TxtRecord(deviceId: idA, friendlyName: 'From TXT', model: 'SoundTouch 30'));
      final s = reg.speakers.single;
      expect(s.ids, {idA});
      expect(s.name, 'From TXT');
      expect(s.model, 'SoundTouch 30');
    });
  });

  group('names', () {
    test('the agent name beats TXT, fallback and a remembered name', () {
      reg.addRemembered([Speaker(host: '192.0.2.10', port: 8888, ids: {idA}, name: 'Old name')]);
      reg.recordVerified(
          host: '192.0.2.10',
          port: 8888,
          info: info(id: idA, name: 'Renamed'),
          source: DiscoverySource.mdns,
          txt: const TxtRecord(friendlyName: 'TXT name'),
          fallbackName: 'STR-EE0001');
      expect(reg.speakers.single.name, 'Renamed');
    });

    test('a remembered name beats the mDNS placeholder', () {
      reg.addRemembered([Speaker(host: '192.0.2.10', port: 8888, ids: {idA}, name: 'Kitchen')]);
      reg.recordVerified(
          host: '192.0.2.10',
          port: 8888,
          info: info(id: idA),
          source: DiscoverySource.mdns,
          fallbackName: 'STR-EE0001');
      expect(reg.speakers.single.name, 'Kitchen');
    });
  });

  group('verification state', () {
    test('remembered speakers start unverified; a run start resets', () {
      reg.addRemembered([Speaker(host: '192.0.2.10', port: 8888, ids: {idA})]);
      expect(reg.anyVerified, isFalse);
      reg.recordVerified(
          host: '192.0.2.10', port: 8888, info: info(id: idA), source: DiscoverySource.lastKnown);
      expect(reg.anyVerified, isTrue);
      expect(reg.isVerifiedHost('192.0.2.10'), isTrue);
      expect(reg.speakers.single.lastSeen, DateTime.utc(2026, 11, 25));
      reg.markAllUnverified();
      expect(reg.anyVerified, isFalse);
      expect(reg.speakers, hasLength(1));
    });
  });

  group('Speaker json', () {
    test('round trip; restored speakers are never verified', () {
      final s = Speaker(
          host: '192.0.2.10',
          port: 17008,
          ids: {idB, idA},
          name: 'Küche',
          model: 'SoundTouch Portable',
          version: 'v1.9.2',
          verified: true,
          lastSeen: DateTime.utc(2026, 11, 25, 8));
      final r = Speaker.fromJson(s.toJson())!;
      expect(r.host, s.host);
      expect(r.port, 17008);
      expect(r.ids, {idA, idB});
      expect(r.name, 'Küche');
      expect(r.verified, isFalse);
      expect(r.lastSeen, DateTime.utc(2026, 11, 25, 8));
      expect(r.key, 'id:$idA');
    });

    test('rejects records without a usable address', () {
      expect(Speaker.fromJson({'port': 8888}), isNull);
      expect(Speaker.fromJson({'host': '192.0.2.10', 'port': 0}), isNull);
      expect(Speaker.fromJson({'host': '192.0.2.10', 'port': '8888'}), isNull);
      expect(Speaker.fromJson('nope'), isNull);
    });
  });
}

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:streborn_mobile/src/discovery/agent_info.dart';

import 'support/fakes.dart';

Uint8List b(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  group('AgentInfo.parse (version JSON)', () {
    test('reads a full agent answer', () {
      final info = AgentInfo.parse(jsonEncode(agentVersion(
          name: 'Kitchen', deviceId: idA, boxDeviceId: idB)))!;
      expect(info.version, 'v1.9.2');
      expect(info.build, '2026-11-25-0930');
      expect(info.friendlyName, 'Kitchen');
      expect(info.model, 'SoundTouch 10');
      expect(info.deviceId, idA);
      expect(info.boxDeviceId, idB);
      expect(info.ids, {idA, idB});
    });

    test('an agent without name or identity is still an agent', () {
      final info = AgentInfo.parse(jsonEncode(agentVersion()))!;
      expect(info.friendlyName, isEmpty);
      expect(info.ids, isEmpty);
    });

    test('normalises ids and drops a boxDeviceID equal to deviceID', () {
      final info = AgentInfo.parse(jsonEncode(agentVersion(
          deviceId: 'aa:bb:cc:dd:ee:01', boxDeviceId: 'AABBCCDDEE01')))!;
      expect(info.deviceId, idA);
      expect(info.boxDeviceId, isEmpty);
      expect(info.ids, {idA});
    });

    test('an old agent with only version and build counts', () {
      expect(AgentInfo.parse('{"version":"v0.9.1","build":""}'), isNotNull);
    });
  });

  group('is this an STR agent', () {
    String j(Object o) => jsonEncode(o);

    test('rejects a bare version object (any embedded web server)', () {
      expect(AgentInfo.parse(j({'version': '1.2.3'})), isNull);
    });

    test('rejects non-string values: the agent only emits strings', () {
      expect(AgentInfo.parse(j({'version': '1.0', 'build': 5})), isNull);
      expect(AgentInfo.parse(j({'version': '1.0', 'build': 'x', 'ok': true})),
          isNull);
      expect(
          AgentInfo.parse(j({
            'version': '1.0',
            'build': 'x',
            'nested': {'a': 'b'}
          })),
          isNull);
    });

    test('rejects an empty or absurd version', () {
      expect(AgentInfo.parse(j({'version': '', 'build': 'x'})), isNull);
      expect(AgentInfo.parse(j({'version': '   ', 'build': 'x'})), isNull);
      expect(AgentInfo.parse(j({'version': 'x' * 100, 'build': 'x'})), isNull);
    });

    test('rejects HTML, lists, garbage and oversized bodies', () {
      expect(AgentInfo.parse('<html><body>router</body></html>'), isNull);
      expect(AgentInfo.parse('[{"version":"1","build":"x"}]'), isNull);
      expect(AgentInfo.parse(''), isNull);
      expect(AgentInfo.parse('{"version":'), isNull);
      final huge = j({'version': '1', 'build': 'x', 'pad': 'y' * 70000});
      expect(AgentInfo.parse(huge), isNull);
    });

    test('accepts any one STR marker next to version', () {
      for (final k in AgentInfo.strMarkerKeys) {
        expect(AgentInfo.parse(j({'version': '1.0', k: 'x'})), isNotNull,
            reason: k);
      }
    });
  });

  group('TxtRecord.parse', () {
    test('reads the keys the agent announces', () {
      final t = TxtRecord.parse({
        'version': b('v1.9.2'),
        'build': b('2026-11-25-0930'),
        'deviceID': b(idA),
        'boxDeviceID': b(idB),
        'model': b('SoundTouch 20'),
        'friendlyName': b('Living room'),
        'path': b('/api'),
      });
      expect(t.deviceId, idA);
      expect(t.boxDeviceId, idB);
      expect(t.model, 'SoundTouch 20');
      expect(t.friendlyName, 'Living room');
      expect(t.version, 'v1.9.2');
      expect(t.build, '2026-11-25-0930');
      expect(t.ids, {idA, idB});
    });

    test('keys are case-insensitive, first value wins, MAC is an id', () {
      final t = TxtRecord.parse({
        'MAC': b('aa:bb:cc:dd:ee:01'),
        'DEVICEID': b(idB),
        'NAME': b('First'),
        'friendlyname': b('Second'),
      });
      expect(t.deviceId, idA);
      expect(t.friendlyName, 'First');
    });

    test('decodes UTF-8 names', () {
      final t = TxtRecord.parse({'friendlyName': b('Küche')});
      expect(t.friendlyName, 'Küche');
    });

    test('tolerates null values, empty maps, malformed UTF-8', () {
      expect(TxtRecord.parse(null).ids, isEmpty);
      expect(TxtRecord.parse({}).friendlyName, isEmpty);
      expect(TxtRecord.parse({'deviceID': null}).deviceId, isEmpty);
      final t = TxtRecord.parse({
        'friendlyName': Uint8List.fromList([0x4B, 0xFF, 0x65]),
      });
      expect(t.friendlyName, startsWith('K'));
    });

    test('boxDeviceID equal to deviceID collapses to one id', () {
      final t = TxtRecord.parse({'deviceID': b(idA), 'boxDeviceID': b(idA)});
      expect(t.ids, {idA});
    });
  });
}

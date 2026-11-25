import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:streborn_mobile/src/discovery/speaker.dart';
import 'package:streborn_mobile/src/discovery/speaker_store.dart';

import 'support/fakes.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('speakers and the last chosen one survive a restart', () async {
    final store = PrefsSpeakerStore();
    await store.saveSpeakers([
      Speaker(host: '192.0.2.10', port: 8888, ids: {idA}, name: 'Kitchen',
          lastSeen: DateTime.utc(2026, 11, 24)),
      Speaker(host: '192.0.2.11', port: 17008, ids: {idB}, name: 'Portable',
          lastSeen: DateTime.utc(2026, 11, 25)),
    ]);
    await store.saveLastChosen(
        Speaker(host: '192.0.2.11', port: 17008, ids: {idB}, name: 'Portable'));

    final again = PrefsSpeakerStore();
    final list = await again.loadSpeakers();
    expect(list.map((s) => s.name), ['Portable', 'Kitchen'],
        reason: 'most recently seen first');
    expect(list.every((s) => !s.verified), isTrue);
    expect(list.every((s) => s.sources.contains(DiscoverySource.lastKnown)), isTrue);
    final last = await again.loadLastChosen();
    expect(last!.ids, {idB});
    expect(last.port, 17008);
  });

  test('caps the list and survives garbage', () {
    final many = [
      for (var i = 1; i <= 40; i++)
        Speaker(host: '192.0.2.$i', port: 8888,
            lastSeen: DateTime.utc(2026, 11, 1).add(Duration(hours: i))),
    ];
    final decoded = PrefsSpeakerStore.decodeSpeakers(
        PrefsSpeakerStore.encodeSpeakers(many));
    expect(decoded, hasLength(PrefsSpeakerStore.maxRemembered));
    expect(decoded.first.host, '192.0.2.40');
    expect(PrefsSpeakerStore.decodeSpeakers('{not json'), isEmpty);
    expect(PrefsSpeakerStore.decodeSpeakers('{"a":1}'), isEmpty);
    expect(PrefsSpeakerStore.decodeSpeakers('[{"host":""},5]'), isEmpty);
  });
}

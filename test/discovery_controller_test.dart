import 'package:flutter_test/flutter_test.dart';
import 'package:streborn_mobile/src/discovery/address.dart';
import 'package:streborn_mobile/src/discovery/agent_info.dart';
import 'package:streborn_mobile/src/discovery/discovery_controller.dart';
import 'package:streborn_mobile/src/discovery/mdns.dart';
import 'package:streborn_mobile/src/discovery/prober.dart';
import 'package:streborn_mobile/src/discovery/registry.dart';
import 'package:streborn_mobile/src/discovery/speaker.dart';
import 'package:streborn_mobile/src/discovery/speaker_store.dart';
import 'package:streborn_mobile/src/discovery/stock.dart';
import 'package:streborn_mobile/src/platform/device_platform.dart';

import 'support/fakes.dart';

const ownAddress = '192.0.2.5';

class Rig {
  Rig({
    List<Speaker> remembered = const [],
    List<LocalAddress> locals = const [LocalAddress('wlan0', ownAddress)],
    DevicePlatform? platform,
  }) {
    store.speakers = remembered;
    controller = DiscoveryController(
      registry: SpeakerRegistry(),
      prober: Prober(client: lan.client()),
      mdns: mdns,
      store: store,
      localAddresses: () async => locals,
      mdnsFallbackDelay: const Duration(milliseconds: 100),
      mdnsWindow: const Duration(seconds: 5),
      persistDelay: const Duration(milliseconds: 10),
      requirePrivateLan: false,
      platform: platform,
    );
  }

  final lan = FakeLan();
  final mdns = FakeMdnsBrowser();
  final store = MemorySpeakerStore();
  late final DiscoveryController controller;

  List<Speaker> get speakers => controller.registry.speakers;

  /// Waits until nothing is in flight (or gives up after [max]).
  Future<void> settle({Duration max = const Duration(seconds: 10)}) async {
    final end = DateTime.now().add(max);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    while (controller.busy && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }
}

MdnsSighting sighting(String ip,
        {String type = strServiceType, int port = 8888, TxtRecord txt = TxtRecord.empty}) =>
    MdnsSighting(
        serviceType: type,
        instanceName: 'STR-EE0001',
        addresses: [ip],
        port: port,
        txt: txt);

void main() {
  test('browses both STR service types and the two stock ones', () async {
    final r = Rig();
    await r.controller.start();
    expect(r.mdns.lastTypes, [
      '_streborn._tcp',
      '_soundtouchstick._tcp',
      '_soundtouch._tcp',
      '_bose-soundtouch._tcp',
    ]);
    await r.controller.stop();
  });

  test('mDNS hit on the wrong port is still found, peers bring the rest', () async {
    final r = Rig();
    // A BCO speaker: announces 8888, reachable only on 17008.
    r.lan.agent('192.0.2.10:17008', agentVersion(name: 'Portable', deviceId: idA),
        peerList: [
          {'name': 'Bedroom', 'url': 'http://192.0.2.11:8888/', 'ip': '192.0.2.11'},
        ]);
    r.lan.agent('192.0.2.11:8888', agentVersion(name: 'Bedroom', deviceId: idB),
        peerList: [
          {'name': 'Portable', 'url': 'http://192.0.2.10:17008/', 'ip': '192.0.2.10'},
        ]);
    await r.controller.start();
    r.mdns.emit(sighting('192.0.2.10'));
    // The same agents again under the legacy type: no duplicates.
    r.mdns.emit(sighting('192.0.2.10', type: legacyStrServiceType));
    r.mdns.emit(sighting('192.0.2.11', type: legacyStrServiceType));
    await r.settle();

    expect(r.speakers.map((s) => s.name), ['Bedroom', 'Portable']);
    final portable = r.speakers.firstWhere((s) => s.name == 'Portable');
    expect(portable.port, 17008);
    expect(portable.sources, contains(DiscoverySource.mdns));
    final bedroom = r.speakers.firstWhere((s) => s.name == 'Bedroom');
    expect(bedroom.sources, contains(DiscoverySource.peer));
    // Something was verified, so no subnet sweep ran.
    expect(r.lan.asked('192.0.2.50'), isFalse);
    await r.controller.stop();
  });

  test('subnet sweep when mDNS finds nothing; skips foreign devices', () async {
    final r = Rig();
    r.lan.agent('192.0.2.23:17008', agentVersion(name: 'Office', deviceId: idC));
    r.lan.foreign('192.0.2.30:8888', '{"version":"3.0"}');
    await r.controller.start();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await r.settle(max: const Duration(seconds: 30));

    expect(r.speakers.map((s) => s.name), ['Office']);
    expect(r.speakers.single.sources, {DiscoverySource.scan});
    expect(r.lan.asked(ownAddress), isFalse);
    expect(r.lan.asked('192.0.2.0'), isFalse);
    expect(r.lan.asked('192.0.2.255'), isFalse);
    expect(r.lan.asked('192.0.2.254'), isTrue);
    await r.controller.stop();
  });

  test('refresh sweeps right away', () async {
    final r = Rig();
    r.lan.agent('192.0.2.200:8888', agentVersion(name: 'Garage', deviceId: idA));
    await r.controller.refresh();
    expect(r.controller.scanning, isTrue);
    await r.settle(max: const Duration(seconds: 30));
    expect(r.speakers.single.name, 'Garage');
    await r.controller.stop();
  });

  test('the sweep names stock speakers; the round ends with the guide',
      () async {
    final r = Rig();
    r.lan.stock('192.0.2.20', name: 'Living room', deviceId: 'AA:BB:CC:DD:EE:20');
    r.lan.stock('192.0.2.21', name: 'Kitchen', type: 'SoundTouch 20');
    await r.controller.start();
    expect(r.controller.showFirstRunGuide, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await r.settle(max: const Duration(seconds: 30));

    expect(r.speakers, isEmpty);
    expect(r.controller.roundDone, isTrue);
    expect(r.controller.showFirstRunGuide, isTrue);
    expect(r.controller.stockSpeakers.map((s) => s.displayName),
        ['Kitchen', 'Living room']);
    expect(r.controller.stockSpeakers.last.deviceId, 'AABBCCDDEE20');
    await r.controller.stop();
  });

  test('a speaker that answers as STR is never listed as stock', () async {
    final r = Rig();
    // An STR speaker: the firmware answers /info and the agent answers too.
    r.lan.agent('192.0.2.10:17008', agentVersion(name: 'Portable', deviceId: idA));
    r.lan.stock('192.0.2.10', name: 'Portable', deviceId: idA);
    r.lan.stock('192.0.2.11', name: 'Bedroom');
    await r.controller.start();
    // Both show up under the firmware's own service type first.
    r.mdns.emit(sighting('192.0.2.10', type: stockServiceType));
    r.mdns.emit(sighting('192.0.2.11', type: stockServiceType));
    await r.settle();

    expect(r.speakers.map((s) => s.name), ['Portable']);
    expect(r.speakers.single.port, 17008);
    expect(r.controller.stockSpeakers.map((s) => s.displayName), ['Bedroom']);
    expect(r.controller.showFirstRunGuide, isFalse);
    // Something was verified, so no sweep ran and :8090 was asked only of
    // the two sighted speakers.
    expect(r.lan.asked('192.0.2.50'), isFalse);
    await r.controller.stop();
  });

  test('a busy STR speaker that answers late is listed, not called stock',
      () async {
    final r = Rig();
    r.lan.agent('192.0.2.12:8888', agentVersion(name: 'Bath', deviceId: idC));
    r.lan.slow['192.0.2.12:8888'] = const Duration(milliseconds: 2500);
    r.lan.stock('192.0.2.12', name: 'Bath', deviceId: idC);
    await r.controller.start();
    r.mdns.emit(sighting('192.0.2.12', type: stockServiceType));
    await r.settle(max: const Duration(seconds: 20));

    expect(r.speakers.map((s) => s.name), ['Bath']);
    expect(r.controller.stockSpeakers, isEmpty);
    await r.controller.stop();
  });

  test('a silent speaker another STR speaker knows is not called stock',
      () async {
    final r = Rig();
    r.lan.agent('192.0.2.10:8888', agentVersion(name: 'Kitchen', deviceId: idA),
        peerList: [
          {'name': 'Bath', 'url': 'http://192.0.2.12:8888/', 'ip': '192.0.2.12', 'deviceID': idC, 'reachable': true},
        ]);
    // Its firmware answers, its agent does not.
    r.lan.stock('192.0.2.12', name: 'Bath', deviceId: idC);
    r.lan.stock('192.0.2.13', name: 'Attic', deviceId: idB);
    await r.controller.start();
    r.mdns.emit(sighting('192.0.2.10'));
    r.mdns.emit(sighting('192.0.2.12', type: stockServiceType));
    r.mdns.emit(sighting('192.0.2.13', type: stockServiceType));
    await r.settle(max: const Duration(seconds: 20));

    expect(r.speakers.map((s) => s.name), ['Kitchen']);
    expect(r.controller.stockSpeakers.map((s) => s.displayName), ['Attic']);
    await r.controller.stop();
  });

  test('a stock speaker found by id is dropped once the agent shows up',
      () async {
    final r = Rig();
    r.lan.stock('192.0.2.30', name: 'Office', deviceId: idB);
    await r.controller.start();
    r.mdns.emit(sighting('192.0.2.30', type: stockServiceType));
    await r.settle();
    expect(r.controller.stockSpeakers.single.displayName, 'Office');

    // The same speaker, now with STR, answers at another address.
    r.lan.agent('192.0.2.31:8888', agentVersion(name: 'Office', boxDeviceId: idB));
    await r.controller.addManual('192.0.2.31');
    expect(r.controller.stockSpeakers, isEmpty);
    await r.controller.stop();
  });

  test('StockInfo parses /info and refuses anything else', () {
    final ok = StockInfo.parse('<?xml version="1.0" encoding="UTF-8" ?>'
        '<info deviceID="aa:bb:cc:dd:ee:01"><name>Tom &amp; Jerry</name>'
        '<type>SoundTouch 10</type></info>');
    expect(ok, isNotNull);
    expect(ok!.name, 'Tom & Jerry');
    expect(ok.type, 'SoundTouch 10');
    expect(ok.deviceId, 'AABBCCDDEE01');
    expect(StockInfo.parse('<html><body>router</body></html>'), isNull);
    expect(StockInfo.parse('<info></info>'), isNull);
    expect(StockInfo.parse(''), isNull);
  });

  test('remembered speakers show at once, re-verify, and survive a moved address',
      () async {
    final r = Rig(remembered: [
      Speaker(host: '192.0.2.40', port: 8888, ids: {idA}, name: 'Kitchen',
          lastSeen: DateTime.utc(2026, 11, 20)),
    ]);
    // Kitchen moved to .41; .40 now belongs to another STR speaker.
    r.lan.agent('192.0.2.41:8888', agentVersion(name: 'Kitchen', deviceId: idA));
    r.lan.agent('192.0.2.40:8888', agentVersion(name: 'Hall', deviceId: idB));
    await r.controller.start();
    r.mdns.emit(sighting('192.0.2.41'));
    await r.settle();

    expect(r.speakers, hasLength(2));
    final kitchen = r.speakers.firstWhere((s) => s.ids.contains(idA));
    expect(kitchen.host, '192.0.2.41');
    expect(kitchen.verified, isTrue);
    final hall = r.speakers.firstWhere((s) => s.ids.contains(idB));
    expect(hall.host, '192.0.2.40');
    // Persisted.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(r.store.speakers.map((s) => s.host).toSet(), {'192.0.2.40', '192.0.2.41'});
    await r.controller.stop();
  });

  test('a remembered speaker that does not answer stays as last seen', () async {
    final r = Rig(remembered: [
      Speaker(host: '192.0.2.40', port: 8888, ids: {idA}, name: 'Kitchen',
          lastSeen: DateTime.utc(2026, 11, 20)),
    ]);
    await r.controller.start();
    expect(r.speakers.single.verified, isFalse);
    expect(r.speakers.single.name, 'Kitchen');
    await r.controller.stop();
  });

  test('stop ends mDNS and ignores late sightings', () async {
    final r = Rig();
    r.lan.agent('192.0.2.10:8888', agentVersion(name: 'Late', deviceId: idA));
    await r.controller.start();
    final before = r.mdns.stops;
    await r.controller.stop();
    expect(r.mdns.stops, before + 1);
    expect(r.controller.active, isFalse);
    r.mdns.emit(sighting('192.0.2.10'));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(r.speakers, isEmpty);
    expect(r.lan.requests, isEmpty, reason: 'nothing is probed after stop');
  });

  group('manual entry', () {
    test('invalid, not an agent, added', () async {
      final r = Rig();
      r.lan.agent('192.0.2.60:17008', agentVersion(name: 'Manual', deviceId: idA));
      r.lan.foreign('192.0.2.61:8888', '{"version":"1"}');

      expect((await r.controller.addManual('not an address')).outcome,
          ManualAddOutcome.invalidAddress);
      expect((await r.controller.addManual('192.0.2.61')).outcome,
          ManualAddOutcome.notAnAgent);
      final ok = await r.controller.addManual('http://192.0.2.60:17008/');
      expect(ok.outcome, ManualAddOutcome.added);
      expect(ok.speaker!.name, 'Manual');
      expect(ok.speaker!.sources, {DiscoverySource.manual});
      expect(r.store.speakers.single.host, '192.0.2.60');
    });

    test('an address without port finds the agent on 17008', () async {
      final r = Rig();
      r.lan.agent('192.0.2.60:17008', agentVersion(name: 'Manual', deviceId: idA));
      final ok = await r.controller.addManual('192.0.2.60');
      expect(ok.speaker!.port, 17008);
    });
  });

  test('verifyOne refuses a different speaker at the address', () async {
    final r = Rig();
    r.lan.agent('192.0.2.40:8888', agentVersion(name: 'Hall', deviceId: idB));
    final kitchen = Speaker(host: '192.0.2.40', port: 8888, ids: {idA});
    expect(await r.controller.verifyOne(kitchen), isNull);
    final hall = Speaker(host: '192.0.2.40', port: 8888, ids: {idB});
    expect((await r.controller.verifyOne(hall))!.verified, isTrue);
  });

  group('speakerAt (page switcher)', () {
    test('asks an unknown agent once and lists it', () async {
      final r = Rig();
      r.lan.agent('192.0.2.11:8888', agentVersion(name: 'Bedroom', deviceId: idB));
      final s = await r.controller.speakerAt('192.0.2.11', 8888);
      expect(s, isNotNull);
      expect(s!.name, 'Bedroom');
      expect(s.verified, isTrue);
      expect(r.speakers.map((x) => x.host), contains('192.0.2.11'));
      expect(r.lan.requests.where((q) => q.endsWith('/api/agent/version')),
          hasLength(1));
    });

    test('answers a verified speaker without asking it', () async {
      final r = Rig();
      r.lan.agent('192.0.2.11:8888', agentVersion(name: 'Bedroom', deviceId: idB));
      await r.controller.speakerAt('192.0.2.11', 8888);
      r.lan.requests.clear();
      final s = await r.controller.speakerAt('192.0.2.11', 8888);
      expect(s!.name, 'Bedroom');
      expect(r.lan.requests, isEmpty);
    });

    test('is null for a silent address nobody knows', () async {
      final r = Rig();
      expect(await r.controller.speakerAt('192.0.2.99', 8888), isNull);
    });
  });

  test('two starts at once make one run, and a stop wins over a start', () async {
    // Back from the Wi-Fi settings: the app is shown and Wi-Fi is back.
    final r = Rig();
    await Future.wait([r.controller.start(), r.controller.start()]);
    expect(r.mdns.starts, 1);
    expect(r.controller.active, isTrue);
    await Future.wait([r.controller.start(), r.controller.stop()]);
    expect(r.mdns.starts, 1);
    expect(r.controller.active, isFalse);
  });

  group('network state', () {
    test('no home network still ends with the guide, flagged', () async {
      final r = Rig(locals: const [LocalAddress('pdp_ip0', '198.51.100.7')]);
      await r.controller.start();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await r.settle();
      expect(r.controller.noLanAddress, isTrue);
      expect(r.controller.showFirstRunGuide, isTrue);
      await r.controller.stop();
    });

    test('a VPN interface is noticed', () async {
      final r = Rig(locals: const [
        LocalAddress('wlan0', ownAddress),
        LocalAddress('tun0', '10.8.0.2'),
      ]);
      await r.controller.start();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await r.settle(max: const Duration(seconds: 30));
      expect(r.controller.vpnActive, isTrue);
      await r.controller.stop();
    });

    test('refused local network access: hint instead of the guide', () async {
      final p = StaticDevicePlatform(DeviceKind.iphone);
      final r = Rig(platform: p);
      await r.controller.start();
      expect(p.checksStarted, 1);
      p.report(LocalNetworkAccess.denied);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await r.settle(max: const Duration(seconds: 30));
      expect(r.controller.localNetworkDenied, isTrue);
      expect(r.controller.showFirstRunGuide, isFalse);
      await r.controller.stop();
      expect(p.checksStopped, 1);
    });

    test('allowing local network access restarts discovery once', () async {
      final p = StaticDevicePlatform(DeviceKind.iphone);
      final r = Rig(platform: p);
      await r.controller.start();
      expect(r.mdns.starts, 1);
      p.report(LocalNetworkAccess.denied);
      await Future<void>.delayed(Duration.zero);
      p.report(LocalNetworkAccess.granted);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(r.controller.localNetworkDenied, isFalse);
      expect(r.mdns.starts, 2);
      // A second "granted" (results arriving) does not start a third run.
      p.report(LocalNetworkAccess.granted);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(r.mdns.starts, 2);
      await r.controller.stop();
    });

    test('the alternative stock service type is browsed and handled',
        () async {
      final r = Rig();
      r.lan.stock('192.0.2.30', name: 'Office');
      await r.controller.start();
      expect(r.mdns.lastTypes, contains('_bose-soundtouch._tcp'));
      r.mdns.emit(sighting('192.0.2.30', type: altStockServiceType));
      await r.settle();
      expect(r.controller.stockSpeakers.map((s) => s.displayName), ['Office']);
      await r.controller.stop();
    });
  });
}

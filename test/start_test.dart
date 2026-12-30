import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streborn_mobile/src/app.dart';
import 'package:streborn_mobile/src/discovery/prober.dart';
import 'package:streborn_mobile/src/discovery/speaker.dart';
import 'package:streborn_mobile/src/discovery/speaker_store.dart';
import 'package:streborn_mobile/src/discovery/stereo_pair.dart';
import 'package:streborn_mobile/src/platform/device_platform.dart';
import 'package:streborn_mobile/src/ui/speaker_screen.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'discovery_controller_test.dart' show sighting;
import 'speaker_screen_test.dart' show FakeWebViewPlatform;
import 'support/fakes.dart';

class _SlowToStop extends FakeMdnsBrowser {
  @override
  Future<void> stop() async {
    await super.stop();
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }
}

/// What the app shows first: the list, or the page of the only speaker.
void main() {
  final day = DateTime.utc(2026, 11, 20);
  Speaker kitchen({DateTime? seen}) => Speaker(
      host: '192.0.2.10', port: 8888, ids: {idA}, name: 'Kitchen',
      lastSeen: seen ?? day);
  Speaker hall({DateTime? seen}) => Speaker(
      host: '192.0.2.11', port: 8888, ids: {idB}, name: 'Hall',
      lastSeen: seen ?? day);
  final kitchenAnswer = agentVersion(name: 'Kitchen', deviceId: idA);
  final hallAnswer = agentVersion(name: 'Hall', deviceId: idB);

  setUp(() => WebViewPlatform.instance = FakeWebViewPlatform());

  Future<void> wait(WidgetTester tester, int ms) async {
    for (var i = 0; i < ms; i += 50) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  late MemorySpeakerStore store;
  Future<FakeMdnsBrowser> pumpApp(WidgetTester tester, FakeLan lan,
      {List<Speaker> known = const [],
      Speaker? last,
      DevicePlatform? platform,
      FakeMdnsBrowser? mdns}) async {
    mdns ??= FakeMdnsBrowser();
    store = MemorySpeakerStore()
      ..speakers = known
      ..lastChosen = last;
    await tester.pumpWidget(StRebornApp(
      services: AppServices(
        mdns: mdns,
        prober: Prober(client: lan.client()),
        store: store,
        localAddresses: () async => const [],
        requirePrivateLan: false,
        platform: platform,
      ),
    ));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
    return mdns;
  }

  final page = find.byType(SpeakerScreen);
  String opened(WidgetTester tester) =>
      tester.widget<SpeakerScreen>(page).speaker.name;

  FakeLan both() => FakeLan()
    ..agent('192.0.2.10:8888', kitchenAnswer)
    ..agent('192.0.2.11:8888', hallAnswer);

  for (final kind in [DeviceKind.android, DeviceKind.tv]) {
    testWidgets('two speakers on a ${kind.name}: the app starts in the list',
        (tester) async {
      await pumpApp(tester, both(),
          known: [kitchen(), hall()],
          last: kitchen(),
          platform: StaticDevicePlatform(kind));
      await wait(tester, 10000);
      expect(page, findsNothing);
      expect(find.text('Kitchen'), findsOneWidget);
      expect(find.text('Hall'), findsOneWidget);

      // A tap still opens one, and that one is remembered.
      await tester.tap(find.text('Hall'));
      await wait(tester, 500);
      expect(opened(tester), 'Hall');
      expect(store.lastChosen?.name, 'Hall');
    });
  }

  testWidgets('the other speaker is only remembered: the list', (tester) async {
    await pumpApp(tester, FakeLan()..agent('192.0.2.10:8888', kitchenAnswer),
        known: [kitchen(), hall()], last: kitchen());
    await wait(tester, 10000);
    expect(page, findsNothing);
  });

  testWidgets('the only speaker opens within a second', (tester) async {
    await pumpApp(tester, FakeLan()..agent('192.0.2.10:8888', kitchenAnswer),
        known: [kitchen()], last: kitchen());
    await wait(tester, 900);
    expect(opened(tester), 'Kitchen');
  });

  testWidgets('a speaker never opened before waits for the tap',
      (tester) async {
    await pumpApp(tester, FakeLan()..agent('192.0.2.10:8888', kitchenAnswer),
        known: [kitchen()]);
    await wait(tester, 10000);
    expect(page, findsNothing);
  });

  testWidgets('the only speaker answers after the window: the list stays',
      (tester) async {
    final lan = FakeLan();
    final mdns = await pumpApp(tester, lan, known: [kitchen()], last: kitchen());
    await wait(tester, 9000);
    lan.agent('192.0.2.12:8888', kitchenAnswer);
    mdns.emit(sighting('192.0.2.12'));
    await wait(tester, 2000);
    expect(find.textContaining('192.0.2.12'), findsOneWidget);
    expect(page, findsNothing);
  });

  testWidgets('a new second speaker, named by the first, keeps the list',
      (tester) async {
    final lan = FakeLan()
      ..agent('192.0.2.10:8888', kitchenAnswer, peerList: [
        {'name': 'Hall', 'url': 'http://192.0.2.11:8888/', 'ip': '192.0.2.11'},
      ])
      ..agent('192.0.2.11:8888', hallAnswer)
      ..slow['192.0.2.11:8888'] = const Duration(milliseconds: 200);
    await pumpApp(tester, lan, known: [kitchen()], last: kitchen());
    await wait(tester, 10000);
    expect(page, findsNothing);
    expect(find.text('Hall'), findsOneWidget);
  });

  testWidgets('a new second speaker over mDNS keeps the list', (tester) async {
    final lan = both()
      ..slow['192.0.2.10:8888'] = const Duration(milliseconds: 800);
    final mdns = await pumpApp(tester, lan, known: [kitchen()], last: kitchen());
    await wait(tester, 1000);
    mdns.emit(sighting('192.0.2.11'));
    await wait(tester, 9000);
    expect(page, findsNothing);
    expect(find.text('Hall'), findsOneWidget);
  });

  testWidgets('a named second speaker that answers slowly keeps the list',
      (tester) async {
    final lan = FakeLan()
      ..agent('192.0.2.10:8888', kitchenAnswer, peerList: [
        {'name': 'Hall', 'url': 'http://192.0.2.11:8888/', 'ip': '192.0.2.11'},
      ])
      ..agent('192.0.2.11:8888', hallAnswer)
      ..slow['192.0.2.11:8888'] = const Duration(milliseconds: 1400);
    await pumpApp(tester, lan, known: [kitchen()], last: kitchen());
    await wait(tester, 10000);
    expect(page, findsNothing);
    expect(find.text('Hall'), findsOneWidget);
  });

  testWidgets('long unseen, but still there and slow: the list',
      (tester) async {
    final lan = both()
      ..slow['192.0.2.11:8888'] = const Duration(milliseconds: 1400);
    await pumpApp(tester, lan,
        known: [
          kitchen(),
          hall(seen: day.subtract(const Duration(days: 40))),
        ],
        last: kitchen());
    await wait(tester, 10000);
    expect(page, findsNothing);
  });

  testWidgets('a named speaker that never answers holds up only for a moment',
      (tester) async {
    final lan = FakeLan()
      ..agent('192.0.2.10:8888', kitchenAnswer, peerList: [
        {'name': 'Hall', 'url': 'http://192.0.2.11:8888/', 'ip': '192.0.2.11'},
      ])
      ..agent('192.0.2.11:8888', hallAnswer)
      ..slow['192.0.2.11:8888'] = const Duration(seconds: 20);
    await pumpApp(tester, lan, known: [kitchen()], last: kitchen());
    await wait(tester, 1500);
    expect(page, findsNothing);
    await wait(tester, 1000);
    expect(opened(tester), 'Kitchen');
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('two quick taps open one page', (tester) async {
    await pumpApp(tester, both(),
        known: [kitchen(), hall()],
        last: kitchen(),
        mdns: _SlowToStop());
    await wait(tester, 1000);
    await tester.tap(find.text('Hall'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Kitchen'));
    await wait(tester, 1500);
    expect(find.byType(SpeakerScreen, skipOffstage: false), findsOneWidget);
    expect(opened(tester), 'Hall');
  });

  testWidgets('a speaker without STR is no second one', (tester) async {
    final lan = FakeLan()
      ..agent('192.0.2.10:8888', kitchenAnswer)
      ..slow['192.0.2.10:8888'] = const Duration(milliseconds: 300)
      ..stock('192.0.2.21', name: 'Living room');
    final mdns = await pumpApp(tester, lan, known: [kitchen()], last: kitchen());
    await wait(tester, 100);
    mdns.emit(sighting('192.0.2.21', type: '_soundtouch._tcp'));
    await wait(tester, 1400);
    expect(opened(tester), 'Kitchen');
  });

  testWidgets('a speaker gone for good does not count for ever',
      (tester) async {
    await pumpApp(tester, FakeLan()..agent('192.0.2.10:8888', kitchenAnswer),
        known: [
          kitchen(),
          hall(seen: day.subtract(const Duration(days: 40))),
        ],
        last: hall(seen: day.subtract(const Duration(days: 40))));
    await wait(tester, 1000);
    expect(opened(tester), 'Kitchen');
  });

  testWidgets('back after a long time, the speaker counts again',
      (tester) async {
    await pumpApp(tester, both(),
        known: [
          kitchen(),
          hall(seen: day.subtract(const Duration(days: 40))),
        ],
        last: kitchen());
    await wait(tester, 10000);
    expect(page, findsNothing);
  });

  Map<String, Object?> zone() => {
        'members': <Object?>[],
        'stereo': {
          'id': '1',
          'name': '',
          'masterDeviceID': idB,
          'status': 'GROUP_OK',
          'members': [
            {'deviceID': idA, 'ip': '192.0.2.10', 'role': 'LEFT'},
            {'deviceID': idB, 'ip': '192.0.2.11', 'role': 'RIGHT'},
          ],
        },
      };
  const pair = StereoPair(name: '', masterId: idB, memberIds: {idA, idB});

  testWidgets('a stereo pair is one speaker and opens, the leading half',
      (tester) async {
    final lan = both()
      ..zones['192.0.2.10:8888'] = zone()
      ..zones['192.0.2.11:8888'] = zone();
    await pumpApp(tester, lan,
        known: [
          kitchen()..rememberedPair = pair,
          hall()..rememberedPair = pair,
        ],
        last: kitchen());
    await wait(tester, 1000);
    expect(opened(tester), 'Hall');
  });

  testWidgets('a pair made since the last start is one speaker too',
      (tester) async {
    final lan = both()
      ..zones['192.0.2.10:8888'] = zone()
      ..zones['192.0.2.11:8888'] = zone();
    await pumpApp(tester, lan, known: [kitchen(), hall()], last: kitchen());
    await wait(tester, 1000);
    expect(opened(tester), 'Hall');
  });

  testWidgets('a pair taken apart since the last start is two speakers',
      (tester) async {
    final apart = {'members': <Object?>[]};
    final lan = both()
      ..zones['192.0.2.10:8888'] = apart
      ..zones['192.0.2.11:8888'] = apart;
    await pumpApp(tester, lan,
        known: [
          kitchen()..rememberedPair = pair,
          hall()..rememberedPair = pair,
        ],
        last: kitchen());
    await wait(tester, 10000);
    expect(page, findsNothing);
  });

  testWidgets('a stereo pair and another speaker: the list', (tester) async {
    final lan = both()
      ..zones['192.0.2.10:8888'] = zone()
      ..zones['192.0.2.11:8888'] = zone();
    await pumpApp(tester, lan,
        known: [
          kitchen()..rememberedPair = pair,
          hall()..rememberedPair = pair,
          Speaker(
              host: '192.0.2.12', port: 8888, ids: {idC},
              name: 'Den', lastSeen: day),
        ],
        last: kitchen());
    await wait(tester, 10000);
    expect(page, findsNothing);
  });

  testWidgets('Wi-Fi comes back with two speakers and no tap: the list',
      (tester) async {
    final lan = FakeLan();
    final p = StaticDevicePlatform()..links = const [];
    await pumpApp(tester, lan,
        known: [kitchen(), hall()], last: kitchen(), platform: p);
    await wait(tester, 500);
    lan
      ..agent('192.0.2.10:8888', kitchenAnswer)
      ..agent('192.0.2.11:8888', hallAnswer);
    p.changeNetworks(const [NetworkLink(NetworkKind.wifi, 'wlan0')]);
    await wait(tester, 10000);
    expect(page, findsNothing);
    expect(find.byIcon(Icons.chevron_right), findsNWidgets(2));
  });

  void background(WidgetTester tester) {
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  }

  void foreground(WidgetTester tester) {
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  }

  testWidgets('back from the background an open page stays open',
      (tester) async {
    await pumpApp(tester, both(), known: [kitchen(), hall()], last: kitchen());
    await wait(tester, 500);
    await tester.tap(find.text('Hall'));
    await wait(tester, 500);
    background(tester);
    await tester.pump(const Duration(hours: 1));
    foreground(tester);
    await wait(tester, 2000);
    expect(opened(tester), 'Hall');
  });

  testWidgets('nothing opens while the app is in the background',
      (tester) async {
    await pumpApp(tester, FakeLan()..agent('192.0.2.10:8888', kitchenAnswer),
        known: [kitchen()], last: kitchen());
    await wait(tester, 200);
    background(tester);
    await wait(tester, 2000);
    expect(page, findsNothing);
    foreground(tester);
    await wait(tester, 1000);
    expect(opened(tester), 'Kitchen');
  });
}

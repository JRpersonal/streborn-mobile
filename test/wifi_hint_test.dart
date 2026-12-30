import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streborn_mobile/src/app.dart';
import 'package:streborn_mobile/src/discovery/mdns.dart';
import 'package:streborn_mobile/src/discovery/prober.dart';
import 'package:streborn_mobile/src/discovery/speaker.dart';
import 'package:streborn_mobile/src/discovery/speaker_store.dart';
import 'package:streborn_mobile/src/platform/device_platform.dart';
import 'package:streborn_mobile/src/ui/speaker_screen.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'speaker_screen_test.dart' show FakeWebViewPlatform;
import 'support/fakes.dart';

const wifi = [NetworkLink(NetworkKind.wifi, 'wlan0')];
const mobile = [NetworkLink(NetworkKind.mobile, 'rmnet_data0')];

void main() {
  final kitchen = Speaker(
      host: '192.0.2.10', port: 8888, ids: {idA}, name: 'Kitchen',
      lastSeen: DateTime.utc(2026, 11, 20));
  final hall = Speaker(
      host: '192.0.2.11', port: 8888, ids: {idB}, name: 'Hall',
      lastSeen: DateTime.utc(2026, 11, 20));
  final hint = find.text('This phone is not on Wi-Fi');

  setUp(() => WebViewPlatform.instance = FakeWebViewPlatform());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// [lan] answers only when the test puts speakers on it.
  Future<FakeMdnsBrowser> pumpApp(
      WidgetTester tester, FakeLan lan, StaticDevicePlatform platform,
      {List<Speaker> known = const [], Speaker? last}) async {
    final mdns = FakeMdnsBrowser();
    await tester.pumpWidget(StRebornApp(
      services: AppServices(
        mdns: mdns,
        prober: Prober(client: lan.client()),
        store: MemorySpeakerStore()
          ..speakers = known
          ..lastChosen = last,
        localAddresses: () async => const [],
        requirePrivateLan: false,
        platform: platform,
      ),
    ));
    await settle(tester);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
    return mdns;
  }

  testWidgets('no speaker known: the hint instead of the search', (
    tester,
  ) async {
    final p = StaticDevicePlatform()..links = mobile;
    final mdns = await pumpApp(tester, FakeLan(), p);
    expect(hint, findsOneWidget);
    expect(find.textContaining('or connect to your home by VPN'), findsOneWidget);
    expect(find.text('Looking for speakers…'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.tap(find.text('Wi-Fi settings'));
    expect(p.wifiSettingsOpened, 1);

    // The first-run guide keeps it, instead of its own network note.
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(find.text("STR isn't on your speaker yet?"), findsOneWidget);
    expect(hint, findsOneWidget);
    expect(find.textContaining('not on a home network'), findsNothing);

    // Wi-Fi is back: a new search, without a restart or a tap.
    p.changeNetworks(wifi);
    await settle(tester);
    expect(hint, findsNothing);
    expect(mdns.starts, 2);
    expect(find.text('Looking for speakers…'), findsOneWidget);
  });

  testWidgets('the last speaker opens once Wi-Fi is back, however late', (
    tester,
  ) async {
    final lan = FakeLan();
    final p = StaticDevicePlatform()..links = const [];
    await pumpApp(tester, lan, p, known: [kitchen], last: kitchen);
    expect(hint, findsOneWidget);
    expect(find.text('Kitchen'), findsOneWidget);
    await tester.pump(const Duration(minutes: 2));
    lan.agent('192.0.2.10:8888', agentVersion(name: 'Kitchen', deviceId: idA));
    p.changeNetworks(wifi);
    await settle(tester);
    expect(find.byType(SpeakerScreen), findsOneWidget);
  });

  testWidgets('a tap says it is the Wi-Fi, and that speaker opens later', (
    tester,
  ) async {
    final lan = FakeLan();
    final p = StaticDevicePlatform()..links = mobile;
    await pumpApp(tester, lan, p, known: [kitchen, hall], last: kitchen);
    await tester.tap(find.text('Hall'));
    await settle(tester);
    expect(find.textContaining('is not answering'), findsNothing);
    expect(find.textContaining('Checking'), findsNothing);
    expect(find.descendant(of: find.byType(SnackBar), matching: hint),
        findsOneWidget);
    await tester.tap(find.descendant(
        of: find.byType(SnackBar), matching: find.text('Wi-Fi settings')));
    expect(p.wifiSettingsOpened, 1);

    lan
      ..agent('192.0.2.10:8888', agentVersion(name: 'Kitchen', deviceId: idA))
      ..agent('192.0.2.11:8888', agentVersion(name: 'Hall', deviceId: idB));
    p.changeNetworks(wifi);
    await settle(tester);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.widget<SpeakerScreen>(find.byType(SpeakerScreen)).speaker.name,
        'Hall');
  });

  testWidgets('Android checks the new Wi-Fi first: the speaker opens after that',
      (tester) async {
    final lan = FakeLan();
    final p = StaticDevicePlatform()..links = mobile;
    await pumpApp(tester, lan, p, known: [kitchen], last: kitchen);
    p.changeNetworks(const [
      NetworkLink(NetworkKind.mobile, 'rmnet_data0', true),
      NetworkLink(NetworkKind.wifi, 'wlan0', false),
    ]);
    await settle(tester);
    expect(hint, findsNothing);
    // Longer than the last speaker may open by itself after a start.
    await tester.pump(const Duration(seconds: 12));
    await settle(tester);
    expect(find.byType(SpeakerScreen), findsNothing);

    lan.agent('192.0.2.10:8888', agentVersion(name: 'Kitchen', deviceId: idA));
    p.changeNetworks(const [
      NetworkLink(NetworkKind.mobile, 'rmnet_data0', false),
      NetworkLink(NetworkKind.wifi, 'wlan0', true),
    ]);
    await settle(tester);
    expect(find.byType(SpeakerScreen), findsOneWidget);
  });

  testWidgets('of two speakers tapped the last one opens', (tester) async {
    final lan = FakeLan();
    final p = StaticDevicePlatform()..links = mobile;
    await pumpApp(tester, lan, p, known: [kitchen, hall]);
    lan
      ..agent('192.0.2.10:8888', agentVersion(name: 'Kitchen', deviceId: idA))
      ..agent('192.0.2.11:8888', agentVersion(name: 'Hall', deviceId: idB))
      ..slow['192.0.2.10:8888'] = const Duration(milliseconds: 300)
      ..slow['192.0.2.11:8888'] = const Duration(milliseconds: 600);
    await tester.tap(find.text('Kitchen'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Hall'));
    await settle(tester);
    expect(tester.widget<SpeakerScreen>(find.byType(SpeakerScreen)).speaker.name,
        'Hall');
  });

  testWidgets('a pull to refresh looks at the networks again', (tester) async {
    final p = StaticDevicePlatform()..links = mobile;
    await pumpApp(tester, FakeLan(), p, known: [kitchen]);
    expect(hint, findsOneWidget);
    p.links = wifi; // nobody reports it
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    expect(hint, findsNothing);
  });

  testWidgets('a speaker that answers anyway is never held up', (tester) async {
    final lan = FakeLan()
      ..agent('192.0.2.10:8888', agentVersion(name: 'Kitchen', deviceId: idA));
    final p = StaticDevicePlatform()..links = mobile;
    await pumpApp(tester, lan, p, known: [kitchen]);
    expect(hint, findsNothing);
    await tester.tap(find.text('Kitchen'));
    await settle(tester);
    expect(find.byType(SpeakerScreen), findsOneWidget);
  });

  for (final (name, links) in <(String, List<NetworkLink>?)>[
    ('a VPN over mobile data', [...mobile, NetworkLink(NetworkKind.vpn, 'tun0')]),
    ('a VPN over Wi-Fi', [...wifi, NetworkLink(NetworkKind.vpn, 'tun0')]),
    ('an unknown state', null),
  ]) {
    testWidgets('$name: no hint, a silent speaker is a silent speaker', (
      tester,
    ) async {
      final p = StaticDevicePlatform()..links = links;
      await pumpApp(tester, FakeLan(), p, known: [kitchen]);
      expect(hint, findsNothing);
      await tester.tap(find.text('Kitchen'));
      await settle(tester);
      expect(find.textContaining('Kitchen is not answering'), findsOneWidget);
    });
  }

  testWidgets('Wi-Fi goes while the list is open, and the app asks again when '
      'it is back in front', (tester) async {
    final lan = FakeLan()
      ..agent('192.0.2.10:8888', agentVersion(name: 'Kitchen', deviceId: idA));
    final p = StaticDevicePlatform()..links = wifi;
    await pumpApp(tester, lan, p, known: [kitchen]);
    expect(hint, findsNothing);
    lan.agents.clear();
    p.changeNetworks(mobile);
    await settle(tester);
    expect(hint, findsOneWidget);

    p.links = wifi; // nobody reports it
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(hint, findsNothing);
  });

  group('a Wi-Fi that waits for a sign-in', () {
    const portal = [
      NetworkLink(NetworkKind.mobile, 'rmnet_data0', true),
      NetworkLink(NetworkKind.wifi, 'wlan0', false, true),
    ];
    final signIn = find.text('This Wi-Fi is waiting for you to sign in');

    testWidgets('says so while the search goes on, and goes after the sign-in',
        (tester) async {
      final p = StaticDevicePlatform()..links = portal;
      final mdns = await pumpApp(tester, FakeLan(), p);
      expect(signIn, findsOneWidget);
      expect(hint, findsNothing);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('Looking for speakers…'), findsNothing);
      await tester.tap(find.text('Wi-Fi settings'));
      expect(p.wifiSettingsOpened, 1);

      // The guide keeps it, with its own ways on.
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
      expect(find.text("STR isn't on your speaker yet?"), findsOneWidget);
      expect(signIn, findsOneWidget);

      p.changeNetworks(wifi);
      await settle(tester);
      expect(signIn, findsNothing);
      expect(mdns.starts, 2);
    });

    testWidgets('the search starts again after the sign-in, also when the '
        'traffic went over that Wi-Fi all along', (tester) async {
      final p = StaticDevicePlatform()
        ..links = const [NetworkLink(NetworkKind.wifi, 'wlan0', true, true)];
      final mdns = await pumpApp(tester, FakeLan(), p);
      expect(signIn, findsOneWidget);
      expect(mdns.starts, 1);
      p.changeNetworks(const [NetworkLink(NetworkKind.wifi, 'wlan0', true)]);
      await settle(tester);
      expect(signIn, findsNothing);
      expect(mdns.starts, 2);
    });

    testWidgets('at home during an outage: the known speaker opens, no hint',
        (tester) async {
      final lan = FakeLan()
        ..agent('192.0.2.10:8888', agentVersion(name: 'Kitchen', deviceId: idA))
        // Still being asked when pumpApp returns, after a second.
        ..slow['192.0.2.10:8888'] = const Duration(milliseconds: 1300);
      final p = StaticDevicePlatform()..links = portal;
      await pumpApp(tester, lan, p, known: [kitchen, hall]);
      for (var i = 0; i < 30; i++) {
        expect(signIn, findsNothing);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(find.text('Kitchen'));
      await settle(tester);
      expect(find.byType(SpeakerScreen), findsOneWidget);
    });

    testWidgets('a speaker found later takes the hint away', (tester) async {
      final lan = FakeLan();
      final p = StaticDevicePlatform()..links = portal;
      await pumpApp(tester, lan, p);
      expect(signIn, findsOneWidget);
      lan.agent('192.0.2.10:8888', agentVersion(name: 'Kitchen', deviceId: idA));
      await tester.tap(find.text('Add speaker'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), '192.0.2.30');
      await tester.tap(find.text('Add'));
      await settle(tester);
      expect(find.descendant(of: find.byType(AlertDialog), matching: signIn),
          findsOneWidget);
      await tester.enterText(find.byType(TextField), '192.0.2.10');
      await tester.tap(find.text('Add'));
      await settle(tester);
      await tester.tap(find.byIcon(Icons.arrow_back));
      await settle(tester);
      expect(find.text('Kitchen'), findsOneWidget);
      expect(signIn, findsNothing);
    });

    testWidgets('a speaker without STR is a home too', (tester) async {
      final lan = FakeLan()..stock('192.0.2.51', name: 'Office');
      final p = StaticDevicePlatform()..links = portal;
      final mdns = await pumpApp(tester, lan, p);
      expect(signIn, findsOneWidget);
      mdns.emit(const MdnsSighting(
          serviceType: '_soundtouch._tcp',
          instanceName: 'Office',
          addresses: ['192.0.2.51'],
          port: 8090));
      await tester.pump(const Duration(seconds: 8));
      await settle(tester);
      expect(signIn, findsNothing);
    });

    testWidgets('known speakers stay on the list, and a tap names the reason',
        (tester) async {
      final p = StaticDevicePlatform()..links = portal;
      await pumpApp(tester, FakeLan(), p, known: [kitchen, hall]);
      expect(signIn, findsOneWidget);
      await tester.tap(find.text('Kitchen'));
      await settle(tester);
      expect(find.descendant(of: find.byType(SnackBar), matching: signIn),
          findsOneWidget);
    });

    for (final (name, links) in <(String, List<NetworkLink>)>[
      ('a VPN', [...portal, NetworkLink(NetworkKind.vpn, 'tun0')]),
      ('a cable', [...portal, NetworkLink(NetworkKind.wired, 'eth0')]),
      ('a second Wi-Fi', [...portal, NetworkLink(NetworkKind.wifi, 'wlan1')]),
    ]) {
      testWidgets('no hint with $name beside it', (tester) async {
        final p = StaticDevicePlatform()..links = links;
        await pumpApp(tester, FakeLan(), p);
        expect(signIn, findsNothing);
      });
    }
  });

  for (final kind in [DeviceKind.iphone, DeviceKind.ipad, DeviceKind.mac]) {
    testWidgets('no button on an Apple ${kind.name}', (tester) async {
      final p = StaticDevicePlatform(kind)..links = const [];
      await pumpApp(tester, FakeLan(), p);
      if (kind == DeviceKind.mac) {
        expect(find.text('This Mac is not connected to a network'), findsOneWidget);
        expect(find.textContaining('Wi-Fi'), findsNothing);
      } else {
        expect(find.textContaining('(Settings > Wi-Fi)'), findsOneWidget);
      }
      expect(find.byIcon(Icons.settings_outlined), findsNothing);
    });
  }

  testWidgets('a TV asks for its network, not for Wi-Fi', (tester) async {
    final p = StaticDevicePlatform(DeviceKind.tv)..links = const [];
    await pumpApp(tester, FakeLan(), p);
    expect(find.text('This TV is not connected to a network'), findsOneWidget);
    expect(find.textContaining('Wi-Fi'), findsNothing);
    await tester.tap(find.text('Open Settings'));
    expect(p.wifiSettingsOpened, 1);
  });

  testWidgets('adding by address without Wi-Fi names the reason', (
    tester,
  ) async {
    final p = StaticDevicePlatform()..links = mobile;
    await pumpApp(tester, FakeLan(), p, known: [kitchen]);
    await tester.tap(find.text('Add speaker'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), '192.0.2.30');
    await tester.tap(find.text('Add'));
    await settle(tester);
    expect(find.descendant(of: find.byType(AlertDialog), matching: hint),
        findsOneWidget);
  });
}

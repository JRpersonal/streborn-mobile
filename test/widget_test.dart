import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streborn_mobile/src/app.dart';
import 'package:streborn_mobile/src/discovery/address.dart';
import 'package:streborn_mobile/src/discovery/prober.dart';
import 'package:streborn_mobile/src/discovery/speaker_store.dart';
import 'package:streborn_mobile/src/discovery/stock.dart';
import 'package:streborn_mobile/src/platform/device_platform.dart';

import 'discovery_controller_test.dart' show sighting;
import 'support/fakes.dart';

void main() {
  Future<FakeMdnsBrowser> pumpApp(WidgetTester tester, FakeLan lan,
      {bool onWifi = false,
      List<LocalAddress> extra = const [],
      DevicePlatform? platform}) async {
    final mdns = FakeMdnsBrowser();
    await tester.pumpWidget(StRebornApp(
      services: AppServices(
        mdns: mdns,
        prober: Prober(client: lan.client()),
        store: MemorySpeakerStore(),
        // On Wi-Fi: a documentation /24, so the sweep runs against FakeLan.
        localAddresses: () async => [
          if (onWifi) const LocalAddress('wlan0', '192.0.2.5'),
          ...extra,
        ],
        requirePrivateLan: false,
        platform: platform,
      ),
    ));
    // Let the list screen load the (empty) memory and start discovery.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    return mdns;
  }

  testWidgets('a speaker found over mDNS shows with name, model, address',
      (tester) async {
    final lan = FakeLan()
      ..agent('192.0.2.10:8888', agentVersion(name: 'Kitchen', deviceId: idA));
    final mdns = await pumpApp(tester, lan);
    expect(find.text('Speakers'), findsOneWidget);

    mdns.emit(sighting('192.0.2.10'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }

    expect(find.text('Kitchen'), findsOneWidget);
    expect(find.textContaining('SoundTouch 10 · 192.0.2.10:8888'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('empty list explains, About carries the legal notice',
      (tester) async {
    await pumpApp(tester, FakeLan(), onWifi: true);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Looking for speakers…'), findsOneWidget);
    expect(find.textContaining('same Wi-Fi as your speakers'), findsOneWidget);
    expect(find.byIcon(Icons.add), findsOneWidget);

    await tester.tap(find.byIcon(Icons.info_outline));
    await tester.pumpAndSettle();
    expect(find.textContaining('registered trademarks of Bose Corporation'),
        findsOneWidget);
    expect(find.textContaining('not affiliated with, endorsed by, or authorized by Bose'),
        findsOneWidget);
    await tester.scrollUntilVisible(find.text('Send feedback by mail'), 100);
    await tester.scrollUntilVisible(find.text('st-reborn.de'), 100);
    expect(find.text('st-reborn.de'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('background stops discovery, foreground starts one run',
      (tester) async {
    final mdns = await pumpApp(tester, FakeLan());
    expect(mdns.starts, 1);
    final stopsBefore = mdns.stops;

    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(milliseconds: 50));
    expect(mdns.stops, greaterThan(stopsBefore));

    // Hours in the background: nothing runs, nothing restarts on its own.
    await tester.pump(const Duration(hours: 3));
    expect(mdns.starts, 1);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 50));
    expect(mdns.starts, 2);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  /// Lets the 4 s mDNS grace period pass and the sweep run to its end.
  Future<void> finishRound(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets(
    'first run with no STR speaker sends the user to the desktop app',
    (tester) async {
      final mdns = await pumpApp(tester, FakeLan(), onWifi: true);
      // Still searching: no guide yet.
      expect(find.text("STR isn't on your speaker yet?"), findsNothing);
      expect(find.text('Looking for speakers…'), findsOneWidget);

      await finishRound(tester);
      expect(find.text("STR isn't on your speaker yet?"), findsOneWidget);
      expect(
        find.textContaining('On your computer, open st-reborn.de'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.widgetWithText(OutlinedButton, 'Search again'),
        100,
      );
      expect(
        find.text('Get the app for Windows, Mac or Linux'),
        findsOneWidget,
      );
      expect(find.textContaining('STR is still missing'), findsNothing);
      // Adding a speaker by hand stays reachable.
      expect(find.text('Add speaker'), findsOneWidget);

      // Search again runs one new round (the fake network answers at once, so
      // the round is over before the next frame).
      await tester.tap(find.widgetWithText(OutlinedButton, 'Search again'));
      await finishRound(tester);
      expect(mdns.starts, 2);
      await tester.scrollUntilVisible(
        find.text("STR isn't on your speaker yet?"),
        -100,
      );

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('on a phone the guide shares the link for the computer',
      (tester) async {
    const channel = MethodChannel('dev.fluttercommunity.plus/share');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      calls.add(call);
      return 'ok';
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    await pumpApp(tester, FakeLan(), onWifi: true);
    await finishRound(tester);
    expect(find.textContaining('On your computer, open st-reborn.de'),
        findsOneWidget);
    final send = find.text('Send the link to my computer');
    await tester.scrollUntilVisible(send, 100);
    await tester.tap(send);
    await tester.pump();
    expect(calls, hasLength(1));
    expect((calls.single.arguments as Map)['text'],
        'https://st-reborn.de/#download');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  for (final kind in [DeviceKind.mac, DeviceKind.tv]) {
    testWidgets('the guide has nothing to share on a ${kind.name}',
        (tester) async {
      await pumpApp(tester, FakeLan(),
          onWifi: true, platform: StaticDevicePlatform(kind));
      await finishRound(tester);
      expect(find.textContaining('On your computer, open'),
          kind == DeviceKind.tv ? findsOneWidget : findsNothing);
      await tester.scrollUntilVisible(
          find.widgetWithText(OutlinedButton, 'Search again'), 100);
      expect(find.text('Get the app for Windows, Mac or Linux'),
          findsOneWidget);
      expect(find.text('Send the link to my computer'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('nothing found: STR not on the speaker yet, or already on it', (
    tester,
  ) async {
    await pumpApp(tester, FakeLan(), onWifi: true);
    await finishRound(tester);
    final notYet = find.text("STR isn't on your speaker yet?");
    final already = find.text('STR is already on your speaker?');
    expect(
      tester.getTopLeft(notYet).dy,
      lessThan(tester.getTopLeft(already).dy),
    );
    await tester.scrollUntilVisible(
      find.widgetWithText(OutlinedButton, 'Search again'),
      100,
    );
    expect(find.textContaining('same Wi-Fi as your speakers'), findsOneWidget);
    expect(find.textContaining('guest network does not work'), findsOneWidget);
    // The way out names the button as it is labelled.
    expect(
      find.textContaining('Tap “Add speaker” and type in'),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('speakers without STR are the heading of the guide', (
    tester,
  ) async {
    final lan = FakeLan()
      ..stock('192.0.2.20', name: 'Kitchen')
      ..stock('192.0.2.21', name: 'Living room', type: 'SoundTouch 30');
    await pumpApp(tester, lan, onWifi: true);
    await finishRound(tester);

    expect(
      find.text('STR is still missing on Kitchen, Living room'),
      findsOneWidget,
    );
    expect(find.text("STR isn't on your speaker yet?"), findsNothing);
    expect(find.text('Send the link to my computer'), findsOneWidget);
    // They answered, so the Wi-Fi is the right one.
    expect(find.textContaining('same Wi-Fi as your speakers'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a speaker without STR stands under the list, and a tap helps', (
    tester,
  ) async {
    final lan = FakeLan()
      ..agent('192.0.2.10:8888', agentVersion(name: 'Kitchen', deviceId: idA))
      ..stock('192.0.2.10', name: 'Kitchen', deviceId: idA)
      ..stock('192.0.2.21', name: 'Living room');
    final mdns = await pumpApp(tester, lan, onWifi: true);
    mdns.emit(sighting('192.0.2.10'));
    mdns.emit(sighting('192.0.2.10', type: stockServiceType));
    mdns.emit(sighting('192.0.2.21', type: stockServiceType));
    await finishRound(tester);

    expect(find.text('Kitchen'), findsOneWidget);
    final line = find.text('STR is still missing on Living room');
    expect(line, findsOneWidget);
    await tester.tap(line);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('On your computer, open st-reborn.de'),
      findsOneWidget,
    );
    expect(find.text('Send the link to my computer'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('an STR speaker found: no guide, the speaker is listed',
      (tester) async {
    final lan = FakeLan()
      ..agent('192.0.2.10:8888', agentVersion(name: 'Kitchen', deviceId: idA))
      // Its firmware answers /info as well; it must not count as stock.
      ..stock('192.0.2.10', name: 'Kitchen', deviceId: idA)
      ..stock('192.0.2.21', name: 'Living room');
    await pumpApp(tester, lan, onWifi: true);
    await finishRound(tester);

    expect(find.text('Kitchen'), findsOneWidget);
    expect(find.text("STR isn't on your speaker yet?"), findsNothing);
    // Only the one that really has no STR.
    expect(find.text('STR is still missing on Living room'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  Map<String, Object?> pairZone({String status = 'GROUP_OK', String name = ''}) => {
        'members': <Object?>[],
        'stereo': {
          'id': '1',
          'name': name,
          'masterDeviceID': idA,
          'status': status,
          'members': [
            {'deviceID': idA, 'ip': '192.0.2.10', 'role': 'LEFT'},
            {'deviceID': idB, 'ip': '192.0.2.11', 'role': 'RIGHT'},
          ],
        },
      };

  FakeLan pairLan(Map<String, Object?> zone) => FakeLan()
    ..agent('192.0.2.10:8888', agentVersion(name: 'Patio', deviceId: idA))
    ..agent('192.0.2.11:8888', agentVersion(name: 'Den', deviceId: idB))
    ..zones['192.0.2.10:8888'] = zone
    ..zones['192.0.2.11:8888'] = zone;

  testWidgets('a stereo pair is one entry', (tester) async {
    await pumpApp(tester, pairLan(pairZone()), onWifi: true);
    await finishRound(tester);
    expect(find.text('Patio + Den'), findsOneWidget);
    expect(find.textContaining('Stereo pair: Patio + Den'), findsOneWidget);
    expect(find.text('Den'), findsNothing);
    expect(find.byType(ListTile), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a named pair carries its own name', (tester) async {
    await pumpApp(tester, pairLan(pairZone(name: 'Garden')), onWifi: true);
    await finishRound(tester);
    expect(find.text('Garden'), findsOneWidget);
    expect(find.byType(ListTile), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a broken pair shows both halves', (tester) async {
    await pumpApp(tester, pairLan(pairZone(status: 'GROUP_ERROR')), onWifi: true);
    await finishRound(tester);
    expect(find.text('Patio'), findsOneWidget);
    expect(find.text('Den'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('half a pair stays on the list while the other is off',
      (tester) async {
    final lan = FakeLan()
      ..agent('192.0.2.11:8888', agentVersion(name: 'Den', deviceId: idB))
      ..zones['192.0.2.11:8888'] = pairZone();
    await pumpApp(tester, lan, onWifi: true);
    await finishRound(tester);
    expect(find.text('Den'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('German guide', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('de')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await pumpApp(tester, FakeLan()..stock('192.0.2.20', name: 'Küche'),
        onWifi: true);
    await finishRound(tester);
    expect(find.text('Auf Küche fehlt noch STR'), findsOneWidget);
    await tester.scrollUntilVisible(
        find.widgetWithText(OutlinedButton, 'Neu suchen'), 100);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('German UI', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('de')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await pumpApp(tester, FakeLan());
    expect(find.text('Lautsprecher'), findsOneWidget);
    expect(find.text('Lautsprecher hinzufügen'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('no home network: the guide with a neutral network hint',
      (tester) async {
    await pumpApp(tester, FakeLan(),
        extra: const [LocalAddress('pdp_ip0', '198.51.100.7')]);
    await finishRound(tester);
    expect(find.text("STR isn't on your speaker yet?"), findsOneWidget);
    expect(
      find.textContaining('This phone is not on a home network'),
      findsOneWidget,
    );
    expect(find.textContaining('Wi-Fi address'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('on a Mac the hints say Mac and System Settings, never Wi-Fi',
      (tester) async {
    await pumpApp(tester, FakeLan(),
        platform: StaticDevicePlatform(DeviceKind.mac));
    await finishRound(tester);
    expect(find.textContaining('This Mac is not on a home network'),
        findsOneWidget);
    final setUp = find.textContaining(
        'System Settings > Privacy & Security > Local Network');
    await tester.scrollUntilVisible(setUp, 200,
        scrollable: find.byType(Scrollable).first);
    expect(setUp, findsOneWidget);
    expect(find.textContaining('Wi-Fi'), findsNothing);
    expect(find.textContaining('this phone'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('refused local network access on an iPhone: where to allow it',
      (tester) async {
    final p = StaticDevicePlatform(DeviceKind.iphone);
    await pumpApp(tester, FakeLan(), onWifi: true, platform: p);
    p.report(LocalNetworkAccess.denied);
    await finishRound(tester);
    expect(find.text("STR isn't on your speaker yet?"), findsNothing);
    expect(
        find.textContaining(
            'Allow it in Settings > Privacy & Security > Local Network'),
        findsOneWidget);
    await tester.tap(find.text('Open Settings'));
    await tester.pump();
    expect(p.settingsOpened, 1);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  for (final (kind, name) in [
    (DeviceKind.ipad, 'iPad'),
    (DeviceKind.tablet, 'tablet'),
  ]) {
    testWidgets('on a wide $name the hints name it and keep a readable width',
        (tester) async {
      tester.view.physicalSize = const Size(1032, 1376);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final p = StaticDevicePlatform(kind);
      await pumpApp(tester, FakeLan(), platform: p);
      await finishRound(tester);
      final hint = find.textContaining('This $name is not on a home network');
      expect(hint, findsOneWidget);
      expect(find.textContaining('phone'), findsNothing);
      expect(tester.getSize(find.byType(FilledButton)).width,
          lessThanOrEqualTo(680));
      expect(tester.getCenter(find.byType(FilledButton)).dx, closeTo(516, 1));

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('a VPN gets a hint', (tester) async {
    await pumpApp(tester, FakeLan(),
        onWifi: true, extra: const [LocalAddress('tun0', '10.8.0.2')]);
    await finishRound(tester);
    await tester.scrollUntilVisible(find.textContaining('A VPN is on'), 100);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('German Mac hint', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('de')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await pumpApp(tester, FakeLan(),
        platform: StaticDevicePlatform(DeviceKind.mac));
    await finishRound(tester);
    expect(find.textContaining('Dieser Mac ist gerade in keinem Heimnetz'),
        findsOneWidget);
    final setUp =
        find.textContaining('Systemeinstellungen > Datenschutz & Sicherheit');
    await tester.scrollUntilVisible(setUp, 200,
        scrollable: find.byType(Scrollable).first);
    expect(setUp, findsOneWidget);
    expect(find.textContaining('WLAN'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}

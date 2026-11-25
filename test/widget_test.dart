import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streborn_mobile/src/app.dart';
import 'package:streborn_mobile/src/discovery/prober.dart';
import 'package:streborn_mobile/src/discovery/speaker_store.dart';

import 'discovery_controller_test.dart' show sighting;
import 'support/fakes.dart';

void main() {
  Future<FakeMdnsBrowser> pumpApp(WidgetTester tester, FakeLan lan) async {
    final mdns = FakeMdnsBrowser();
    await tester.pumpWidget(StRebornApp(
      services: AppServices(
        mdns: mdns,
        prober: Prober(client: lan.client()),
        store: MemorySpeakerStore(),
        localAddresses: () async => const [],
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
    await pumpApp(tester, FakeLan());
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('No speakers found yet'), findsOneWidget);
    expect(find.byIcon(Icons.add), findsOneWidget);

    await tester.tap(find.byIcon(Icons.info_outline));
    await tester.pumpAndSettle();
    expect(find.textContaining('registered trademarks of Bose Corporation'),
        findsOneWidget);
    expect(find.textContaining('not affiliated with, endorsed by, or authorized by Bose'),
        findsOneWidget);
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

  testWidgets('German UI', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('de')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await pumpApp(tester, FakeLan());
    expect(find.text('Lautsprecher'), findsOneWidget);
    expect(find.text('Lautsprecher hinzufügen'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streborn_mobile/src/app.dart';
import 'package:streborn_mobile/src/discovery/prober.dart';
import 'package:streborn_mobile/src/discovery/speaker_store.dart';
import 'package:streborn_mobile/src/platform/crash_report.dart';
import 'package:streborn_mobile/src/platform/device_platform.dart';

import 'support/fakes.dart';

class _Reports implements CrashReports {
  _Reports(this.text);
  String? text;

  @override
  Future<String?> pending() async => text;

  @override
  Future<void> clear() async => text = null;
}

void main() {
  test('addresses and user names stay out of the mail', () {
    expect(
      crashReportText('reason: no route to 192.0.2.7:8888\n'
          'at /Users/anna/x and AA:BB:CC:DD:EE:FF\napp: 1.0.0 (125)\n'),
      'reason: no route to <address>:8888\n'
      'at /Users/<user>/x and <address>\napp: 1.0.0 (125)',
    );
  });

  test('a long report is cut, and the mail carries it in full view', () {
    final text = crashReportText('x' * 20000);
    expect(text.length, lessThan(maxCrashReportLength + 10));
    final mail = crashReportMail('a@example.com', 'signal: 11\nFlutter +0x1');
    expect(mail.toString(), isNot(contains('+0')));
    expect(mail.queryParameters['body'], endsWith('signal: 11\nFlutter +0x1'));
  });

  Future<void> pumpApp(WidgetTester tester, CrashReports reports,
      [DeviceKind kind = DeviceKind.iphone]) async {
    await tester.pumpWidget(StRebornApp(
      services: AppServices(
        mdns: FakeMdnsBrowser(),
        prober: Prober(client: FakeLan().client()),
        store: MemorySpeakerStore(),
        localAddresses: () async => const [],
        requirePrivateLan: false,
        platform: StaticDevicePlatform(kind),
        crashReports: reports,
      ),
    ));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 15));
  }

  final notice = find.byKey(const ValueKey('crash-notice'));

  testWidgets('no crash, no notice; and none on a TV', (tester) async {
    await pumpApp(tester, _Reports(null));
    expect(notice, findsNothing);
    await end(tester);
    await pumpApp(tester, _Reports('signal: 11'), DeviceKind.tv);
    expect(notice, findsNothing);
    await end(tester);
  });

  testWidgets('no throws the report away', (tester) async {
    final reports = _Reports('signal: 11');
    await pumpApp(tester, reports);
    expect(notice, findsOneWidget);
    await tester.tap(find.text('No'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(notice, findsNothing);
    expect(reports.text, isNull);
    await end(tester);
  });

  testWidgets('without a mail app the report goes to the clipboard',
      (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/url_launcher'),
        (call) async => false);
    final reports = _Reports('signal: 11 at 192.0.2.7');
    await pumpApp(tester, reports);
    await tester.tap(find.text('Send'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(copied, 'signal: 11 at <address>');
    expect(find.textContaining('str@sichtbar-app.de'), findsOneWidget);
    expect(reports.text, isNull);
    await end(tester);
  });
}

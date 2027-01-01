import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streborn_mobile/l10n/app_localizations.dart';
import 'package:streborn_mobile/src/app_version.dart';
import 'package:streborn_mobile/src/discovery/speaker.dart';
import 'package:streborn_mobile/src/platform/device_platform.dart';
import 'package:streborn_mobile/src/platform/home_network.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:streborn_mobile/src/ui/page_bridge.dart';
import 'package:streborn_mobile/src/ui/page_layout.dart';
import 'package:streborn_mobile/src/ui/speaker_screen.dart';
import 'package:webview_flutter/webview_flutter.dart' show WebViewWidget;
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

/// A browser-like default, as Android's WebView reports one.
const _platformUa =
    'Mozilla/5.0 (Linux; Android 15; Pixel 8) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

void main() {
  group('SpeakerScreen', () {
    late FakeWebViewPlatform platform;

    setUp(() {
      platform = FakeWebViewPlatform();
      WebViewPlatform.instance = platform;
    });

    Future<void> pumpScreen(
      WidgetTester tester, {
      Future<Speaker?> Function(Uri)? onSwitched,
      FileSharer? shareFile,
      ThemeMode themeMode = ThemeMode.light,
      Speaker? speaker,
      Locale? locale,
      DevicePlatform? device,
      Future<bool> Function(Uri)? answers,
      PageLayoutStore? layouts,
      HomeNetwork? network,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          themeMode: themeMode,
          locale: locale,
          theme: ThemeData(brightness: Brightness.light),
          darkTheme: ThemeData(brightness: Brightness.dark),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: SpeakerScreen(
            speaker:
                speaker ??
                Speaker(host: '192.0.2.10', port: 8888, name: 'Kitchen'),
            onSwitched: onSwitched,
            shareFile: shareFile ?? (_, _) async => true,
            platform: device,
            answers: answers,
            layouts: layouts,
            network: network,
          ),
        ),
      );
      await tester.pump();
    }

    /// pumpAndSettle never settles: the loading bar animates until the page
    /// reports it finished.
    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('marks the user agent before it loads the phone page', (
      tester,
    ) async {
      await pumpScreen(tester);
      final c = platform.controller!;
      expect(c.userAgent, '$_platformUa STRebornApp/$appVersion');
      expect(
        c.calls,
        containsAllInOrder(['getUserAgent', 'setUserAgent', 'loadRequest']),
      );
      expect(
        c.calls.indexOf('setUserAgent'),
        lessThan(c.calls.indexOf('loadRequest')),
      );
      expect(c.loaded, 'http://192.0.2.10:8888/');
    });

    testWidgets('the layout picked on one speaker opens on the next', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      const layouts = PageLayoutStore();
      await pumpScreen(tester, layouts: layouts);
      await settle(tester);
      var c = platform.controller!;
      expect(c.loaded, 'http://192.0.2.10:8888/');
      c.channels['STRebornApp']!('{"type":"layout","value":"0"}');
      await settle(tester);

      await tester.pumpWidget(const SizedBox());
      await pumpScreen(
        tester,
        layouts: layouts,
        speaker: Speaker(host: '192.0.2.11', port: 17008, name: 'Bath'),
      );
      await settle(tester);
      c = platform.controller!;
      expect(c.loaded, 'http://192.0.2.11:17008/#classic');
    });

    testWidgets('the volume keys step the speaker and show the level', (
      tester,
    ) async {
      final device = StaticDevicePlatform();
      await pumpScreen(tester, device: device);
      expect(device.volumeKeysCaptured, isTrue);
      final c = platform.controller!;
      device.pressVolumeKey(1);
      await settle(tester);
      expect(c.scripts.last, contains('stepVol(1)'));
      expect(find.byKey(const ValueKey('volume-level')), findsOneWidget);
      expect(find.text('23'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(find.byKey(const ValueKey('volume-level')), findsNothing);

      // The page does not know the level yet: nothing to show.
      c.scriptResult = -1;
      device.pressVolumeKey(-1);
      await settle(tester);
      expect(find.byKey(const ValueKey('volume-level')), findsNothing);

      // Hidden, the keys belong to the phone again.
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await settle(tester);
      expect(device.volumeKeysCaptured, isFalse);
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await settle(tester);
      expect(device.volumeKeysCaptured, isTrue);

      await tester.pumpWidget(const SizedBox());
      expect(device.volumeKeysCaptured, isFalse);
    });

    testWidgets('on a TV the remote steers the page', (tester) async {
      await pumpScreen(tester, device: StaticDevicePlatform(DeviceKind.tv));
      final c = platform.controller!;
      platform.delegate!.finished!('http://192.0.2.10:8888/');
      await settle(tester);
      expect(find.byType(AppBar), findsNothing);
      c.scriptResult = '"{\\"r\\":\\"done\\"}"';
      for (final (key, name) in [
        (LogicalKeyboardKey.arrowDown, 'down'),
        (LogicalKeyboardKey.select, 'ok'),
        (LogicalKeyboardKey.mediaPlayPause, 'playPause'),
      ]) {
        await tester.sendKeyEvent(key);
        await settle(tester);
        expect(c.scripts.last, contains("key('$name')"));
      }

      // OK on a text field: the app asks, the page gets the text.
      c.scriptResult = '{"r":"text","label":"Find stations","value":"wd"}';
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(tester);
      expect(find.text('Find stations'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'wdr "2"');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(c.scripts.last, contains(r'text("wdr \"2\"")'));

      // OK on a drop-down: the app shows the choices.
      c.scriptResult =
          '{"r":"choice","label":"Sort","index":1,"options":["A","B"]}';
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(tester);
      await tester.tap(find.text('A'));
      await settle(tester);
      expect(c.scripts, contains(contains('choose(0)')));
    });

    testWidgets('on a phone the arrows are left to the page', (tester) async {
      await pumpScreen(tester, device: StaticDevicePlatform());
      final c = platform.controller!;
      platform.delegate!.finished!('http://192.0.2.10:8888/');
      await settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
      expect(c.scripts.where((s) => s.contains('__strRemote')), isEmpty);
    });

    testWidgets('still loads the page when the platform cannot set it', (
      tester,
    ) async {
      platform.uaFails = true;
      await pumpScreen(tester);
      final c = platform.controller!;
      expect(c.userAgent, isNull);
      expect(c.loaded, 'http://192.0.2.10:8888/');
    });

    testWidgets('wires dialogs and the channel before the first load', (
      tester,
    ) async {
      await pumpScreen(tester);
      final c = platform.controller!;
      expect(c.onConfirm, isNotNull);
      expect(c.onAlert, isNotNull);
      expect(c.onPrompt, isNotNull);
      expect(c.channels.keys, contains('STRebornApp'));
      expect(c.calls.indexOf('addJavaScriptChannel'),
          lessThan(c.calls.indexOf('loadRequest')));
    });

    testWidgets('a changed key on the page reaches Siri', (tester) async {
      final device = StaticDevicePlatform(DeviceKind.iphone);
      await pumpScreen(tester, device: device);
      expect(device.keyChanges, 0);
      platform.controller!.channels['STRebornApp']!('{"type":"keys"}');
      await settle(tester);
      expect(device.keyChanges, 1);
    });

    testWidgets('confirm() answers with the user\'s choice', (tester) async {
      await pumpScreen(tester);
      final c = platform.controller!;
      const req = JavaScriptConfirmDialogRequest(
          message: 'Restart the speaker?', url: 'http://192.0.2.10:8888/');

      var answer = c.onConfirm!(req);
      await settle(tester);
      expect(find.text('Restart the speaker?'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(await answer, isTrue);

      answer = c.onConfirm!(req);
      await settle(tester);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(await answer, isFalse);
    });

    testWidgets('alert() shows the message until OK', (tester) async {
      await pumpScreen(tester);
      final done = platform.controller!.onAlert!(
          const JavaScriptAlertDialogRequest(message: 'Done', url: ''));
      await settle(tester);
      expect(find.text('Done'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await settle(tester);
      await done;
      expect(find.text('Done'), findsNothing);
    });

    testWidgets('prompt() returns the text typed', (tester) async {
      await pumpScreen(tester);
      final answer = platform.controller!.onPrompt!(
          const JavaScriptTextInputDialogRequest(
              message: 'Name?', url: '', defaultText: 'Kitchen'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), 'Hall');
      await tester.tap(find.text('OK'));
      await settle(tester);
      expect(await answer, 'Hall');
    });

    testWidgets('runs the page script after a speaker page loads', (
      tester,
    ) async {
      await pumpScreen(tester);
      final c = platform.controller!;
      platform.delegate!.finished!('http://192.0.2.10:8888/');
      await tester.pump();
      expect(c.scripts, contains(pageScript()));
    });

    testWidgets('a file from the page goes to the share sheet', (
      tester,
    ) async {
      SaveFileRequest? shared;
      await pumpScreen(tester, shareFile: (f, _) async {
        shared = f;
        return true;
      });
      platform.controller!.channels['STRebornApp']!(jsonEncode({
        'type': 'save',
        'name': 'str-diagnostic-20261212120000.json',
        'mime': 'application/json',
        'data': base64Encode(utf8.encode('{"a":1}')),
      }));
      await tester.pump();
      expect(shared, isNotNull);
      expect(shared!.name, 'str-diagnostic-20261212120000.json');
      expect(utf8.decode(shared!.bytes), '{"a":1}');
    });

    group('on Android a file can be saved or shared', () {
      late StaticDevicePlatform device;
      var shares = 0;

      Future<void> sendFile(WidgetTester tester,
          {DeviceKind kind = DeviceKind.android, Locale? locale}) async {
        shares = 0;
        device = StaticDevicePlatform(kind);
        await pumpScreen(tester, device: device, locale: locale,
            shareFile: (_, _) async {
          shares++;
          return true;
        });
        platform.delegate!.finished!('http://192.0.2.10:8888/');
        platform.controller!.channels['STRebornApp']!(jsonEncode({
          'type': 'save',
          'name': 'd.json',
          'mime': 'application/json',
          'text': '{"a":1}',
        }));
        await tester.pumpAndSettle();
      }

      testWidgets('saved', (tester) async {
        await sendFile(tester);
        await tester.tap(find.text('Save to this phone'));
        await tester.pumpAndSettle();
        expect(device.savedNames, ['d.json']);
        expect(find.text('File saved.'), findsOneWidget);
        expect(shares, 0);
      });

      testWidgets('shared', (tester) async {
        await sendFile(tester);
        await tester.tap(find.text('Share'));
        await tester.pumpAndSettle();
        expect(shares, 1);
        expect(device.savedNames, isEmpty);
      });

      testWidgets('a closed save dialog asks again, a closed question ends it',
          (tester) async {
        await sendFile(tester);
        device.saveAnswers = [SaveOutcome.cancelled];
        await tester.tap(find.text('Save to this phone'));
        await tester.pumpAndSettle();
        expect(find.text('Share'), findsOneWidget);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.text('Share'), findsNothing);
        expect(find.text('File saved.'), findsNothing);
        expect(shares, 0);
      });

      testWidgets('without a save dialog it is shared', (tester) async {
        await sendFile(tester, kind: DeviceKind.tv);
        device.saveAnswers = [SaveOutcome.unavailable];
        await tester.tap(find.text('Save to this TV'));
        await tester.pumpAndSettle();
        expect(shares, 1);
      });

      testWidgets('a failed save says so', (tester) async {
        await sendFile(tester);
        device.saveAnswers = [SaveOutcome.failed];
        await tester.tap(find.text('Save to this phone'));
        await tester.pumpAndSettle();
        expect(find.textContaining('could not be saved'), findsOneWidget);
        expect(shares, 0);
      });

      testWidgets('Apple goes straight to its share sheet', (tester) async {
        await sendFile(tester, kind: DeviceKind.iphone);
        expect(shares, 1);
        expect(find.text('Share'), findsNothing);
      });

      testWidgets('fits a 320 px phone with large text', (tester) async {
        tester.view.physicalSize = const Size(320, 480);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        await sendFile(tester, locale: const Locale('de'));
        expect(find.text('Auf diesem Handy speichern'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('without a share sheet a text file goes to the clipboard', (
      tester,
    ) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      await pumpScreen(tester, shareFile: (_, _) async => false);
      platform.controller!.channels['STRebornApp']!(jsonEncode({
        'type': 'save',
        'name': 'd.json',
        'mime': 'application/json',
        'text': '{"a":1}',
      }));
      await tester.pump();
      await tester.pump();
      expect(copied, '{"a":1}');
      expect(find.textContaining('clipboard'), findsOneWidget);
    });

    testWidgets('hiding blanks the page, showing loads it again', (
      tester,
    ) async {
      await pumpScreen(tester);
      final c = platform.controller!;
      final loadsBefore = c.calls.where((x) => x == 'loadRequest').length;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(c.scripts.last, "location.replace('about:blank')");
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(c.loaded, 'http://192.0.2.10:8888/');
      expect(c.calls.where((x) => x == 'loadRequest').length, loadsBefore + 1);
    });

    testWidgets('one Back leaves the page after the app was in the background',
        (tester) async {
      await pumpScreen(tester);
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(nav.push(MaterialPageRoute<void>(
          builder: (_) => SpeakerScreen(
              speaker:
                  Speaker(host: '192.0.2.11', port: 8888, name: 'Hall')))));
      await settle(tester);
      expect(nav.canPop(), isTrue);
      final c = platform.controller!;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      final loads = c.calls.where((x) => x == 'loadRequest').length;
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(c.calls.where((x) => x == 'loadRequest').length, loads);
      expect(nav.canPop(), isFalse);
    });

    group('Back asks the page first', () {
      /// The screen on top of a first route, as the speaker list opens it.
      Future<NavigatorState> pumpPushed(WidgetTester tester) async {
        await pumpScreen(tester);
        final nav = tester.state<NavigatorState>(find.byType(Navigator));
        unawaited(nav.push(MaterialPageRoute<void>(
            builder: (_) => SpeakerScreen(
                speaker:
                    Speaker(host: '192.0.2.11', port: 8888, name: 'Hall')))));
        await settle(tester);
        expect(nav.canPop(), isTrue);
        return nav;
      }

      testWidgets('and stays while the page has a step to undo', (
        tester,
      ) async {
        final nav = await pumpPushed(tester);
        final c = platform.controller!;
        for (final yes in <Object>[1, true, 'true']) {
          c.onPageBack = () async => yes;
          await tester.binding.handlePopRoute();
          await settle(tester);
          expect(nav.canPop(), isTrue, reason: '$yes');
        }
        c.onPageBack = () async => 0;
        await tester.binding.handlePopRoute();
        await settle(tester);
        expect(nav.canPop(), isFalse);
        expect(c.pageBacks, 4);
      });

      testWidgets('and leaves when asking fails', (tester) async {
        final nav = await pumpPushed(tester);
        platform.controller!.onPageBack = () async => throw StateError('js');
        await tester.binding.handlePopRoute();
        await settle(tester);
        expect(nav.canPop(), isFalse);
      });

      testWidgets('and leaves after a second when the page hangs, once', (
        tester,
      ) async {
        final nav = await pumpPushed(tester);
        final c = platform.controller!;
        c.onPageBack = () => Completer<Object>().future;
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 400));
        expect(nav.canPop(), isTrue);
        expect(c.pageBacks, 1);
        await tester.pump(const Duration(milliseconds: 200));
        await settle(tester);
        await settle(tester);
        expect(nav.canPop(), isFalse);
        expect(find.byType(SpeakerScreen), findsOneWidget);
      });

      testWidgets('but not a page that did not load', (tester) async {
        final nav = await pumpPushed(tester);
        final c = platform.controller!;
        platform.delegate!.failed!(const WebResourceError(
            errorCode: -2, description: 'offline', isForMainFrame: true));
        await tester.pump();
        await tester.binding.handlePopRoute();
        await settle(tester);
        expect(c.pageBacks, 0);
        expect(nav.canPop(), isFalse);
      });

      testWidgets('while the arrow leaves at once, and only one screen', (
        tester,
      ) async {
        final nav = await pumpPushed(tester);
        final c = platform.controller!;
        final answer = Completer<Object>();
        c.onPageBack = () => answer.future;
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.tap(find.byIcon(Icons.arrow_back).last);
        await tester.pump();
        answer.complete(0);
        await settle(tester);
        await settle(tester);
        expect(c.pageBacks, 1);
        expect(nav.canPop(), isFalse);
        expect(find.byType(SpeakerScreen), findsOneWidget);
      });
    });

    testWidgets('Back goes to the speaker shown before', (tester) async {
      await pumpScreen(tester,
          onSwitched: (u) async => Speaker(host: u.host, port: u.port));
      final c = platform.controller!;
      platform.delegate!.urlChange!(
          const UrlChange(url: 'http://10.0.0.11:8888/'));
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(c.loaded, 'http://192.0.2.10:8888/');
      expect(find.byType(SpeakerScreen), findsOneWidget);
    });

    testWidgets('a page that did not load comes back with the speaker', (
      tester,
    ) async {
      var up = false;
      await pumpScreen(tester, answers: (_) async => up);
      final c = platform.controller!;
      platform.delegate!.failed!(const WebResourceError(
          errorCode: -2, description: 'offline', isForMainFrame: true));
      await tester.pump();
      expect(find.byIcon(Icons.wifi_off), findsOneWidget);
      final loads = c.calls.where((x) => x == 'loadRequest').length;
      await tester.pump(const Duration(seconds: 6));
      expect(c.calls.where((x) => x == 'loadRequest').length, loads);
      up = true;
      await tester.pump(const Duration(seconds: 6));
      expect(c.calls.where((x) => x == 'loadRequest').length, loads + 1);
      expect(find.byIcon(Icons.wifi_off), findsNothing);
    });

    group('without Wi-Fi', () {
      const wifi = [NetworkLink(NetworkKind.wifi, 'wlan0')];
      const mobile = [NetworkLink(NetworkKind.mobile, 'rmnet_data0')];
      final hint = find.text('This phone is not on Wi-Fi');

      Future<(StaticDevicePlatform, HomeNetwork)> onWifi(
          WidgetTester tester, Future<bool> Function(HomeNetwork) answers,
          {DeviceKind kind = DeviceKind.android}) async {
        final device = StaticDevicePlatform(kind)..links = wifi;
        final network = HomeNetwork(device, () async => const []);
        addTearDown(network.dispose);
        await network.check();
        await pumpScreen(tester,
            device: device, network: network, answers: (_) => answers(network));
        return (device, network);
      }

      int loads() =>
          platform.controller!.calls.where((x) => x == 'loadRequest').length;

      testWidgets('the hint covers the page, which then goes on by itself', (
        tester,
      ) async {
        final (device, _) = await onWifi(tester, (_) async => false);
        platform.delegate!.finished!('http://192.0.2.10:8888/');
        await settle(tester);
        final before = loads();
        device.changeNetworks(mobile);
        await settle(tester);
        expect(hint, findsOneWidget);
        await tester.tap(find.text('Wi-Fi settings'));
        expect(device.wifiSettingsOpened, 1);
        device.changeNetworks(wifi);
        await settle(tester);
        expect(hint, findsNothing);
        expect(loads(), before);
      });

      testWidgets('a page that did not load says why, and loads with Wi-Fi', (
        tester,
      ) async {
        final (device, _) = await onWifi(tester, (_) async => false);
        device.changeNetworks(const []);
        platform.delegate!.failed!(const WebResourceError(
            errorCode: -2, description: 'offline', isForMainFrame: true));
        await settle(tester);
        expect(hint, findsOneWidget);
        expect(find.text("The speaker's page did not load."), findsNothing);
        final before = loads();
        device.changeNetworks(wifi);
        await settle(tester);
        expect(hint, findsNothing);
        expect(loads(), before + 1);
      });

      testWidgets('a page still loading loads again once the traffic moves', (
        tester,
      ) async {
        final (device, _) = await onWifi(tester, (_) async => false);
        device.changeNetworks(mobile);
        await settle(tester);
        device.changeNetworks(const [
          NetworkLink(NetworkKind.mobile, 'rmnet_data0', true),
          NetworkLink(NetworkKind.wifi, 'wlan0', false),
        ]);
        await settle(tester);
        final before = loads();
        device.changeNetworks(const [
          NetworkLink(NetworkKind.mobile, 'rmnet_data0', false),
          NetworkLink(NetworkKind.wifi, 'wlan0', true),
        ]);
        await settle(tester);
        expect(loads(), before + 1);
      });

      testWidgets('a speaker that answers anyway keeps its page', (
        tester,
      ) async {
        final (device, _) = await onWifi(tester, (n) async {
          n.speakerAnswered();
          return true;
        });
        platform.delegate!.finished!('http://192.0.2.10:8888/');
        device.changeNetworks(mobile);
        await settle(tester);
        expect(hint, findsNothing);
        expect(find.byType(WebViewWidget), findsOneWidget);
      });

      testWidgets('a page that did not load mentions a sign-in page', (
        tester,
      ) async {
        final (device, _) = await onWifi(tester, (_) async => false);
        final signIn = find.text('This Wi-Fi is waiting for you to sign in');
        platform.delegate!.finished!('http://192.0.2.10:8888/');
        device.changeNetworks(
            const [NetworkLink(NetworkKind.wifi, 'wlan0', true, true)]);
        await settle(tester);
        expect(signIn, findsNothing);
        platform.delegate!.failed!(const WebResourceError(
            errorCode: -2, description: 'offline', isForMainFrame: true));
        await settle(tester);
        expect(signIn, findsOneWidget);
        final before = loads();
        await tester.ensureVisible(find.text('Try again'));
        await tester.tap(find.text('Try again'));
        await settle(tester);
        expect(loads(), before + 1);
      });

      testWidgets('on a TV the remote reaches the button', (tester) async {
        final (device, _) =
            await onWifi(tester, (_) async => false, kind: DeviceKind.tv);
        platform.delegate!.finished!('http://192.0.2.10:8888/');
        await settle(tester);
        device.changeNetworks(const []);
        await settle(tester);
        expect(find.text('This TV is not connected to a network'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await settle(tester);
        expect(device.wifiSettingsOpened, 1);
        final before = loads();
        device.changeNetworks(wifi);
        await settle(tester);
        expect(loads(), before + 1);
      });
    });

    testWidgets('title follows a speaker switch made on the page', (
      tester,
    ) async {
      Uri? asked;
      await pumpScreen(tester, onSwitched: (u) async {
        asked = u;
        return Speaker(host: u.host, port: u.port, name: 'Bedroom');
      });
      expect(find.text('Kitchen'), findsOneWidget);
      platform.delegate!.urlChange!(
          // A private address: documentation addresses (192.0.2.x) are not
          // LAN hosts, so the page could not navigate to one in the app.
          const UrlChange(url: 'http://10.0.0.11:8888/#ui2'));
      await tester.pump();
      await tester.pump();
      expect(asked?.host, '10.0.0.11');
      expect(find.text('Bedroom'), findsOneWidget);
      expect(find.text('Kitchen'), findsNothing);
    });

    group('agent too old', () {
      // The screen remembers a closed hint for the rest of the app's run, so
      // every test uses its own speaker id.
      Speaker answered(String id, String version) => Speaker(
        host: '192.0.2.10',
        port: 8888,
        name: 'Kitchen',
        ids: {id},
        version: version,
        verified: true,
      );
      final banner = find.byKey(const ValueKey('agent-outdated'));
      final openButton = find.widgetWithText(FilledButton, 'Software update');

      testWidgets('shows above the page for an old agent', (tester) async {
        await pumpScreen(
          tester,
          speaker: answered('AABBCCDDEE01', 'v1.16.1-54-gabc1234'),
        );
        expect(banner, findsOneWidget);
        expect(
          find.textContaining('Start the update right here in the app'),
          findsOneWidget,
        );
        expect(find.textContaining('you need the ST Reborn app'), findsNothing);
        // Above the page, which stays on screen: not a dialog.
        expect(find.byType(WebViewWidget), findsOneWidget);
        expect(
          tester.getBottomLeft(banner).dy,
          lessThanOrEqualTo(tester.getTopLeft(find.byType(WebViewWidget)).dy),
        );
      });

      testWidgets('shows for a version that cannot be read', (tester) async {
        await pumpScreen(tester, speaker: answered('AABBCCDDEE02', 'dev'));
        expect(banner, findsOneWidget);
        expect(find.textContaining('cannot read which STR'), findsOneWidget);
        expect(openButton, findsOneWidget);
        expect(find.textContaining('computer'), findsNothing);
      });

      testWidgets('sends a speaker without self-update to the computer', (
        tester,
      ) async {
        await pumpScreen(tester, speaker: answered('AABBCCDDEE09', 'v1.0.12'));
        expect(
          find.textContaining('you need the ST Reborn app on your computer'),
          findsOneWidget,
        );
        expect(find.textContaining('You start later updates'), findsOneWidget);
        expect(openButton, findsNothing);
      });

      testWidgets('the button opens the update card and only that', (
        tester,
      ) async {
        await pumpScreen(tester, speaker: answered('AABBCCDDEE10', 'v1.0.13'));
        final c = platform.controller!;
        // Tapped while the page loads: it opens once the page is there.
        await tester.tap(openButton);
        await settle(tester);
        expect(c.scripts, isNot(contains(openUpdateScript)));
        c.scriptResult = 1;
        platform.delegate!.finished!('http://192.0.2.10:8888/');
        await settle(tester);
        expect(c.scripts.where((s) => s == openUpdateScript), hasLength(1));
        await tester.tap(openButton);
        await settle(tester);
        expect(c.scripts.where((s) => s == openUpdateScript), hasLength(2));
        expect(c.history, hasLength(1));
        expect(banner, findsOneWidget);
      });

      testWidgets('a page without the card means the computer', (tester) async {
        await pumpScreen(tester, speaker: answered('AABBCCDDEE11', 'dev'));
        platform.delegate!.finished!('http://192.0.2.10:8888/');
        await settle(tester);
        final c = platform.controller!;
        // No answer proves nothing.
        c.scriptResult = -1;
        await tester.tap(openButton);
        await settle(tester);
        expect(openButton, findsOneWidget);
        c.scriptResult = 0;
        await tester.tap(openButton);
        await settle(tester);
        expect(openButton, findsNothing);
        expect(find.textContaining('on your computer'), findsOneWidget);
      });

      testWidgets('goes away once the speaker runs a newer STR', (
        tester,
      ) async {
        await pumpScreen(tester, speaker: answered('AABBCCDDEE12', 'v1.16.0'));
        final page = platform.controller!.channels['STRebornApp']!;
        page('{"type":"running","version":"v1.16.0"}');
        await tester.pump();
        expect(banner, findsOneWidget);
        page('{"type":"running","version":"v1.27.0"}');
        await tester.pump();
        expect(banner, findsNothing);
      });

      testWidgets('updated in the background: gone after coming back', (
        tester,
      ) async {
        final s = answered('AABBCCDDEE14', 'v1.16.0');
        await pumpScreen(tester, speaker: s);
        final c = platform.controller!;
        for (final st in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(st);
          await tester.pump();
        }
        expect(c.history, hasLength(2));
        platform.delegate!.finished!('http://192.0.2.10:8888/');
        await settle(tester);
        expect(banner, findsOneWidget);
        c.channels['STRebornApp']!('{"type":"running","version":"v1.27.0"}');
        await tester.pump();
        expect(banner, findsNothing);
        // The list holds the same object.
        expect(s.version, 'v1.27.0');
      });

      testWidgets('a switch to a speaker updated meanwhile shows no hint', (
        tester,
      ) async {
        final known = Completer<Speaker?>();
        await pumpScreen(
          tester,
          speaker: answered('AABBCCDDEE15', 'v1.27.0'),
          onSwitched: (_) => known.future,
        );
        platform.delegate!.urlChange!(
          const UrlChange(url: 'http://10.0.0.11:8888/'),
        );
        await tester.pump();
        // The page tells it while the app still looks the speaker up.
        platform.controller!.channels['STRebornApp']!(
          '{"type":"running","version":"v1.27.0"}',
        );
        await tester.pump();
        final b = Speaker(
          host: '10.0.0.11',
          port: 8888,
          ids: {'AABBCCDDEE16'},
          version: 'v1.16.0',
          verified: true,
        );
        known.complete(b);
        await settle(tester);
        expect(banner, findsNothing);
        expect(b.version, 'v1.27.0');
      });

      testWidgets('a TV remote reaches the button from the page', (
        tester,
      ) async {
        await pumpScreen(
          tester,
          speaker: answered('AABBCCDDEE13', 'v1.16.0'),
          device: StaticDevicePlatform(DeviceKind.tv),
        );
        platform.delegate!.finished!('http://192.0.2.10:8888/');
        await settle(tester);
        final c = platform.controller!;
        c.scriptResult = '{"r":"edge"}';
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await settle(tester);
        c.scriptResult = 1;
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await settle(tester);
        expect(c.scripts, contains(openUpdateScript));
        // The remote is back on the page.
        c.scriptResult = '{"r":"done"}';
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await settle(tester);
        expect(c.scripts.last, contains("key('down')"));
      });

      testWidgets('stays away for a current agent', (tester) async {
        await pumpScreen(tester, speaker: answered('AABBCCDDEE03', 'v1.17.0'));
        expect(banner, findsNothing);
        await pumpScreen(
          tester,
          speaker: answered('AABBCCDDEE03', 'v1.17.1-3-gdef5678-dirty'),
        );
        expect(banner, findsNothing);
      });

      testWidgets('stays away while the version is not known', (tester) async {
        // Remembered from an earlier run, not answered in this one.
        await pumpScreen(
          tester,
          speaker: Speaker(
            host: '192.0.2.10',
            port: 8888,
            ids: {'AABBCCDDEE04'},
            version: 'v1.10.0',
          ),
        );
        expect(banner, findsNothing);
      });

      testWidgets('closing hides it for that speaker', (tester) async {
        await pumpScreen(tester, speaker: answered('AABBCCDDEE05', 'v1.16.0'));
        await tester.tap(find.byTooltip('Close'));
        await tester.pump();
        expect(banner, findsNothing);
        // Opened again in the same run: still closed.
        await tester.pumpWidget(const SizedBox());
        await pumpScreen(tester, speaker: answered('AABBCCDDEE05', 'v1.16.0'));
        expect(banner, findsNothing);
      });

      testWidgets('is German in German', (tester) async {
        await pumpScreen(
          tester,
          speaker: answered('AABBCCDDEE06', 'v1.15.0'),
          locale: const Locale('de'),
        );
        expect(
          find.textContaining('ein neueres STR'),
          findsOneWidget,
        );
      });

      testWidgets('follows a switch to an old speaker on the page', (
        tester,
      ) async {
        await pumpScreen(
          tester,
          speaker: answered('AABBCCDDEE07', 'v1.17.0'),
          onSwitched: (u) async => Speaker(
            host: u.host,
            port: u.port,
            ids: {'AABBCCDDEE08'},
            version: 'v1.14.1',
            verified: true,
          ),
        );
        expect(banner, findsNothing);
        platform.delegate!.urlChange!(
          const UrlChange(url: 'http://10.0.0.11:8888/'),
        );
        await tester.pump();
        await tester.pump();
        expect(banner, findsOneWidget);
      });
    });

    testWidgets('the strip under the page continues its bar', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(bottom: 34);
      addTearDown(tester.view.reset);
      final strip = find.byKey(const ValueKey('bar-strip'));
      for (final (mode, color) in [
        (ThemeMode.dark, pageBarDark),
        (ThemeMode.light, pageBarLight),
      ]) {
        await pumpScreen(tester, themeMode: mode);
        await settle(tester);
        final web = tester.getRect(find.byType(WebViewWidget));
        final below = tester.getRect(strip);
        expect(below.top, web.bottom);
        expect(below.height, 34);
        expect(below.width, web.width);
        expect(tester.widget<ColoredBox>(strip).color, color);
      }
      // The keyboard covers the strip.
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      tester.view.padding = FakeViewPadding.zero;
      await tester.pump();
      expect(tester.getRect(strip).height, 0);
    });

    testWidgets('the web view sits in a SafeArea on the page colour', (
      tester,
    ) async {
      await pumpScreen(tester, themeMode: ThemeMode.dark);
      expect(
        find.ancestor(
            of: find.byType(WebViewWidget), matching: find.byType(SafeArea)),
        findsOneWidget,
      );
      expect(platform.controller!.background, pageBackgroundDark);
    });
  });
}

// ---- a web view that records what the screen asks of it --------------------

class FakeWebViewPlatform extends WebViewPlatform {
  FakeWebViewController? controller;
  FakeNavigationDelegate? delegate;
  bool uaFails = false;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => controller = FakeWebViewController(params, uaFails: uaFails);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => delegate = FakeNavigationDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _FakeWebViewWidget(params);
}

class FakeWebViewController extends PlatformWebViewController {
  FakeWebViewController(super.params, {required this.uaFails})
    : super.implementation();

  final bool uaFails;
  final calls = <String>[];
  final scripts = <String>[];
  final history = <String>[];
  final channels = <String, void Function(String)>{};
  String? userAgent;
  String? loaded;
  Color? background;
  UrlChangeCallback? onUrl;
  Future<void> Function(JavaScriptAlertDialogRequest)? onAlert;
  Future<bool> Function(JavaScriptConfirmDialogRequest)? onConfirm;
  Future<String> Function(JavaScriptTextInputDialogRequest)? onPrompt;

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {}

  @override
  Future<String?> getUserAgent() async {
    calls.add('getUserAgent');
    if (uaFails) throw UnimplementedError('getUserAgent');
    return _platformUa;
  }

  @override
  Future<void> setUserAgent(String? userAgent) async {
    calls.add('setUserAgent');
    this.userAgent = userAgent;
  }

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    calls.add('loadRequest');
    loaded = params.uri.toString();
    history.add(loaded!);
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    calls.add('loadHtmlString');
  }

  Object scriptResult = 23;

  /// Answers [pageBackScript]; an old page has no strBack.
  Future<Object> Function() onPageBack = () async => 0;
  int get pageBacks => scripts.where((s) => s == pageBackScript).length;

  @override
  Future<Object> runJavaScriptReturningResult(String javaScript) async {
    scripts.add(javaScript);
    if (javaScript == pageBackScript) return onPageBack();
    return scriptResult;
  }

  @override
  Future<void> runJavaScript(String javaScript) async {
    scripts.add(javaScript);
  }

  @override
  Future<void> addJavaScriptChannel(
    JavaScriptChannelParams javaScriptChannelParams,
  ) async {
    calls.add('addJavaScriptChannel');
    channels[javaScriptChannelParams.name] = (m) => javaScriptChannelParams
        .onMessageReceived(JavaScriptMessage(message: m));
  }

  @override
  Future<void> setBackgroundColor(Color color) async => background = color;

  @override
  Future<String?> getTitle() async => null;

  @override
  Future<void> setOnJavaScriptAlertDialog(
    Future<void> Function(JavaScriptAlertDialogRequest request) f,
  ) async => onAlert = f;

  @override
  Future<void> setOnJavaScriptConfirmDialog(
    Future<bool> Function(JavaScriptConfirmDialogRequest request) f,
  ) async => onConfirm = f;

  @override
  Future<void> setOnJavaScriptTextInputDialog(
    Future<String> Function(JavaScriptTextInputDialogRequest request) f,
  ) async => onPrompt = f;

  @override
  Future<String?> currentUrl() async =>
      history.isEmpty ? loaded : history.last;

  @override
  Future<bool> canGoBack() async => history.length > 1;

  @override
  Future<void> goBack() async {
    if (history.length < 2) return;
    history.removeLast();
    onUrl?.call(UrlChange(url: history.last));
  }
}

class FakeNavigationDelegate extends PlatformNavigationDelegate {
  FakeNavigationDelegate(super.params) : super.implementation();

  PageEventCallback? finished;
  WebResourceErrorCallback? failed;
  UrlChangeCallback? urlChange;

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback onNavigationRequest,
  ) async {}

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async {}

  @override
  Future<void> setOnPageFinished(PageEventCallback onPageFinished) async =>
      finished = onPageFinished;

  @override
  Future<void> setOnHttpError(HttpResponseErrorCallback onHttpError) async {}

  @override
  Future<void> setOnProgress(ProgressCallback onProgress) async {}

  @override
  Future<void> setOnWebResourceError(
    WebResourceErrorCallback onWebResourceError,
  ) async => failed = onWebResourceError;

  @override
  Future<void> setOnUrlChange(UrlChangeCallback onUrlChange) async =>
      urlChange = onUrlChange;

  @override
  Future<void> setOnHttpAuthRequest(
    HttpAuthRequestCallback onHttpAuthRequest,
  ) async {}

  @override
  Future<void> setOnSSlAuthError(SslAuthErrorCallback onSslAuthError) async {}
}

class _FakeWebViewWidget extends PlatformWebViewWidget {
  _FakeWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

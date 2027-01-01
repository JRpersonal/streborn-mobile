import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// What the app runs on, as far as the wording of hints goes.
enum DeviceKind {
  /// An Android phone (or anything else that is not Apple).
  android,

  /// An Android tablet.
  tablet,

  /// An iPhone.
  iphone,

  /// An iPad.
  ipad,

  /// An Android TV (Google TV, a projector, a Fire TV): no touch screen, the
  /// remote's arrows and OK steer the app.
  tv,

  /// The iPad app on an Apple-silicon Mac ("Designed for iPad"). The
  /// settings live in System Settings, and the Mac may be wired, so hints
  /// say "this Mac" and "network", never "Wi-Fi".
  mac;

  bool get isApple => this == iphone || this == ipad || this == mac;
}

/// Whether the OS lets the app use the local network (iOS 14+ and macOS
/// local network privacy).
enum LocalNetworkAccess { denied, granted }

/// What a network the device is on can be, as far as reaching speakers goes.
enum NetworkKind {
  wifi,

  /// Ethernet, USB or Bluetooth tethering.
  wired,

  /// A VPN the user (or their company) set up, over whatever it runs on.
  vpn,

  /// Mobile data. No speaker is ever on it.
  mobile,

  /// Something this app does not know. Counts as a home network.
  other,
}

/// One network the system reports, with its interface when it says so.
class NetworkLink {
  const NetworkLink(this.kind,
      [this.interfaceName = '', this.isDefault, this.signIn = false]);
  final NetworkKind kind;
  final String interfaceName;

  /// Whether the app's own traffic goes over this network. Android sends it
  /// over mobile data until a new Wi-Fi is checked. Null: not said (Apple
  /// reaches a device in the Wi-Fi either way).
  final bool? isDefault;

  /// Android found a sign-in page on it (a train, a hotel). A home router can
  /// look like that too while its internet is down. Apple does not tell; iOS
  /// opens the sign-in page itself.
  final bool signIn;
}

/// How saving a file with the system's own dialog ended.
enum SaveOutcome {
  saved,
  cancelled,
  failed,

  /// The system has no such dialog (many TVs), or this is not Android.
  unavailable,
}

/// The native side sends a list of `{kind, interface, default, signIn}`. Null
/// when it does not know, which is not the same as an empty list (no network at all).
List<NetworkLink>? parseNetworkLinks(Object? raw) {
  if (raw is! List) return null;
  return [
    for (final m in raw)
      if (m is Map)
        NetworkLink(
            NetworkKind.values.asNameMap()[m['kind']] ?? NetworkKind.other,
            m['interface'] is String ? m['interface'] as String : '',
            m['default'] is bool ? m['default'] as bool : null,
            m['signIn'] == true),
  ];
}

/// The few things the app needs from the platform beyond the plugins: what
/// it runs on, the networks it is on, the local network permission state, and
/// opening settings.
abstract class DevicePlatform {
  DeviceKind get kind;

  /// Changes of the local network permission while a check runs. Only Apple
  /// platforms report anything.
  Stream<LocalNetworkAccess> get localNetwork;

  /// Starts watching the local network permission (bounded on the native
  /// side; also stopped by [stopLocalNetworkCheck]).
  Future<void> startLocalNetworkCheck();

  Future<void> stopLocalNetworkCheck();

  /// Opens the app's page in the system settings. False when not possible.
  Future<bool> openSettings();

  /// The networks the device is on, after each change. Null: unknown.
  Stream<List<NetworkLink>?> get networks;

  /// The networks right now, null when the platform cannot say. From this
  /// call on [networks] reports, until the app leaves the screen.
  Future<List<NetworkLink>?> currentNetworks();

  /// Opens the system's Wi-Fi settings. False when not possible: Apple has no
  /// public way there.
  Future<bool> openWifiSettings();

  /// Presses of the phone's own volume keys while [captureVolumeKeys] is on:
  /// +1 for up, -1 for down. A held key repeats, at a bounded rate.
  Stream<int> get volumeKeys;

  /// Whether the volume keys control the speaker (true) or the phone. On
  /// only while a speaker's page is on screen.
  Future<void> captureVolumeKeys(bool on);

  /// A key of a speaker holds something else now: Siri learns the new names.
  /// Only Apple platforms do anything.
  Future<void> keysChanged();

  /// Lets the user pick a folder and saves the file there. Android only: the
  /// share sheet of iOS and macOS has "Save to Files" itself.
  Future<SaveOutcome> saveFile(String name, String mime, Uint8List bytes);
}

/// [DevicePlatform] over the app's own method channel
/// (`ios/Runner/AppDelegate.swift`, class `StrPlatform`, and Android's
/// `MainActivity`). Android does not report the local network permission: there
/// is none before Android 17.
class ChannelDevicePlatform implements DevicePlatform {
  ChannelDevicePlatform._(this.kind) {
    _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel('de.streborn.app/platform');

  /// Asks the platform once, at start-up. Never throws; an answer that does
  /// not come within a second counts as an iPhone.
  static Future<ChannelDevicePlatform> detect() async {
    if (!Platform.isIOS) {
      final tv =
          const bool.fromEnvironment('STR_TV') || await _ask('isTv');
      if (tv) return ChannelDevicePlatform._(DeviceKind.tv);
      return ChannelDevicePlatform._(
          await _ask('isTablet') ? DeviceKind.tablet : DeviceKind.android);
    }
    // The Mac first: the iPad app on a Mac says it is an iPad.
    if (await _ask('isiOSAppOnMac')) {
      return ChannelDevicePlatform._(DeviceKind.mac);
    }
    return ChannelDevicePlatform._(
        await _ask('isTablet') ? DeviceKind.ipad : DeviceKind.iphone);
  }

  /// A yes or no from the platform; no answer within a second counts as no.
  static Future<bool> _ask(String method) async {
    try {
      return await _channel
              .invokeMethod<bool>(method)
              .timeout(const Duration(seconds: 1)) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  final DeviceKind kind;

  final _access = StreamController<LocalNetworkAccess>.broadcast();
  final _volume = StreamController<int>.broadcast();
  final _networks = StreamController<List<NetworkLink>?>.broadcast();

  @override
  Stream<LocalNetworkAccess> get localNetwork => _access.stream;

  @override
  Stream<int> get volumeKeys => _volume.stream;

  @override
  Stream<List<NetworkLink>?> get networks => _networks.stream;

  @override
  Future<List<NetworkLink>?> currentNetworks() async {
    try {
      return parseNetworkLinks(
          await _channel.invokeMethod<Object?>('networks'));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> openWifiSettings() async {
    if (kind.isApple) return false;
    try {
      return await _channel.invokeMethod<bool>('openWifiSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> captureVolumeKeys(bool on) async {
    try {
      await _channel.invokeMethod<void>('captureVolumeKeys', on);
    } catch (_) {}
  }

  @override
  Future<SaveOutcome> saveFile(
      String name, String mime, Uint8List bytes) async {
    if (kind.isApple) return SaveOutcome.unavailable;
    try {
      final answer = await _channel.invokeMethod<String>(
          'saveFile', {'name': name, 'mime': mime, 'bytes': bytes});
      return SaveOutcome.values.asNameMap()[answer] ?? SaveOutcome.failed;
    } on MissingPluginException {
      return SaveOutcome.unavailable;
    } catch (_) {
      return SaveOutcome.failed;
    }
  }

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method == 'localNetwork') {
      final a = parseLocalNetworkAccess(call.arguments);
      if (a != null) _access.add(a);
    } else if (call.method == 'networks') {
      _networks.add(parseNetworkLinks(call.arguments));
    } else if (call.method == 'volumeKey') {
      final d = call.arguments;
      if (d == 1 || d == -1) _volume.add(d as int);
    }
    return null;
  }

  @override
  Future<void> startLocalNetworkCheck() => _invoke('startLocalNetworkCheck');

  @override
  Future<void> stopLocalNetworkCheck() => _invoke('stopLocalNetworkCheck');

  @override
  Future<void> keysChanged() => _invoke('keysChanged');

  @override
  Future<bool> openSettings() async {
    if (!kind.isApple) return false;
    try {
      return await _channel.invokeMethod<bool>('openSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _invoke(String method) async {
    if (!kind.isApple) return;
    try {
      await _channel.invokeMethod<void>(method);
    } catch (_) {}
  }
}

/// The native side reports "denied" or "granted".
LocalNetworkAccess? parseLocalNetworkAccess(Object? raw) => switch (raw) {
      'denied' => LocalNetworkAccess.denied,
      'granted' => LocalNetworkAccess.granted,
      _ => null,
    };

/// A [DevicePlatform] for tests and for platforms without the channel.
class StaticDevicePlatform implements DevicePlatform {
  StaticDevicePlatform([this.kind = DeviceKind.android]);

  @override
  final DeviceKind kind;

  final _access = StreamController<LocalNetworkAccess>.broadcast();
  int checksStarted = 0;
  int checksStopped = 0;
  int settingsOpened = 0;
  int keyChanges = 0;
  int wifiSettingsOpened = 0;
  bool volumeKeysCaptured = false;

  /// What [currentNetworks] answers. Null, as here, means unknown.
  List<NetworkLink>? links;
  final _networks = StreamController<List<NetworkLink>?>.broadcast();

  /// Pretends the device is on [now] from here on.
  void changeNetworks(List<NetworkLink>? now) => _networks.add(links = now);

  @override
  Stream<List<NetworkLink>?> get networks => _networks.stream;

  @override
  Future<List<NetworkLink>?> currentNetworks() async => links;

  @override
  Future<bool> openWifiSettings() async {
    wifiSettingsOpened++;
    return !kind.isApple;
  }

  final _volume = StreamController<int>.broadcast();

  /// Pretends a volume key was pressed.
  void pressVolumeKey(int delta) => _volume.add(delta);

  @override
  Stream<int> get volumeKeys => _volume.stream;

  @override
  Future<void> captureVolumeKeys(bool on) async => volumeKeysCaptured = on;

  @override
  Future<void> keysChanged() async => keyChanges++;

  /// What the save dialog answers, one per time it opens.
  List<SaveOutcome> saveAnswers = [];
  final savedNames = <String>[];

  @override
  Future<SaveOutcome> saveFile(
      String name, String mime, Uint8List bytes) async {
    savedNames.add(name);
    return saveAnswers.isEmpty ? SaveOutcome.saved : saveAnswers.removeAt(0);
  }

  /// Pretends the OS reported [a].
  void report(LocalNetworkAccess a) => _access.add(a);

  @override
  Stream<LocalNetworkAccess> get localNetwork => _access.stream;

  @override
  Future<void> startLocalNetworkCheck() async => checksStarted++;

  @override
  Future<void> stopLocalNetworkCheck() async => checksStopped++;

  @override
  Future<bool> openSettings() async {
    settingsOpened++;
    return kind.isApple;
  }
}

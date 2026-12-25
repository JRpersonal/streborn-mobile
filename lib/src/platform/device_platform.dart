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

/// The few things the app needs from the platform beyond the plugins: what
/// it runs on, the local network permission state, and opening its settings.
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

  /// Presses of the phone's own volume keys while [captureVolumeKeys] is on:
  /// +1 for up, -1 for down. A held key repeats, at a bounded rate.
  Stream<int> get volumeKeys;

  /// Whether the volume keys control the speaker (true) or the phone. On
  /// only while a speaker's page is on screen.
  Future<void> captureVolumeKeys(bool on);
}

/// [DevicePlatform] over the app's own method channel
/// (`ios/Runner/AppDelegate.swift`, class `StrPlatform`, and Android's
/// `MainActivity`). Android only does the volume keys and says whether it is a
/// TV or a tablet: there is no local network permission before Android 17.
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

  @override
  Stream<LocalNetworkAccess> get localNetwork => _access.stream;

  @override
  Stream<int> get volumeKeys => _volume.stream;

  @override
  Future<void> captureVolumeKeys(bool on) async {
    try {
      await _channel.invokeMethod<void>('captureVolumeKeys', on);
    } catch (_) {}
  }

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method == 'localNetwork') {
      final a = parseLocalNetworkAccess(call.arguments);
      if (a != null) _access.add(a);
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
  bool volumeKeysCaptured = false;
  final _volume = StreamController<int>.broadcast();

  /// Pretends a volume key was pressed.
  void pressVolumeKey(int delta) => _volume.add(delta);

  @override
  Stream<int> get volumeKeys => _volume.stream;

  @override
  Future<void> captureVolumeKeys(bool on) async => volumeKeysCaptured = on;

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

import 'package:flutter/services.dart';

import '../app_version.dart';

/// What the app wrote down when it crashed the last time
/// (`ios/Runner/Crash`, Android's `CrashReports.kt`). It stays on the device
/// until the user sends it as a mail or says no.
abstract class CrashReports {
  /// The report of the last crash, or null when there was none.
  Future<String?> pending();

  /// Throws the report away; the user has decided.
  Future<void> clear();
}

class ChannelCrashReports implements CrashReports {
  const ChannelCrashReports();

  static const _channel = MethodChannel('de.streborn.app/platform');

  @override
  Future<String?> pending() async {
    try {
      final text = await _channel.invokeMethod<String>('crashReport');
      return text == null || text.trim().isEmpty ? null : text;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> clear() async {
    try {
      await _channel.invokeMethod<void>('clearCrashReport');
    } catch (_) {}
  }
}

/// More than this and some mail apps cut the text off or refuse it.
const maxCrashReportLength = 6000;

/// The report as it goes into the mail: without addresses of the home
/// network, which an error text can carry, and short enough for a mail.
String crashReportText(String raw) {
  var s = raw
      .replaceAll('\r\n', '\n')
      .replaceAll(RegExp(r'\b\d{1,3}(\.\d{1,3}){3}\b'), '<address>')
      .replaceAll(
          RegExp(r'\b(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b'), '<address>')
      .replaceAll(RegExp(r'(?<=/Users/|/home/)[^/\s]+'), '<user>')
      .trim();
  if (s.length > maxCrashReportLength) {
    s = '${s.substring(0, maxCrashReportLength)}\n(cut)';
  }
  return s;
}

/// The mail with the report below a space for the user's own words, so the
/// sender sees everything that is sent.
Uri crashReportMail(String address, String report) => Uri.parse(
    'mailto:$address'
    '?subject=${Uri.encodeComponent('ST Reborn app crash report')}'
    '&body=${Uri.encodeComponent('\n\n\nST Reborn $appVersion\n$report')}');

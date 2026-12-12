import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:streborn_mobile/src/discovery/mdns.dart';
import 'package:streborn_mobile/src/discovery/stock.dart';
import 'package:streborn_mobile/src/platform/device_platform.dart';

void main() {
  test('iOS may browse every service type discovery asks for', () {
    // iOS browses only the types listed in NSBonjourServices; a type missing
    // there fails silently on a real iPhone.
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    final start = plist.indexOf('<key>NSBonjourServices</key>');
    expect(start, isNonNegative);
    final block = plist.substring(start, plist.indexOf('</array>', start));
    for (final t in [...strServiceTypes, ...stockServiceTypes]) {
      expect(block, contains('<string>$t</string>'), reason: t);
    }
  });

  test('the native local network states parse', () {
    expect(parseLocalNetworkAccess('denied'), LocalNetworkAccess.denied);
    expect(parseLocalNetworkAccess('granted'), LocalNetworkAccess.granted);
    expect(parseLocalNetworkAccess('other'), isNull);
    expect(parseLocalNetworkAccess(null), isNull);
  });
}

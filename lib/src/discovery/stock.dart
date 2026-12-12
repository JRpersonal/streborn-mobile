/// Stock SoundTouch speakers: speakers on the network that still run only
/// the speaker's own firmware, without STR. The app cannot control them; it
/// only names them in the first-run guide so a new user knows the speakers
/// are there and need STR first.
library;

import 'agent_info.dart';

/// The DNS-SD service type the speaker's own firmware announces (its web API
/// on port 8090). STR speakers announce it as well, since the firmware keeps
/// running underneath the agent, so a sighting alone proves nothing.
const stockServiceType = '_soundtouch._tcp';

/// The variant some SoundTouch firmware builds announce instead. Browsed as
/// well; a sighting is treated exactly like one of [stockServiceType].
const altStockServiceType = '_bose-soundtouch._tcp';

/// Every service type that marks a SoundTouch speaker's own firmware. Keep
/// in step with `NSBonjourServices` in ios/Runner/Info.plist: iOS browses
/// only the types listed there.
const stockServiceTypes = [stockServiceType, altStockServiceType];

/// The port of the speaker firmware's own web API (`GET /info`).
const stockPort = 8090;

/// One speaker that answered as a SoundTouch speaker but not as STR.
class StockSpeaker {
  const StockSpeaker({
    required this.host,
    this.name = '',
    this.type = '',
    this.deviceId = '',
  });

  final String host;
  final String name;

  /// The model as the firmware reports it, e.g. "SoundTouch 10".
  final String type;

  /// Normalised device id from `<info deviceID="...">`, empty if absent.
  final String deviceId;

  /// What the guide calls it: the name, else the model, else the address.
  String get displayName =>
      name.isNotEmpty ? name : (type.isNotEmpty ? type : host);

  /// Identity for de-duplication: the device id, else the address.
  String get key => deviceId.isNotEmpty ? 'id:$deviceId' : 'addr:$host';

  StockSpeaker withFallbackName(String fallback) => name.isNotEmpty
      ? this
      : StockSpeaker(host: host, name: fallback, type: type, deviceId: deviceId);
}

/// What `GET http://<speaker>:8090/info` says. The answer is XML:
/// `<info deviceID="..."><name>Kitchen</name><type>SoundTouch 10</type>...`.
class StockInfo {
  const StockInfo({this.name = '', this.type = '', this.deviceId = ''});

  final String name;
  final String type;
  final String deviceId;

  static final _root = RegExp(r'<info[\s>]');
  static final _deviceId = RegExp(r'''<info[^>]*\sdeviceID\s*=\s*["']([^"']*)["']''');
  static final _name = RegExp(r'<name>([^<]*)</name>');
  static final _type = RegExp(r'<type>([^<]*)</type>');

  /// Parses the `/info` body. Returns null unless it is an `<info>` document
  /// that carries a `<name>` or a `<type>`: a router or NAS that happens to
  /// answer on 8090 is not a speaker.
  static StockInfo? parse(String body) {
    if (body.isEmpty || body.length > AgentInfo.maxBodyBytes) return null;
    if (!_root.hasMatch(body)) return null;
    final name = _unescape(_name.firstMatch(body)?.group(1) ?? '').trim();
    final type = _unescape(_type.firstMatch(body)?.group(1) ?? '').trim();
    if (name.isEmpty && type.isEmpty) return null;
    final id = _deviceId.firstMatch(body)?.group(1) ?? '';
    return StockInfo(
        name: name,
        type: type,
        deviceId: id.isEmpty ? '' : normalizeDeviceId(id));
  }

  static String _unescape(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&');
}

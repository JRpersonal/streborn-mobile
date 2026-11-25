import 'dart:convert';
import 'dart:typed_data';

/// What a running STR agent says about itself on `GET /api/agent/version`.
///
/// The agent answers with a flat JSON object whose values are ALL strings
/// (`map[string]string` on the Go side, internal/webui/agent_admin.go in the
/// main repo). `version` and `build` are always there; `friendlyName`/`model`
/// once the speaker firmware has answered; `deviceID`/`boxDeviceID` on agents
/// that report their identity; plus a set of status flags (`boxHealth`,
/// `presetRows`, `goLibrespot`, `usbStick`, `internet`, ...).
class AgentInfo {
  const AgentInfo({
    required this.version,
    this.build = '',
    this.friendlyName = '',
    this.model = '',
    this.deviceId = '',
    this.boxDeviceId = '',
    this.mdnsName = '',
  });

  final String version;
  final String build;
  final String friendlyName;
  final String model;

  /// The id the agent announces and keys itself on (normalised, see
  /// [normalizeDeviceId]). Empty on agents older than the identity field.
  final String deviceId;

  /// The SoundTouch id the firmware reports, when it differs from [deviceId].
  final String boxDeviceId;

  /// The mDNS host label the speaker answers for, if it runs a responder.
  final String mdnsName;

  /// Every identity this agent is known by. Two sightings with any id in
  /// common are the same speaker.
  Set<String> get ids => {
        if (deviceId.isNotEmpty) deviceId,
        if (boxDeviceId.isNotEmpty) boxDeviceId,
      };

  /// Keys that only an STR agent puts next to `version`. A response needs at
  /// least one of them: a bare `{"version":"..."}` is what half the embedded
  /// web servers on a home network answer, and must not list a printer.
  static const strMarkerKeys = {
    'build',
    'boxHealth',
    'presetRows',
    'goLibrespot',
    'usbStick',
    'internet',
  };

  /// Upper bound for a version body. A real one is well under 4 KB.
  static const maxBodyBytes = 64 * 1024;

  /// Parses a decoded JSON value and returns null unless it looks like an STR
  /// agent: a JSON object, every value a string, a non-empty `version`, and at
  /// least one of [strMarkerKeys].
  static AgentInfo? fromJson(Object? decoded) {
    if (decoded is! Map) return null;
    final m = <String, String>{};
    for (final e in decoded.entries) {
      final k = e.key;
      final v = e.value;
      // The Go handler only ever emits strings. A number, bool, list or nested
      // object means some other service answered on this port.
      if (k is! String || v is! String) return null;
      m[k] = v;
    }
    final version = (m['version'] ?? '').trim();
    if (version.isEmpty || version.length > 64) return null;
    if (!strMarkerKeys.any(m.containsKey)) return null;
    final id = normalizeDeviceId(m['deviceID'] ?? '');
    var boxId = normalizeDeviceId(m['boxDeviceID'] ?? '');
    if (boxId == id) boxId = '';
    return AgentInfo(
      version: version,
      build: (m['build'] ?? '').trim(),
      friendlyName: (m['friendlyName'] ?? '').trim(),
      model: (m['model'] ?? '').trim(),
      deviceId: id,
      boxDeviceId: boxId,
      mdnsName: (m['mdnsName'] ?? '').trim(),
    );
  }

  /// Parses a raw response body. Returns null for anything that is not JSON
  /// or not an STR agent.
  static AgentInfo? parse(String body) {
    if (body.isEmpty || body.length > maxBodyBytes) return null;
    try {
      return fromJson(jsonDecode(body));
    } on FormatException {
      return null;
    }
  }
}

/// Normalises a device id the way the agent does: upper case, no separators.
/// The agent announces the MAC-derived id as `AABBCCDDEEFF`; stock firmware
/// and older clients sometimes write `aa:bb:cc:dd:ee:ff`.
String normalizeDeviceId(String raw) =>
    raw.trim().toUpperCase().replaceAll(RegExp(r'[:\-\s.]'), '');

/// The fields an STR agent announces in its DNS-SD TXT record
/// (discovery/discovery.go `txtRecord` in the main repo):
/// `version`, `build`, `deviceID`, `boxDeviceID`, `model`, `friendlyName`,
/// `path=/api`.
class TxtRecord {
  const TxtRecord({
    this.deviceId = '',
    this.boxDeviceId = '',
    this.model = '',
    this.friendlyName = '',
    this.version = '',
    this.build = '',
  });

  final String deviceId;
  final String boxDeviceId;
  final String model;
  final String friendlyName;
  final String version;
  final String build;

  Set<String> get ids => {
        if (deviceId.isNotEmpty) deviceId,
        if (boxDeviceId.isNotEmpty) boxDeviceId,
      };

  static const empty = TxtRecord();

  /// Parses the TXT map the nsd plugin hands over. Keys are matched
  /// case-insensitively and the first value for a field wins, mirroring the
  /// Go browser. Values are UTF-8 (a speaker called "Küche" arrives as the raw
  /// bytes C3 BC); malformed bytes are replaced rather than dropped.
  static TxtRecord parse(Map<String, Uint8List?>? txt) {
    if (txt == null || txt.isEmpty) return empty;
    String deviceId = '', boxDeviceId = '', model = '', name = '';
    String version = '', build = '';
    for (final e in txt.entries) {
      final raw = e.value;
      if (raw == null) continue;
      final v = utf8.decode(raw, allowMalformed: true).trim();
      if (v.isEmpty) continue;
      switch (e.key.toLowerCase()) {
        case 'deviceid':
        case 'mac':
          if (deviceId.isEmpty) deviceId = normalizeDeviceId(v);
        case 'boxdeviceid':
          if (boxDeviceId.isEmpty) boxDeviceId = normalizeDeviceId(v);
        case 'model':
          if (model.isEmpty) model = v;
        case 'friendlyname':
        case 'name':
          if (name.isEmpty) name = v;
        case 'version':
          if (version.isEmpty) version = v;
        case 'build':
          if (build.isEmpty) build = v;
      }
    }
    if (boxDeviceId == deviceId) boxDeviceId = '';
    return TxtRecord(
      deviceId: deviceId,
      boxDeviceId: boxDeviceId,
      model: model,
      friendlyName: name,
      version: version,
      build: build,
    );
  }
}

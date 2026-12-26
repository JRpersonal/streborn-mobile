import 'stereo_pair.dart';

/// How a speaker came onto the list. A speaker can carry several.
enum DiscoverySource { mdns, peer, scan, lastKnown, manual }

/// One STR speaker as the app knows it.
///
/// [verified] means: during the current discovery run, `/api/agent/version`
/// at [host]:[port] answered as an STR agent with this speaker's identity. A
/// speaker that is only remembered from an earlier session is shown as "last
/// seen" until that happens.
class Speaker {
  Speaker({
    required this.host,
    required this.port,
    Set<String>? ids,
    this.name = '',
    this.model = '',
    this.version = '',
    Set<DiscoverySource>? sources,
    this.verified = false,
    this.lastSeen,
  })  : ids = ids ?? <String>{},
        sources = sources ?? <DiscoverySource>{};

  String host;
  int port;
  final Set<String> ids;
  String name;
  String model;
  String version;
  final Set<DiscoverySource> sources;
  bool verified;
  DateTime? lastSeen;

  /// The stereo pair this speaker is half of, as it said itself in this run.
  /// A pair may be gone by the next start, so a stored one only comes back as
  /// [rememberedPair].
  StereoPair? pair;

  /// The pair the speaker reported last, until it is asked again. The list on
  /// screen ignores it; Siri reads it from the stored record.
  StereoPair? rememberedPair;

  /// A stable key for lists and persistence: the smallest id, or the address
  /// for an agent too old to report one.
  String get key {
    if (ids.isEmpty) return 'addr:$host';
    final sorted = ids.toList()..sort();
    return 'id:${sorted.first}';
  }

  /// The phone page the agent serves at its root.
  Uri get pageUrl => Uri(scheme: 'http', host: host, port: port, path: '/');

  String get address => '$host:$port';

  String get displayName => name.isNotEmpty ? name : host;

  /// Same physical speaker: an id in common, or, when either side has no id
  /// at all, the same host.
  bool sameSpeaker(Speaker other) {
    if (ids.isNotEmpty && other.ids.isNotEmpty) {
      return ids.any(other.ids.contains);
    }
    return host == other.host;
  }

  /// The iPhone app's Siri actions read this format too
  /// (ios/Runner/Siri/SpeakerBook.swift): change both sides, and
  /// ios/RunnerTests/speakers.v1.json with them.
  Map<String, Object?> toJson() => {
        'host': host,
        'port': port,
        'ids': ids.toList()..sort(),
        'name': name,
        'model': model,
        'version': version,
        'lastSeen': lastSeen?.toUtc().toIso8601String(),
        'pair': ?(pair ?? rememberedPair)?.toJson(),
      };

  /// Restores a remembered speaker. Returns null for a record that does not
  /// hold a usable address. Restored speakers are never [verified].
  static Speaker? fromJson(Object? json) {
    if (json is! Map) return null;
    final host = json['host'];
    final port = json['port'];
    if (host is! String || host.isEmpty) return null;
    if (port is! int || port < 1 || port > 65535) return null;
    final ids = <String>{};
    final rawIds = json['ids'];
    if (rawIds is List) {
      for (final i in rawIds) {
        if (i is String && i.isNotEmpty) ids.add(i);
      }
    }
    String str(String k) => json[k] is String ? json[k] as String : '';
    final seen = json['lastSeen'];
    return Speaker(
      host: host,
      port: port,
      ids: ids,
      name: str('name'),
      model: str('model'),
      version: str('version'),
      sources: {DiscoverySource.lastKnown},
      lastSeen: seen is String ? DateTime.tryParse(seen) : null,
    )..rememberedPair = StereoPair.fromJson(json['pair']);
  }
}

import 'dart:convert';

import 'agent_info.dart';

/// Two SoundTouch 10 joined as left and right. To their owner they are one
/// speaker, so the list shows them as one entry.
class StereoPair {
  const StereoPair(
      {required this.name, required this.masterId, required this.memberIds});

  /// The pair's own name, may be empty.
  final String name;

  /// The half that takes the commands, normalised like [Speaker.ids].
  final String masterId;
  final Set<String> memberIds;

  Map<String, Object?> toJson() => {
        'name': name,
        'master': masterId,
        'members': memberIds.toList()..sort(),
      };

  /// Restores what [toJson] stored, or null.
  static StereoPair? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['name'], master = json['master'];
    final members = json['members'];
    if (master is! String || members is! List) return null;
    final ids = members.whereType<String>().toSet();
    if (ids.length != 2 || !ids.contains(master)) return null;
    return StereoPair(
        name: name is String ? name : '', masterId: master, memberIds: ids);
  }

  /// Reads the `stereo` part of `GET /api/box/zone`. Null when the speaker is
  /// in no pair, or in one the firmware reports as broken: then each half is
  /// better off as its own entry.
  static StereoPair? parseZone(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return null;
    }
    final g = decoded is Map ? decoded['stereo'] : null;
    if (g is! Map) return null;
    String str(Object? v) => v is String ? v.trim() : '';
    if (str(g['status']).toUpperCase().contains('ERROR')) return null;
    final ids = <String>{
      if (g['members'] case final List<Object?> members)
        for (final m in members)
          if (m is Map) normalizeDeviceId(str(m['deviceID'])),
    }..remove('');
    final master = normalizeDeviceId(str(g['masterDeviceID']));
    if (ids.length != 2 || !ids.contains(master)) return null;
    return StereoPair(name: str(g['name']), masterId: master, memberIds: ids);
  }
}

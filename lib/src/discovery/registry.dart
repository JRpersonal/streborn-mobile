import 'package:flutter/foundation.dart';

import 'agent_info.dart';
import 'speaker.dart';
import 'stereo_pair.dart';

/// The merged speaker list. Every discovery mechanism reports into it; it
/// de-duplicates by the agent's identity so a speaker found by mDNS, named by
/// a peer, hit by the subnet scan and remembered from last time shows once.
///
/// Identity rules:
///  * Two sightings that share any device id (`deviceID` or `boxDeviceID`,
///    normalised) are the same speaker, whatever their addresses.
///  * A sighting without any id (an agent older than the identity field) is
///    matched by host.
///  * Two sightings with ids that have nothing in common are different
///    speakers even at the same address: routers hand a released address to
///    the next speaker that asks, so an address alone proves nothing.
class SpeakerRegistry extends ChangeNotifier {
  SpeakerRegistry({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final List<Speaker> _items = [];

  /// Verified speakers first, then by name, then by address.
  List<Speaker> get speakers {
    final out = List<Speaker>.of(_items);
    out.sort((a, b) {
      if (a.verified != b.verified) return a.verified ? -1 : 1;
      final n = a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
      if (n != 0) return n;
      return a.address.compareTo(b.address);
    });
    return out;
  }

  /// [speakers] for the list on screen: of a stereo pair only the half that
  /// takes the commands. The other half stays out only while both answered in
  /// this run, so a speaker never disappears because its partner is off.
  List<Speaker> get entries =>
      [for (final s in speakers) if (!_isFollower(s)) s];

  /// The other half of [s]'s stereo pair, when both answered in this run.
  Speaker? partnerOf(Speaker s) {
    if (!s.verified) return null;
    for (final o in _items) {
      if (identical(o, s) || !o.verified) continue;
      final p = s.pair ?? o.pair;
      if (p != null &&
          s.ids.any(p.memberIds.contains) &&
          o.ids.any(p.memberIds.contains)) {
        return o;
      }
    }
    return null;
  }

  bool _isFollower(Speaker s) {
    final other = partnerOf(s);
    final p = s.pair ?? other?.pair;
    return other != null && p != null && !s.ids.contains(p.masterId);
  }

  /// Notes what the speaker at [host] said about being in a stereo pair.
  void setPair(String host, StereoPair? pair) {
    for (final s in _items) {
      if (s.host != host || !s.verified) continue;
      s.rememberedPair = null;
      if (s.pair == null && pair == null) return;
      s.pair = pair;
      notifyListeners();
      return;
    }
  }

  /// How much longer than the others a speaker must have been away before
  /// [onlySpeaker] takes it for sold or packed away.
  static const goneAfter = Duration(days: 30);

  /// The newest sighting from an earlier session. "Away" is measured against
  /// it, not against today: after a long holiday every speaker is long unseen.
  DateTime? _newestRemembered;

  bool _gone(Speaker s) {
    final seen = s.lastSeen, newest = _newestRemembered;
    return !s.verified &&
        seen != null &&
        newest != null &&
        newest.difference(seen) > goneAfter;
  }

  /// The one speaker of this home, answering or not; null when there is none
  /// or a choice. A stereo pair is one speaker, here also as remembered from
  /// last time, and then it is the half that takes the commands. A speaker
  /// long gone does not count until it answers again.
  Speaker? get onlySpeaker {
    final known = [for (final s in _items) if (!_gone(s)) s];
    if (known.length == 1) return known.single;
    if (known.length != 2) return null;
    final [a, b] = known;
    // Remembered, both must say so: a half that has answered meanwhile and is
    // in no pair any more has dropped its memory of it.
    final p = a.pair ??
        b.pair ??
        (b.rememberedPair == null ? null : a.rememberedPair);
    if (p == null ||
        !a.ids.any(p.memberIds.contains) ||
        !b.ids.any(p.memberIds.contains)) {
      return null;
    }
    return a.ids.contains(p.masterId) ? a : b;
  }

  bool get isEmpty => _items.isEmpty;
  bool get anyVerified => _items.any((s) => s.verified);

  /// True when a speaker was verified at [host] in the current run.
  bool isVerifiedHost(String host) =>
      _items.any((s) => s.verified && s.host == host);

  /// The known speaker that is the same physical speaker as [probe], if any.
  Speaker? find(Speaker probe) {
    for (final s in _items) {
      if (s.sameSpeaker(probe)) return s;
    }
    return null;
  }

  /// Adds speakers remembered from an earlier session. They stay unverified;
  /// one that matches a speaker already on the list only contributes what the
  /// list does not know yet.
  void addRemembered(Iterable<Speaker> remembered) {
    var changed = false;
    for (final r in remembered) {
      final seen = r.lastSeen, newest = _newestRemembered;
      if (seen != null && (newest == null || seen.isAfter(newest))) {
        _newestRemembered = seen;
      }
      final existing = find(r);
      if (existing == null) {
        r.verified = false;
        r.sources.add(DiscoverySource.lastKnown);
        _items.add(r);
        changed = true;
        continue;
      }
      existing.ids.addAll(r.ids);
      existing.sources.add(DiscoverySource.lastKnown);
      if (existing.name.isEmpty) existing.name = r.name;
      if (existing.model.isEmpty) existing.model = r.model;
      if (existing.pair == null) existing.rememberedPair ??= r.rememberedPair;
      final before = existing.lastSeen;
      if (seen != null && (before == null || seen.isAfter(before))) {
        existing.lastSeen = seen;
      }
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// Marks every speaker unverified: the start of a new discovery run. They
  /// stay on the list as "last seen" until something confirms them again.
  void markAllUnverified() {
    var changed = false;
    for (final s in _items) {
      if (s.verified) {
        s.verified = false;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// Records that [info] answered as an STR agent at [host]:[port].
  ///
  /// [txt] is the mDNS TXT record of the same service, when the sighting came
  /// from mDNS: it fills in what an older agent's version answer leaves out.
  /// [fallbackName] (the mDNS instance or a peer's name) is used only when
  /// nothing better is known.
  Speaker recordVerified({
    required String host,
    required int port,
    required AgentInfo info,
    required DiscoverySource source,
    TxtRecord txt = TxtRecord.empty,
    String fallbackName = '',
  }) {
    final ids = info.ids.isNotEmpty ? info.ids : txt.ids;
    final candidate = Speaker(host: host, port: port, ids: {...ids});
    final matches = _items.where((s) => s.sameSpeaker(candidate)).toList();

    final Speaker target;
    if (matches.isEmpty) {
      target = candidate;
      _items.add(target);
    } else {
      target = matches.first;
      // A sighting can bridge two records the list held apart, e.g. a
      // remembered id-less entry at this host and an mDNS entry with the id.
      for (final other in matches.skip(1)) {
        target.ids.addAll(other.ids);
        target.sources.addAll(other.sources);
        if (target.name.isEmpty) target.name = other.name;
        if (target.model.isEmpty) target.model = other.model;
        _items.remove(other);
      }
      target.ids.addAll(ids);
    }

    target
      ..host = host
      ..port = port
      ..version = info.version
      ..verified = true
      ..lastSeen = _clock();
    target.sources.add(source);

    if (info.friendlyName.isNotEmpty) {
      target.name = info.friendlyName;
    } else if (target.name.isEmpty) {
      target.name = txt.friendlyName.isNotEmpty ? txt.friendlyName : fallbackName;
    }
    if (info.model.isNotEmpty) {
      target.model = info.model;
    } else if (target.model.isEmpty) {
      target.model = txt.model;
    }

    notifyListeners();
    return target;
  }
}

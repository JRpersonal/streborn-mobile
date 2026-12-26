import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'speaker.dart';

/// Remembers speakers across app starts, and which one was opened last.
abstract class SpeakerStore {
  Future<List<Speaker>> loadSpeakers();
  Future<void> saveSpeakers(List<Speaker> speakers);
  Future<Speaker?> loadLastChosen();
  Future<void> saveLastChosen(Speaker speaker);
}

/// [SpeakerStore] on shared_preferences. Only what is needed to find a
/// speaker again is stored: address, ids, name, model, agent version, when
/// it was last seen. Nothing leaves the phone.
class PrefsSpeakerStore implements SpeakerStore {
  // shared_preferences stores this as "flutter.speakers.v1", which is what
  // Siri reads on the iPhone (ios/Runner/Siri/SpeakerBook.swift).
  static const _speakersKey = 'speakers.v1';
  static const _lastChosenKey = 'lastChosen.v1';

  /// Upper bound on remembered speakers. A house rarely has more than ten.
  static const maxRemembered = 32;

  @override
  Future<List<Speaker>> loadSpeakers() async {
    final prefs = await SharedPreferences.getInstance();
    return decodeSpeakers(prefs.getString(_speakersKey));
  }

  @override
  Future<void> saveSpeakers(List<Speaker> speakers) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_speakersKey, encodeSpeakers(speakers));
  }

  @override
  Future<Speaker?> loadLastChosen() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_lastChosenKey);
    if (raw == null) return null;
    try {
      return Speaker.fromJson(jsonDecode(raw));
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> saveLastChosen(Speaker speaker) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastChosenKey, jsonEncode(speaker.toJson()));
  }

  /// Most recently seen first, capped at [maxRemembered].
  static String encodeSpeakers(List<Speaker> speakers) {
    final sorted = List<Speaker>.of(speakers)
      ..sort((a, b) => (b.lastSeen ?? DateTime(0)).compareTo(a.lastSeen ?? DateTime(0)));
    return jsonEncode([
      for (final s in sorted.take(maxRemembered)) s.toJson(),
    ]);
  }

  static List<Speaker> decodeSpeakers(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return [];
    }
    if (decoded is! List) return [];
    return [
      for (final e in decoded) ?Speaker.fromJson(e),
    ];
  }
}

/// In-memory [SpeakerStore] for tests.
class MemorySpeakerStore implements SpeakerStore {
  List<Speaker> speakers = [];
  Speaker? lastChosen;

  @override
  Future<List<Speaker>> loadSpeakers() async => [
        for (final s in speakers) ?Speaker.fromJson(s.toJson()),
      ];

  @override
  Future<void> saveSpeakers(List<Speaker> list) async {
    speakers = [for (final s in list) ?Speaker.fromJson(s.toJson())];
  }

  @override
  Future<Speaker?> loadLastChosen() async => lastChosen;

  @override
  Future<void> saveLastChosen(Speaker speaker) async => lastChosen = speaker;
}

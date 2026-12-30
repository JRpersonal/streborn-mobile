import Foundation

/// The speakers the app remembers, as Siri and Shortcuts see them. Intents run
/// without the Flutter engine, so this reads what `PrefsSpeakerStore`
/// (lib/src/discovery/speaker_store.dart) wrote. Both sides test against
/// ios/RunnerTests/speakers.v1.json; change the format on both.
struct SavedSpeaker: Equatable {
  var ids: [String]
  var name: String
  var host: String
  var port: Int
  var pair: SavedPair?
  /// Ids of the other half once a stereo pair is folded into one entry.
  var partnerIds: [String] = []

  /// The same key as `Speaker.key` in Dart: the smallest id, or the address
  /// for an agent too old to report one.
  var key: String {
    if let first = ids.min() { return "id:\(first)" }
    return "addr:\(host)"
  }

  var displayName: String { name.isEmpty ? host : name }

  func has(key: String) -> Bool {
    key == self.key || (ids + partnerIds).contains { "id:\($0)" == key }
  }
}

struct SavedPair: Equatable {
  var name: String
  var master: String
  var members: [String]
}

enum SpeakerBook {
  /// shared_preferences' own prefix plus the key of `PrefsSpeakerStore`.
  static let defaultsKey = "flutter.speakers.v1"

  static func raw(_ defaults: UserDefaults = .standard) -> String? {
    defaults.string(forKey: defaultsKey)
  }

  static func load(_ defaults: UserDefaults = .standard) -> [SavedSpeaker] {
    fold(parse(raw(defaults)))
  }

  /// Records without a usable address are skipped, as in `Speaker.fromJson`.
  static func parse(_ raw: String?) -> [SavedSpeaker] {
    guard let raw = raw,
      let list = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [Any]
    else { return [] }
    return list.compactMap { entry in
      guard let m = entry as? [String: Any],
        let host = m["host"] as? String, !host.isEmpty,
        let port = m["port"] as? Int, (1...65535).contains(port)
      else { return nil }
      var pair: SavedPair?
      if let p = m["pair"] as? [String: Any], let master = p["master"] as? String {
        pair = SavedPair(
          name: p["name"] as? String ?? "", master: master, members: strings(p["members"]))
      }
      return SavedSpeaker(
        ids: strings(m["ids"]), name: m["name"] as? String ?? "", host: host, port: port,
        pair: pair)
    }
  }

  /// A stereo pair is one speaker to its owner, and only one half takes the
  /// commands: that half stays, under the pair's name.
  static func fold(_ speakers: [SavedSpeaker]) -> [SavedSpeaker] {
    var out = speakers
    for pair in speakers.compactMap(\.pair) {
      guard let master = out.firstIndex(where: { $0.ids.contains(pair.master) }),
        let other = out.firstIndex(where: { s in
          !s.ids.contains(pair.master) && s.ids.contains { pair.members.contains($0) }
        })
      else { continue }
      out[master].partnerIds = out[other].ids
      out[master].name =
        pair.name.isEmpty
        ? "\(out[master].displayName) + \(out[other].displayName)" : pair.name
      out.remove(at: other)
    }
    return out.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
  }

  /// Exact names first; otherwise names that contain the words, or are
  /// contained in them ("the kitchen speaker").
  static func matching<T>(_ text: String, in items: [T], name: (T) -> String) -> [T] {
    let wanted = simplified(text)
    guard !wanted.isEmpty else { return [] }
    let exact = items.filter { simplified(name($0)) == wanted }
    if !exact.isEmpty { return exact }
    return items.filter {
      let n = simplified(name($0))
      return !n.isEmpty && (n.contains(wanted) || wanted.contains(n))
    }
  }

  static func simplified(_ s: String) -> String {
    s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
      .components(separatedBy: CharacterSet.alphanumerics.inverted)
      .filter { !$0.isEmpty }
      .joined(separator: " ")
  }

  /// Same as `normalizeDeviceId` in Dart.
  static func normalizedId(_ raw: String) -> String {
    String(raw.uppercased().filter { !":-. \t\r\n".contains($0) })
  }

  private static func strings(_ v: Any?) -> [String] {
    (v as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty }
  }
}

/// One of a speaker's keys 1 to 12 that holds something.
struct SpeakerKey: Equatable, Codable {
  var slot: Int
  var name: String

  /// `GET /api/presets`: a list of objects with `slot` and `name`.
  static func parse(_ data: Data) -> [SpeakerKey]? {
    guard let list = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return nil }
    return list.compactMap { entry in
      guard let m = entry as? [String: Any], let slot = m["slot"] as? Int,
        (1...12).contains(slot)
      else { return nil }
      let name = (m["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      return SpeakerKey(slot: slot, name: name)
    }.sorted { $0.slot < $1.slot }
  }
}

/// Identifies a station in a shortcut: speaker, key and the name the key had.
/// The name is part of it so that a key given to another station later is
/// noticed instead of playing the wrong one.
struct StationRef: Equatable {
  var speakerKey: String
  var slot: Int
  var name: String

  var id: String { "\(speakerKey)|\(slot)|\(name)" }

  init(speakerKey: String, slot: Int, name: String) {
    self.speakerKey = speakerKey
    self.slot = slot
    self.name = name
  }

  init?(id: String) {
    let parts = id.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
    guard parts.count == 3, let slot = Int(parts[1]) else { return nil }
    self.init(speakerKey: String(parts[0]), slot: slot, name: String(parts[2]))
  }

  /// The key that holds this station now: the same key, or the one it moved to.
  func currentSlot(in keys: [SpeakerKey]) -> Int? {
    if keys.contains(where: { $0.slot == slot && $0.name == name }) { return slot }
    return keys.first { $0.name == name }?.slot
  }
}

/// Apple allows 1000 trigger phrases per app, and a phrase with a parameter
/// counts once for every name it can hold. Whether synonyms and the app's
/// other names (INAlternativeAppNames) count too is not documented, so here
/// they do. test/siri_test.dart holds the numbers to the phrases in
/// SpeakerShortcuts.swift and to Info.plist.
enum PhraseBudget {
  /// "ST Reborn" and the three other names.
  static let appNames = 4
  /// For each of the app's names: 960 in all.
  static let limit = 240
  static let perStation = 6
  static let perSpeaker = 10
  /// Phrases without a name, and those with a key number times 12.
  static let fixed = 45

  /// How many station names Siri can be given next to this many speakers.
  /// From 20 speakers on their own names fill the budget and none are left.
  static func stationNames(speakers: Int) -> Int {
    max(0, (limit - fixed - perSpeaker * speakers) / perStation)
  }

  /// Which of these stations to give to Siri when not all fit: every name
  /// once before the same name on a second speaker. Keeps the order.
  static func fitting(_ names: [String], room: Int) -> [Int] {
    guard names.count > room else { return Array(names.indices) }
    var seen = Set<String>()
    var first: [Int] = []
    var again: [Int] = []
    for (i, name) in names.enumerated() {
      if seen.insert(SpeakerBook.simplified(name)).inserted {
        first.append(i)
      } else {
        again.append(i)
      }
    }
    return (first + again).prefix(room).sorted()
  }
}

/// The call sign people say instead of the whole name: "WRTI" for
/// "WRTI Classical".
enum ShortName {
  /// Written in capitals, but not a name on their own.
  private static let words: Set<String> = ["RADIO", "THE"]

  /// One entry per name; nil where there is no call sign, or where it would
  /// also fit a station with another name ("BBC" with two BBC stations, "WDR"
  /// next to "WDR5").
  static func all(_ names: [String]) -> [String?] {
    let known = Set(names.map(SpeakerBook.simplified))
    return names.map { name in
      guard let short = callSign(of: name) else { return nil }
      let own = SpeakerBook.simplified(name)
      let word = SpeakerBook.simplified(short)
      let shared = known.contains { other in
        other != own
          && other.split(separator: " ").contains {
            $0.hasPrefix(word) && $0.dropFirst(word.count).allSatisfy(\.isNumber)
          }
      }
      return shared ? nil : short
    }
  }

  static func callSign(of name: String) -> String? {
    let first = String(name.prefix { $0.isLetter || $0.isNumber })
    let rest = name.dropFirst(first.count)
    guard (3...5).contains(first.count), first.filter(\.isLetter).count >= 2,
      first.allSatisfy({ $0.isUppercase || $0.isNumber }), !words.contains(first)
    else { return nil }
    // In a name all in capitals the first word may be any word ("TOP 40"),
    // unless only the band or the frequency follows ("WRTI 90.1 FM").
    let parts = rest.split { $0.isWhitespace || "-,()".contains($0) }
    guard !parts.isEmpty,
      rest.contains(where: \.isLowercase)
        || parts.allSatisfy({ ["FM", "AM", "HD"].contains($0) || ($0.contains(".") && Double($0) != nil) })
    else { return nil }
    return first
  }
}

/// The keys last read from each speaker, so that Siri knows the station names
/// while a speaker does not answer.
enum KeyCache {
  static let defaultsKey = "siri.keys.v1"

  static func load(_ defaults: UserDefaults = .standard) -> [String: [SpeakerKey]] {
    guard let data = defaults.data(forKey: defaultsKey) else { return [:] }
    return (try? JSONDecoder().decode([String: [SpeakerKey]].self, from: data)) ?? [:]
  }

  static func save(_ keys: [String: [SpeakerKey]], _ defaults: UserDefaults = .standard) {
    guard keys != load(defaults), let data = try? JSONEncoder().encode(keys) else { return }
    defaults.set(data, forKey: defaultsKey)
  }
}

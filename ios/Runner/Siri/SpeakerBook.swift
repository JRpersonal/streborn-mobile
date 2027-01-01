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
  /// contained in them ("the kitchen speaker"). "WDR2" and "WDR 2" are the same.
  static func matching<T>(_ text: String, in items: [T], name: (T) -> String) -> [T] {
    let wanted = glued(text)
    guard !wanted.isEmpty else { return [] }
    let exact = items.filter { glued(name($0)) == wanted }
    if !exact.isEmpty { return exact }
    return items.filter {
      let n = glued(name($0))
      return !n.isEmpty && (holds(n, wanted) || holds(wanted, n))
    }
  }

  /// `simplified` without the spaces between letters and digits.
  static func glued(_ s: String) -> String {
    let c = Array(simplified(s))
    return String(
      c.indices.filter { i in
        guard c[i] == " ", i > 0, i + 1 < c.count else { return true }
        return c[i - 1].isNumber == c[i + 1].isNumber
      }.map { c[$0] })
  }

  /// Whether [part] is in [all] without cutting a number in two: "Radio 1" is
  /// not in "Radio 100".
  private static func holds(_ all: String, _ part: String) -> Bool {
    var from = all.startIndex
    while let r = all.range(of: part, range: from..<all.endIndex) {
      let before = r.lowerBound > all.startIndex ? all[all.index(before: r.lowerBound)] : " "
      let after = r.upperBound < all.endIndex ? all[r.upperBound] : " "
      if !(before.isNumber && part.first!.isNumber), !(after.isNumber && part.last!.isNumber) {
        return true
      }
      from = all.index(after: r.lowerBound)
    }
    return false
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

/// What a key is called wherever a person reads or hears it: "3" for key 3,
/// and "33" for key 3 pressed twice, so slots 7 to 12 are 11, 22, 33, 44, 55
/// and 66. The number says what to press. Slots stay 1 to 12 in every call to
/// the speaker. The same as `presets.KeyName` in the STR agent.
enum KeyName {
  static func number(of slot: Int) -> Int { twice(slot).map { $0 * 11 } ?? slot }

  /// The key to press twice for this slot; nil on the first row.
  static func twice(_ slot: Int) -> Int? { slot > 6 ? slot - 6 : nil }
}

/// One of a speaker's keys, slot 1 to 12, that holds something.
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
/// counts once for every name it can hold; synonyms are counted here as well.
/// Whether the app's other names (INAlternativeAppNames) count again is
/// unknown: Apple does not say, and here they do not. test/siri_test.dart
/// holds the numbers to the phrases in SpeakerShortcuts.swift.
enum PhraseBudget {
  static let limit = 900
  static let perStation = 6
  static let perSpeaker = 10
  /// Phrases without a name, and those with a key number times 17: twelve keys
  /// and the former names of five (`KeyNumber`).
  static let fixed = 66

  /// How many station names Siri can be given next to this many speakers.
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

  /// The short names that still fit next to the whole ones: the best one of
  /// every station before the second one of any.
  static func fitting(short: [[String]], room: Int) -> [[String]] {
    var left = max(0, room)
    var out = short.map { _ in [String]() }
    for turn in 0..<(short.map(\.count).max() ?? 0) {
      for (i, names) in short.enumerated() where turn < names.count && left > 0 {
        out[i].append(names[turn])
        left -= 1
      }
    }
    return out
  }
}

/// What people say instead of the whole name: "WRTI" for "WRTI Classical",
/// "WDR 2" for "WDR 2 Rheinland". A number is also given in its other spelling
/// ("WDR2", "SWR 3"), because nobody knows which one Siri writes down.
enum ShortName {
  /// Written in capitals, but not a name on their own.
  private static let words: Set<String> = ["RADIO", "THE"]

  /// For every name its short names, best first, a call sign without its number
  /// last ("WDR" for "WDR 2 Rheinland"). Empty where there is none, or
  /// where it would also fit a station with another name ("BBC" with two BBC
  /// stations, "WDR" next to "WDR5", "WDR 2" with two regions of WDR 2).
  static func all(_ names: [String]) -> [[String]] {
    let known = Set(names.map(runs))
    return names.map { name in
      let own = runs(name)
      let free = { (said: [String]) in
        !said.isEmpty && !known.contains { $0 != own && contains($0, said) }
      }
      let sign = callSign(of: name)
      let base = numbered(name) ?? sign ?? name
      let said = runs(base)
      guard free(said) else { return [] }
      let bare = sign.flatMap { runs($0) != said && free(runs($0)) ? $0 : nil }
      let whole = SpeakerBook.simplified(name)
      return [base, respaced(said, like: base), bare].compactMap { $0 }
        .filter { SpeakerBook.simplified($0) != whole }
    }
  }

  /// "wdr2 rheinland" and "WDR 2 Rheinland" both give [wdr, 2, rheinland].
  static func runs(_ name: String) -> [String] {
    var out: [String] = []
    var last: Character = " "
    for c in SpeakerBook.simplified(name) {
      if c != " " {
        if last == " " || last.isNumber != c.isNumber {
          out.append(String(c))
        } else {
          out[out.count - 1].append(c)
        }
      }
      last = c
    }
    return out
  }

  private static func contains(_ all: [String], _ part: [String]) -> Bool {
    guard all.count >= part.count else { return false }
    return (0...(all.count - part.count)).contains { Array(all[$0..<($0 + part.count)]) == part }
  }

  /// One or two words and a number at the start: "NDR 2", "BBC Radio 2". Not
  /// a frequency ("90.1", "98 FM") and not "80s".
  private static func numbered(_ name: String) -> String? {
    let pattern =
      #"^(?:\p{L}+[\s-]+)?\p{L}+[\s-]*[0-9]{1,3}(?![\p{L}0-9]|[.,:/][0-9]|\s*(?:FM|AM|HD|MHz)\b)"#
    return name.range(of: pattern, options: .regularExpression).map { String(name[$0]) }
  }

  /// "WDR 2" as "WDR2", "SWR3" as "SWR 3", "1LIVE" as "1 LIVE".
  private static func respaced(_ runs: [String], like base: String) -> String? {
    guard runs.count == 2,
      let letters = runs.first(where: { $0.allSatisfy(\.isLetter) }), (2...4).contains(letters.count),
      let number = runs.first(where: { $0.allSatisfy(\.isNumber) }), number.count <= 3
    else { return nil }
    let kept = base.filter { $0.isLetter || $0.isNumber }
    guard kept.count == base.count else { return kept }
    return "\(kept.prefix(runs[0].count)) \(kept.dropFirst(runs[0].count))"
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

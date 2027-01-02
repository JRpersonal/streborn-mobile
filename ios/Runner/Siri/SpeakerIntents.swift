import AppIntents
import Foundation

// The actions Siri and the Shortcuts app offer. They live in the app itself
// and run in its process without opening it: no extension, no Siri
// entitlement. Every text here is a key in the Localizable.strings files next
// to InfoPlist.strings; test/siri_strings_test.dart keeps them complete.

// MARK: - Speakers and stations

@available(iOS 16.0, *)
struct SpeakerEntity: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Speaker"
  static var defaultQuery = SpeakerQuery()

  var id: String
  var name: String

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

  init(_ s: SavedSpeaker) {
    id = s.key
    name = s.displayName
  }
}

@available(iOS 16.0, *)
struct SpeakerQuery: EntityStringQuery {
  func entities(for identifiers: [String]) async throws -> [SpeakerEntity] {
    let book = SpeakerBook.load()
    return identifiers.compactMap { id in
      book.first { $0.has(key: id) }.map {
        var e = SpeakerEntity($0)
        e.id = id
        return e
      }
    }
  }

  func entities(matching string: String) async throws -> [SpeakerEntity] {
    SpeakerBook.matching(string, in: SpeakerBook.load(), name: \.displayName)
      .map(SpeakerEntity.init)
  }

  func suggestedEntities() async throws -> [SpeakerEntity] {
    SpeakerBook.load().map(SpeakerEntity.init)
  }
}

/// What lies on one key of one speaker.
@available(iOS 16.0, *)
struct StationEntity: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Station"
  static var defaultQuery = StationQuery()

  var ref: StationRef
  var speakerName: String
  /// What people say for short (`ShortName`). Siri knows it from iOS 17 on.
  var short: [String] = []

  var id: String { ref.id }

  /// The speaker and the key, with the press in words where the number alone
  /// does not say it: older speakers' pages call the same key "7 (1 ×2)".
  private var place: LocalizedStringResource {
    let key = KeyName.number(of: ref.slot)
    if let twice = KeyName.twice(ref.slot) {
      return "\(speakerName), key \(key) (key \(twice) twice)"
    }
    return "\(speakerName), key \(key)"
  }

  var displayRepresentation: DisplayRepresentation {
    if #available(iOS 17.0, *), !short.isEmpty {
      return DisplayRepresentation(
        title: "\(ref.name)", subtitle: place, synonyms: short.map { "\($0)" })
    }
    return DisplayRepresentation(title: "\(ref.name)", subtitle: place)
  }
}

@available(iOS 16.0, *)
struct StationQuery: EntityStringQuery {
  func entities(for identifiers: [String]) async throws -> [StationEntity] {
    let book = SpeakerBook.load()
    return identifiers.compactMap { id in
      guard let ref = StationRef(id: id),
        let s = book.first(where: { $0.has(key: ref.speakerKey) })
      else { return nil }
      return StationEntity(ref: ref, speakerName: s.displayName)
    }
  }

  func entities(matching string: String) async throws -> [StationEntity] {
    SpeakerBook.matching(string, in: await Self.all(), name: \.ref.name)
  }

  /// The names Siri listens for, and the list in the Shortcuts app. Only a
  /// house with very many keys has more than fit; the search finds the rest.
  func suggestedEntities() async throws -> [StationEntity] {
    let all = await Self.all()
    let room = PhraseBudget.stationNames(speakers: SpeakerBook.load().count)
    let kept = PhraseBudget.fitting(all.map(\.ref.name), room: room)
    let short = PhraseBudget.fitting(short: kept.map { all[$0].short }, room: room - kept.count)
    return zip(kept, short).map { i, names in
      var e = all[i]
      e.short = names
      return e
    }
  }

  /// Every named key of every speaker. Asks all speakers once, at the same
  /// time; one that does not answer keeps the keys it had.
  static func all() async -> [StationEntity] {
    let book = SpeakerBook.load()
    let known = KeyCache.load()
    var client = SpeakerClient()
    // A new address is the app's business; this is only a list.
    client.search = { _ in .notFound }
    let reader = client
    let read = await withTaskGroup(of: (String, [SpeakerKey]?).self) { group in
      for s in book {
        group.addTask {
          guard let t = try? await reader.locate(s) else { return (s.key, nil) }
          return (s.key, await reader.keys(of: t))
        }
      }
      var out: [String: [SpeakerKey]] = [:]
      for await (key, keys) in group { out[key] = keys ?? known[key] }
      return out
    }
    KeyCache.save(read)
    var all = book.flatMap { s in
      (read[s.key] ?? []).filter { !$0.name.isEmpty }.map {
        StationEntity(
          ref: StationRef(speakerKey: s.key, slot: $0.slot, name: $0.name),
          speakerName: s.displayName)
      }
    }
    for (i, short) in ShortName.all(all.map(\.ref.name)).enumerated() { all[i].short = short }
    return all
  }
}

/// The raw value of the twelve keys is the slot; shortcuts people made keep
/// it. The title is the name of the key (`KeyName`). Five keys also go by the
/// number they were called before, at the end of the list. There is no former
/// 11: that is key 1 pressed twice now. These are cases and not synonyms,
/// because synonyms need iOS 17 and Xcode takes only a fixed list here.
@available(iOS 16.0, *)
enum KeyNumber: Int, AppEnum {
  case key1 = 1
  case key2, key3, key4, key5, key6, key7, key8, key9, key10, key11, key12
  case former7 = 107
  case former8, former9, former10
  case former12 = 112

  var slot: Int { rawValue > 100 ? rawValue - 100 : rawValue }

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Key"
  static var caseDisplayRepresentations: [KeyNumber: DisplayRepresentation] = [
    .key1: "Key 1",
    .key2: "Key 2",
    .key3: "Key 3",
    .key4: "Key 4",
    .key5: "Key 5",
    .key6: "Key 6",
    .key7: DisplayRepresentation(title: "Key 11", subtitle: "Key 1 twice"),
    .key8: DisplayRepresentation(title: "Key 22", subtitle: "Key 2 twice"),
    .key9: DisplayRepresentation(title: "Key 33", subtitle: "Key 3 twice"),
    .key10: DisplayRepresentation(title: "Key 44", subtitle: "Key 4 twice"),
    .key11: DisplayRepresentation(title: "Key 55", subtitle: "Key 5 twice"),
    .key12: DisplayRepresentation(title: "Key 66", subtitle: "Key 6 twice"),
    .former7: DisplayRepresentation(title: "Key 7", subtitle: "Key 1 twice"),
    .former8: DisplayRepresentation(title: "Key 8", subtitle: "Key 2 twice"),
    .former9: DisplayRepresentation(title: "Key 9", subtitle: "Key 3 twice"),
    .former10: DisplayRepresentation(title: "Key 10", subtitle: "Key 4 twice"),
    .former12: DisplayRepresentation(title: "Key 12", subtitle: "Key 6 twice"),
  ]
}

// MARK: - Errors

extension SpeakerFailure: CustomLocalizedStringResourceConvertible {
  @available(iOS 16.0, *)
  var localizedStringResource: LocalizedStringResource {
    switch self {
    case .noSpeakers:
      return "ST Reborn does not know any speakers yet. Open the app once so that it finds them."
    case .notOnWifi(let name):
      return "This device is not on Wi-Fi. \(name) can only be reached in your home network."
    case .localNetworkDenied:
      return "ST Reborn may not use the local network. Allow it in Settings under Privacy & Security, Local Network."
    case .notAnswering(let name):
      return "\(name) does not answer. Check that the speaker has power and that this device is in the same Wi-Fi."
    case .emptyKey(let slot, let name):
      let key = KeyName.number(of: slot)
      if let twice = KeyName.twice(slot) {
        return "Key \(key) (key \(twice) twice) on \(name) is empty."
      }
      return "Key \(key) on \(name) is empty."
    case .needsUpdate(let name):
      return "\(name) needs a newer STR version for this. Open the speaker in ST Reborn and start the update under More, Software update. If you do not find it there, use the ST Reborn app on your computer."
    case .switchedOff(let name):
      return "\(name) is switched off."
    case .stationGone(let station, let name):
      return "\(station) is no longer on a key of \(name)."
    case .pairIncomplete(let name):
      return "The other speaker of the stereo pair \(name) does not answer."
    case .chooseInSpotify(let name):
      return "Open Spotify, tap the devices icon and choose \(name). Then try again."
    case .musicServerOff:
      return "The music server for this key does not answer."
    case .refused(let name):
      return "\(name) could not do that. Open ST Reborn and try it there."
    }
  }
}

// MARK: - Actions

@available(iOS 16.0, *)
extension AppIntent {
  /// The speaker that was named, the only one there is, or the answer to
  /// "Which speaker?".
  func resolve(
    _ given: SpeakerEntity?, ask: ([SpeakerEntity]) async throws -> SpeakerEntity
  ) async throws -> SavedSpeaker {
    let book = SpeakerBook.load()
    guard let first = book.first else { throw SpeakerFailure.noSpeakers }
    if given == nil, book.count == 1 { return first }
    let chosen: SpeakerEntity
    if let given = given {
      chosen = given
    } else {
      chosen = try await ask(book.map(SpeakerEntity.init))
    }
    guard let s = book.first(where: { $0.has(key: chosen.id) }) else {
      throw SpeakerFailure.notAnswering(chosen.name)
    }
    return s
  }
}

@available(iOS 16.0, *)
struct PlayStationIntent: AppIntent {
  static var title: LocalizedStringResource = "Play station or playlist"
  static var openAppWhenRun = false
  static var parameterSummary: some ParameterSummary { Summary("Play \(\.$station)") }

  @Parameter(title: "Station") var station: StationEntity?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let book = SpeakerBook.load()
    guard !book.isEmpty else { throw SpeakerFailure.noSpeakers }
    let chosen: StationEntity
    if let station = station {
      chosen = station
    } else {
      let all = await StationQuery.all()
      guard let first = all.first else {
        throw SpeakerFailure.notAnswering(book[0].displayName)
      }
      chosen =
        all.count == 1
        ? first
        : try await $station.requestDisambiguation(
          among: all, dialog: "Which station or playlist?")
    }
    guard let s = book.first(where: { $0.has(key: chosen.ref.speakerKey) }) else {
      throw SpeakerFailure.notAnswering(chosen.speakerName)
    }
    let client = SpeakerClient()
    let t = try await client.locate(s)
    var slot = chosen.ref.slot
    if let keys = await client.keys(of: t) {
      guard let now = chosen.ref.currentSlot(in: keys) else {
        throw SpeakerFailure.stationGone(chosen.ref.name, s.displayName)
      }
      slot = now
    }
    try await client.send(.play(slot: slot), to: t)
    return .result(dialog: "\(chosen.ref.name) starts on \(s.displayName).")
  }
}

@available(iOS 16.0, *)
struct PlayKeyIntent: AppIntent {
  static var title: LocalizedStringResource = "Play a key"
  static var openAppWhenRun = false
  static var parameterSummary: some ParameterSummary {
    Summary("Play \(\.$number) on \(\.$speaker)")
  }

  @Parameter(title: "Key", requestValueDialog: "Which key?") var number: KeyNumber
  @Parameter(title: "Speaker") var speaker: SpeakerEntity?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let s = try await resolve(speaker) {
      try await $speaker.requestDisambiguation(among: $0, dialog: "Which speaker?")
    }
    let client = SpeakerClient()
    let t = try await client.locate(s)
    let slot = number.slot
    let name = await client.keys(of: t)?.first { $0.slot == slot }?.name ?? ""
    try await client.send(.play(slot: slot), to: t)
    if !name.isEmpty { return .result(dialog: "\(name) starts on \(s.displayName).") }
    let key = KeyName.number(of: slot)
    if let twice = KeyName.twice(slot) {
      return .result(dialog: "Key \(key) (key \(twice) twice) starts on \(s.displayName).")
    }
    return .result(dialog: "Key \(key) starts on \(s.displayName).")
  }
}

@available(iOS 16.0, *)
struct PauseIntent: AppIntent {
  static var title: LocalizedStringResource = "Pause or stop"
  static var openAppWhenRun = false
  static var parameterSummary: some ParameterSummary { Summary("Pause \(\.$speaker)") }

  @Parameter(title: "Speaker") var speaker: SpeakerEntity?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let s = try await resolve(speaker) {
      try await $speaker.requestDisambiguation(among: $0, dialog: "Which speaker?")
    }
    let client = SpeakerClient()
    try await client.send(.pause, to: client.locate(s))
    return .result(dialog: "\(s.displayName) is paused.")
  }
}

@available(iOS 16.0, *)
struct ResumeIntent: AppIntent {
  static var title: LocalizedStringResource = "Resume"
  static var openAppWhenRun = false
  static var parameterSummary: some ParameterSummary { Summary("Resume on \(\.$speaker)") }

  @Parameter(title: "Speaker") var speaker: SpeakerEntity?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let s = try await resolve(speaker) {
      try await $speaker.requestDisambiguation(among: $0, dialog: "Which speaker?")
    }
    let client = SpeakerClient()
    let t = try await client.locate(s)
    // Like the page's Play button: a speaker that is off, or has nothing
    // loaded, is switched on and brings back what it played last.
    // One that plays is left alone: "play music" is also said to it.
    let now = await client.nowPlaying(of: t)
    if ["STANDBY", "INVALID_SOURCE"].contains(now.source) {
      try await client.send(.power(true), to: t)
    } else if !now.playing {
      let answer = try await client.send(.resume, to: t)
      if answer["status"] as? String == "not_playing" { throw SpeakerFailure.refused(t.name) }
    }
    return .result(dialog: "The music on \(s.displayName) continues.")
  }
}

@available(iOS 16.0, *)
struct NextTrackIntent: AppIntent {
  static var title: LocalizedStringResource = "Next track"
  static var openAppWhenRun = false
  static var parameterSummary: some ParameterSummary { Summary("Next track on \(\.$speaker)") }

  @Parameter(title: "Speaker") var speaker: SpeakerEntity?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let s = try await resolve(speaker) {
      try await $speaker.requestDisambiguation(among: $0, dialog: "Which speaker?")
    }
    try await skip(.next, on: s)
    return .result(dialog: "Next track on \(s.displayName).")
  }
}

@available(iOS 16.0, *)
struct PreviousTrackIntent: AppIntent {
  static var title: LocalizedStringResource = "Previous track"
  static var openAppWhenRun = false
  static var parameterSummary: some ParameterSummary {
    Summary("Previous track on \(\.$speaker)")
  }

  @Parameter(title: "Speaker") var speaker: SpeakerEntity?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let s = try await resolve(speaker) {
      try await $speaker.requestDisambiguation(among: $0, dialog: "Which speaker?")
    }
    try await skip(.previous, on: s)
    return .result(dialog: "Previous track on \(s.displayName).")
  }
}

private func skip(_ command: SpeakerCommand, on s: SavedSpeaker) async throws {
  let client = SpeakerClient()
  let t = try await client.locate(s)
  if await client.source(of: t) == "STANDBY" { throw SpeakerFailure.switchedOff(t.name) }
  try await client.send(command, to: t)
}

@available(iOS 16.0, *)
struct SwitchOffIntent: AppIntent {
  static var title: LocalizedStringResource = "Switch speaker off"
  static var openAppWhenRun = false
  static var parameterSummary: some ParameterSummary { Summary("Switch off \(\.$speaker)") }

  @Parameter(title: "Speaker") var speaker: SpeakerEntity?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let s = try await resolve(speaker) {
      try await $speaker.requestDisambiguation(among: $0, dialog: "Which speaker?")
    }
    let client = SpeakerClient()
    try await client.send(.power(false), to: client.locate(s))
    return .result(dialog: "\(s.displayName) is off.")
  }
}

@available(iOS 16.0, *)
struct SwitchOnIntent: AppIntent {
  static var title: LocalizedStringResource = "Switch speaker on"
  static var openAppWhenRun = false
  static var parameterSummary: some ParameterSummary { Summary("Switch on \(\.$speaker)") }

  @Parameter(title: "Speaker") var speaker: SpeakerEntity?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let s = try await resolve(speaker) {
      try await $speaker.requestDisambiguation(among: $0, dialog: "Which speaker?")
    }
    let client = SpeakerClient()
    try await client.send(.power(true), to: client.locate(s))
    return .result(dialog: "\(s.displayName) is on.")
  }
}

@available(iOS 16.0, *)
struct SetVolumeIntent: AppIntent {
  static var title: LocalizedStringResource = "Set volume"
  static var openAppWhenRun = false
  static var parameterSummary: some ParameterSummary {
    Summary("Set \(\.$speaker) to volume \(\.$volume)")
  }

  @Parameter(
    title: "Volume", inclusiveRange: (0, 100), requestValueDialog: "How loud, from 0 to 100?")
  var volume: Int
  @Parameter(title: "Speaker") var speaker: SpeakerEntity?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let s = try await resolve(speaker) {
      try await $speaker.requestDisambiguation(among: $0, dialog: "Which speaker?")
    }
    let client = SpeakerClient()
    let now = try await client.setVolume(volume, on: client.locate(s))
    return .result(dialog: "\(s.displayName) is at volume \(now).")
  }
}

@available(iOS 16.0, *)
struct LouderIntent: AppIntent {
  static var title: LocalizedStringResource = "Louder"
  static var openAppWhenRun = false
  static var parameterSummary: some ParameterSummary { Summary("Make \(\.$speaker) louder") }

  @Parameter(title: "Speaker") var speaker: SpeakerEntity?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let s = try await resolve(speaker) {
      try await $speaker.requestDisambiguation(among: $0, dialog: "Which speaker?")
    }
    let client = SpeakerClient()
    let now = try await client.changeVolume(by: SpeakerClient.volumeStep, on: client.locate(s))
    return .result(dialog: "\(s.displayName) is at volume \(now).")
  }
}

@available(iOS 16.0, *)
struct QuieterIntent: AppIntent {
  static var title: LocalizedStringResource = "Quieter"
  static var openAppWhenRun = false
  static var parameterSummary: some ParameterSummary { Summary("Make \(\.$speaker) quieter") }

  @Parameter(title: "Speaker") var speaker: SpeakerEntity?

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let s = try await resolve(speaker) {
      try await $speaker.requestDisambiguation(among: $0, dialog: "Which speaker?")
    }
    let client = SpeakerClient()
    let now = try await client.changeVolume(by: -SpeakerClient.volumeStep, on: client.locate(s))
    return .result(dialog: "\(s.displayName) is at volume \(now).")
  }
}

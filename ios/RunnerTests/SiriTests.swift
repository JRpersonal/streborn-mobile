import AppIntents
import Network
import XCTest

@testable import Runner

private let idA = "AABBCCDDEE01"
private let idB = "AABBCCDDEE02"
private let idC = "AABBCCDDEE03"

private func fixture() throws -> String {
  let url = try XCTUnwrap(
    Bundle(for: SpeakerBookTests.self).url(forResource: "speakers.v1", withExtension: "json"))
  return try String(contentsOf: url, encoding: .utf8)
}

private func agentAnswer(_ id: String) -> [String: String] {
  ["version": "v1.24.0", "build": "x", "presetRows": "2", "deviceID": id]
}

/// What the app's Dart side stored (test/siri_test.dart writes the same file).
final class SpeakerBookTests: XCTestCase {
  func testReadsWhatTheAppStored() throws {
    let all = SpeakerBook.parse(try fixture())
    XCTAssertEqual(all.map(\.host), ["192.0.2.10", "192.0.2.11", "192.0.2.12", "192.0.2.13"])
    XCTAssertEqual(all[0].name, "Küche")
    XCTAssertEqual(all[0].key, "id:\(idA)")
    XCTAssertEqual(all[1].port, 17008)
    XCTAssertEqual(all[3].key, "addr:192.0.2.13")
    XCTAssertEqual(all[3].displayName, "192.0.2.13")
  }

  func testStereoPairIsOneSpeaker() throws {
    let all = SpeakerBook.fold(SpeakerBook.parse(try fixture()))
    XCTAssertEqual(all.count, 3)
    let pair = try XCTUnwrap(all.first { $0.name == "Living Room" })
    XCTAssertEqual(pair.host, "192.0.2.11")
    XCTAssertTrue(pair.has(key: "id:\(idC)"), "a shortcut made with the other half still works")
  }

  func testGarbageIsNoSpeaker() {
    XCTAssertEqual(SpeakerBook.parse(nil), [])
    XCTAssertEqual(SpeakerBook.parse("{"), [])
    XCTAssertEqual(SpeakerBook.parse(#"[1,{"host":""},{"host":"192.0.2.1","port":0}]"#), [])
  }

  func testNames() {
    let names = ["Küche", "Wohnzimmer", "Kinderzimmer"]
    func find(_ s: String) -> [String] { SpeakerBook.matching(s, in: names, name: { $0 }) }
    XCTAssertEqual(find("kuche"), ["Küche"])
    XCTAssertEqual(find("in der Küche"), ["Küche"])
    XCTAssertEqual(find("zimmer"), ["Wohnzimmer", "Kinderzimmer"])
    XCTAssertEqual(find("!"), [])
  }

  func testStationFollowsItsName() throws {
    let ref = try XCTUnwrap(StationRef(id: "id:\(idA)|3|A|B"))
    XCTAssertEqual(ref.name, "A|B")
    XCTAssertEqual(ref.currentSlot(in: [SpeakerKey(slot: 3, name: "A|B")]), 3)
    XCTAssertEqual(ref.currentSlot(in: [SpeakerKey(slot: 7, name: "A|B")]), 7)
    XCTAssertNil(ref.currentSlot(in: [SpeakerKey(slot: 3, name: "Other")]))
  }

  func testNamesWithANumber() {
    let names = ["WDR 2 Rheinland", "WDR 4", "WDR 5", "SWR3", "1LIVE", "Radio 100", "Hitradio FFH"]
    func find(_ s: String) -> [String] { SpeakerBook.matching(s, in: names, name: { $0 }) }
    for said in ["WDR2", "WDR 2", "wdr-2", "WDR.2"] {
      XCTAssertEqual(find(said), ["WDR 2 Rheinland"], said)
    }
    XCTAssertEqual(find("WDR4"), ["WDR 4"])
    XCTAssertEqual(find("SWR 3"), ["SWR3"])
    XCTAssertEqual(find("1 Live"), ["1LIVE"])
    XCTAssertEqual(find("WDR"), ["WDR 2 Rheinland", "WDR 4", "WDR 5"])
    XCTAssertEqual(find("FFH"), ["Hitradio FFH"])
    XCTAssertEqual(find("Radio 1"), [], "not Radio 100")
  }

  func testShortNames() {
    func short(_ names: String...) -> [[String]] { ShortName.all(names) }
    XCTAssertEqual(short("WRTI Classical", "Jazz"), [["WRTI"], []])
    XCTAssertEqual(short("WRTI 90.1 FM"), [["WRTI"]])
    XCTAssertEqual(
      short("SWR3 Lounge", "SWR3 Lounge"), [["SWR3", "SWR 3"], ["SWR3", "SWR 3"]],
      "on two speakers")
    XCTAssertEqual(short("BBC Radio Two", "BBC Radio Four"), [[], []], "could be either")
    XCTAssertEqual(short("WDR Event", "WDR5"), [[], ["WDR 5"]], "WDR5 is a WDR too")
    XCTAssertEqual(short("WDR Event", "WDRadio"), [["WDR"], []], "another word")
    XCTAssertEqual(short("SWR3 Lounge", "SWR Aktuell"), [["SWR3", "SWR 3"], []])
    XCTAssertEqual(short("WRTI Classical", "WRTI"), [[], []], "that is another station")
    XCTAssertEqual(
      short("WRTI", "Radio Paradise", "THE Current", "RADIO BOB"), [[], [], [], []])
    XCTAssertEqual(short("", "80s Hits", "FM Classic", "Hits"), [[], [], [], []])
  }

  func testShortNamesWithANumber() {
    func short(_ names: String...) -> [[String]] { ShortName.all(names) }
    XCTAssertEqual(
      short("WDR 2 Rheinland", "WDR 4", "WDR 5"), [["WDR 2", "WDR2"], ["WDR4"], ["WDR5"]])
    XCTAssertEqual(short("WDR 2 Rheinland", "SWR3"), [["WDR 2", "WDR2", "WDR"], ["SWR 3"]])
    XCTAssertEqual(short("WDR 2 Rheinland", "WDR 4"), [["WDR 2", "WDR2"], ["WDR4"]])
    XCTAssertEqual(short("WDR 2 Rheinland", "WDR 2 Ruhrgebiet"), [[], []], "could be either")
    XCTAssertEqual(short("WDR 2 Rheinland", "WDR2"), [[], []], "that is another station")
    XCTAssertEqual(short("WDR 2", "WDR2"), [["WDR2"], ["WDR 2"]], "the same station")
    XCTAssertEqual(short("SWR3", "NDR 2 Niedersachsen"), [["SWR 3"], ["NDR 2", "NDR2", "NDR"]])
    XCTAssertEqual(short("Bayern 3", "Bayern 3 Live"), [[], []])
    XCTAssertEqual(short("Bayern 3 Live", "1LIVE", "1LIVE diggi"), [["Bayern 3"], [], []])
    XCTAssertEqual(short("1LIVE"), [["1 LIVE"]])
    XCTAssertEqual(short("Radio 1", "BBC Radio 2 London"), [[], ["BBC Radio 2", "BBC"]])
    XCTAssertEqual(
      short("Radio 1 Berlin", "BBC Radio 1"), [[], ["BBC"]], "Radio 1 could be either")
    XCTAssertEqual(short("FFH", "Hitradio FFH", "Radio 98 FM", "Radio 100.5"), [[], [], [], []])
  }

  func testStationNamesStayBelowTheLimit() {
    for speakers in 0...40 {
      let names = PhraseBudget.stationNames(speakers: speakers)
      XCTAssertLessThanOrEqual(
        PhraseBudget.fixed + PhraseBudget.perSpeaker * speakers + PhraseBudget.perStation * names,
        PhraseBudget.limit)
    }
    XCTAssertEqual(PhraseBudget.fitting(["A", "a", "B"], room: 3), [0, 1, 2])
    XCTAssertEqual(PhraseBudget.fitting(["A", "a", "B", "C"], room: 3), [0, 2, 3])
    XCTAssertEqual(PhraseBudget.fitting(["A", "B"], room: 0), [])
  }

  func testALargeHomeKeepsEveryStation() {
    // 6 speakers with 71 named keys, 47 different names.
    let names = (0..<71).map { "Station \($0 % 47)" }
    XCTAssertEqual(Set(names).count, 47)
    let room = PhraseBudget.stationNames(speakers: 6)
    XCTAssertEqual(PhraseBudget.fitting(names, room: room), Array(0..<71))
  }

  func testShortNamesTakeOnlyTheRoomThatIsLeft() {
    let short = [["a", "b"], [], ["c", "d"], ["e"]]
    XCTAssertEqual(PhraseBudget.fitting(short: short, room: 9), short)
    XCTAssertEqual(PhraseBudget.fitting(short: short, room: 4), [["a", "b"], [], ["c"], ["e"]])
    XCTAssertEqual(PhraseBudget.fitting(short: short, room: 2), [["a"], [], ["c"], []])
    XCTAssertEqual(PhraseBudget.fitting(short: short, room: -1), [[], [], [], []])
    // The worst case: every one of 72 keys on six speakers has three.
    let room = PhraseBudget.stationNames(speakers: 6)
    let most = PhraseBudget.fitting(
      short: Array(repeating: ["WDR 2", "WDR2", "WDR"], count: 72), room: room - 72)
    let names = 72 + most.joined().count
    XCTAssertEqual(names, room)
    XCTAssertLessThanOrEqual(
      PhraseBudget.fixed + 6 * PhraseBudget.perSpeaker + names * PhraseBudget.perStation,
      PhraseBudget.limit)
  }

  func testKeysFromTheSpeaker() {
    let json = #"[{"slot":9,"name":" Jazz ","type":"radio"},{"slot":1,"name":"News"},{"slot":13}]"#
    XCTAssertEqual(
      SpeakerKey.parse(Data(json.utf8)),
      [SpeakerKey(slot: 1, name: "News"), SpeakerKey(slot: 9, name: "Jazz")])
    XCTAssertNil(SpeakerKey.parse(Data("<html>".utf8)))
  }
}

final class SpeakerClientTests: XCTestCase {
  private var asked: [String] = []
  private let kitchen = SavedSpeaker(ids: [idA], name: "Kitchen", host: "192.0.2.10", port: 8888)
  private let target = SpeakerClient.Target(host: "192.0.2.10", port: 8888, name: "Kitchen")

  /// Answers by "host:port/path"; what is not listed refuses the connection.
  private func client(
    _ answers: [String: (Int, Any)], search: SpeakerClient.Search = .notFound, wifi: Bool = true
  ) -> SpeakerClient {
    SpeakerClient(
      fetch: { r in
        let url = r.url!
        let key = "\(url.host!):\(url.port!)\(url.path)"
        self.asked.append("\(r.httpMethod ?? "") \(key)")
        guard let (status, body) = answers[key] else { throw URLError(.cannotConnectToHost) }
        if let e = body as? URLError { throw e }
        let data =
          try (body as? String).map { Data($0.utf8) } ?? JSONSerialization.data(withJSONObject: body)
        return (
          data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        )
      }, search: { _ in search }, onWifi: { wifi })
  }

  private func failure(_ work: () async throws -> Void) async -> SpeakerFailure? {
    do { try await work() } catch { return error as? SpeakerFailure }
    return nil
  }

  func testRequestsAreThoseOfThePhonePage() throws {
    let expected: [(SpeakerCommand, String, String, String?)] = [
      (.play(slot: 12), "POST", "/api/play/12", nil),
      (.pause, "POST", "/api/pause", nil),
      (.resume, "POST", "/api/resume", nil),
      (.next, "POST", "/api/next", nil),
      (.previous, "POST", "/api/prev", nil),
      (.power(false), "POST", "/api/box/power", #"{"on":false}"#),
      (.volume(130), "PUT", "/api/box/volume", #"{"value":100}"#),
    ]
    for (command, method, path, body) in expected {
      let r = try XCTUnwrap(command.request(host: "192.0.2.10", port: 17008))
      XCTAssertEqual(r.httpMethod, method)
      XCTAssertEqual(r.url?.absoluteString, "http://192.0.2.10:17008\(path)")
      XCTAssertEqual(r.httpBody.map { String(decoding: $0, as: UTF8.self) }, body)
    }
  }

  func testStoredAddressThenOtherPort() async throws {
    let t = try await client(["192.0.2.10:17008/api/agent/version": (200, agentAnswer(idA))])
      .locate(kitchen)
    XCTAssertEqual(t.port, 17008)
  }

  func testAnotherSpeakerAtTheAddressIsNotUsed() async throws {
    let c = client(
      [
        "192.0.2.10:8888/api/agent/version": (200, agentAnswer(idB)),
        "192.0.2.99:8888/api/agent/version": (200, agentAnswer(idA)),
      ], search: .found(host: "192.0.2.99", port: 8888))
    let t = try await c.locate(kitchen)
    XCTAssertEqual(t.host, "192.0.2.99")
  }

  func testWhyItIsNotReachable() async {
    let gone = await failure { _ = try await client([:]).locate(kitchen) }
    XCTAssertEqual(gone, .notAnswering("Kitchen"))
    let away = await failure { _ = try await client([:], wifi: false).locate(kitchen) }
    XCTAssertEqual(away, .notOnWifi("Kitchen"))
    let denied = await failure { _ = try await client([:], search: .denied).locate(kitchen) }
    XCTAssertEqual(denied, .localNetworkDenied)
  }

  func testRefusals() async {
    func answer(_ status: Int, _ body: Any, _ c: SpeakerCommand = .play(slot: 3)) async
      -> SpeakerFailure?
    {
      await failure {
        try await client(["192.0.2.10:8888\(c.path)": (status, body)]).send(c, to: target)
      }
    }
    var f = await answer(404, "preset not configured\n")
    XCTAssertEqual(f, .emptyKey(3, "Kitchen"))
    f = await answer(400, "invalid slot\n", .play(slot: 9))
    XCTAssertEqual(f, .needsUpdate("Kitchen"))
    f = await answer(200, "<!doctype html>", .power(true))
    XCTAssertEqual(f, .needsUpdate("Kitchen"), "an old agent answers unknown paths with its page")
    f = await answer(409, ["error": "x", "code": "spotify-not-logged-in"])
    XCTAssertEqual(f, .chooseInSpotify("Kitchen"))
    f = await answer(409, ["error": "stereo-incomplete"])
    XCTAssertEqual(f, .pairIncomplete("Kitchen"))
    f = await answer(502, "box unreachable", .pause)
    XCTAssertEqual(f, .refused("Kitchen"))
    f = await answer(200, URLError(.timedOut), .pause)
    XCTAssertEqual(f, .notAnswering("Kitchen"))
    f = await answer(200, URLError(.timedOut))
    XCTAssertNil(f, "a start goes on after the phone stopped waiting")
  }

  func testTheOtherHalfOfAPairIsAsked() async throws {
    let refusal: [String: Any] = [
      "error": "box-grouped", "stereo": true, "master": idB, "masterIP": "192.0.2.11",
      "masterURL": "http://192.0.2.11:17008/",
    ]
    try await client([
      "192.0.2.10:8888/api/play/1": (409, refusal),
      "192.0.2.11:17008/api/agent/version": (200, agentAnswer(idB)),
      "192.0.2.11:17008/api/play/1": (200, ["status": "playing"]),
    ]).send(.play(slot: 1), to: target)
    XCTAssertEqual(asked.last, "POST 192.0.2.11:17008/api/play/1")
  }

  func testLouderStaysInRange() async throws {
    let now = try await client(["192.0.2.10:8888/api/box/volume": (200, ["value": 98])])
      .changeVolume(by: 5, on: target)
    XCTAssertEqual(now, 98, "the level the speaker says it took")
    XCTAssertEqual(
      asked, ["GET 192.0.2.10:8888/api/box/volume", "PUT 192.0.2.10:8888/api/box/volume"])
  }

  func testSource() {
    let xml = #"<?xml version="1.0"?><nowPlaying deviceID="X" source="STANDBY"><a source="B"/>"#
    XCTAssertEqual(SpeakerClient.source(inStatus: xml), "STANDBY")
    XCTAssertEqual(SpeakerClient.source(inStatus: "<html>"), "")
    for (state, plays) in [
      ("PLAY_STATE", true), ("BUFFERING_STATE", true), ("PAUSE_STATE", false),
      ("STOP_STATE", false),
    ] {
      let xml = "<nowPlaying source=\"UPNP\"><playStatus>\(state)</playStatus></nowPlaying>"
      XCTAssertEqual(SpeakerClient.plays(inStatus: xml), plays, state)
    }
  }
}

/// The intents themselves against a small speaker stand-in on the machine's
/// own network address, so the app's real Info.plist decides whether plain
/// HTTP to it is allowed.
@available(iOS 16.0, *)
final class SpeakerIntentTests: XCTestCase {
  private var speaker: FakeSpeaker!
  private var saved: Any?

  override func setUp() async throws {
    // The intents' own timeouts are short (2.5 s for the first question), and
    // a CI machine can stand still for longer than that.
    SpeakerClient.standardFetch = { request in
      var r = request
      r.timeoutInterval = 60
      return try await SpeakerClient.urlSessionFetch(r)
    }
    saved = UserDefaults.standard.object(forKey: SpeakerBook.defaultsKey)
    speaker = try await FakeSpeaker.start()
    let host = try XCTUnwrap(FakeSpeaker.lanAddress())
    let record: [[String: Any]] = [
      ["host": host, "port": speaker.port, "ids": [idA], "name": "Küche"]
    ]
    let json = try JSONSerialization.data(withJSONObject: record)
    UserDefaults.standard.set(
      String(decoding: json, as: UTF8.self), forKey: SpeakerBook.defaultsKey)
  }

  override func tearDown() async throws {
    SpeakerClient.standardFetch = SpeakerClient.urlSessionFetch
    UserDefaults.standard.set(saved, forKey: SpeakerBook.defaultsKey)
    UserDefaults.standard.removeObject(forKey: KeyCache.defaultsKey)
    speaker.stop()
  }

  func testPlayKey() async throws {
    var i = PlayKeyIntent()
    i.number = .key3
    _ = try await i.perform()
    XCTAssertEqual(speaker.commands, ["POST /api/play/3"])
  }

  func testKey11IsKey1PressedTwice() async throws {
    XCTAssertEqual((1...12).map(KeyName.number), [1, 2, 3, 4, 5, 6, 11, 22, 33, 44, 55, 66])
    for slot in 1...12 {
      let key = try XCTUnwrap(KeyNumber(rawValue: slot))
      let shown = try XCTUnwrap(KeyNumber.caseDisplayRepresentations[key])
      XCTAssertEqual(shown.title.key, "Key \(KeyName.number(of: slot))")
      XCTAssertEqual(shown.subtitle?.key, KeyName.twice(slot).map { "Key \($0) twice" })
    }
    var i = PlayKeyIntent()
    i.number = .key7
    _ = try await i.perform()
    i.number = .former7
    _ = try await i.perform()
    for key in [KeyNumber.key11, .key12, .former12] {
      i.number = key
      _ = try await i.perform()
    }
    XCTAssertEqual(
      speaker.commands, [7, 7, 11, 12, 12].map { "POST /api/play/\($0)" },
      "the speaker gets the slot")
  }

  func testTheFormerNamesOfKeys() throws {
    let former: [KeyNumber] = [.former7, .former8, .former9, .former10, .former12]
    XCTAssertEqual(former.map(\.slot), [7, 8, 9, 10, 12])
    for key in former {
      let shown = try XCTUnwrap(KeyNumber.caseDisplayRepresentations[key])
      XCTAssertEqual(shown.title.key, "Key \(key.slot)")
      XCTAssertEqual(shown.subtitle?.key, "Key \(key.slot - 6) twice")
    }
    let names = KeyNumber.allCases.compactMap { KeyNumber.caseDisplayRepresentations[$0]?.title.key }
    XCTAssertEqual(names.count, 17)
    XCTAssertEqual(Set(names).count, 17, "no name means two keys")
  }

  func testAStationSaysWhichKey() async throws {
    let stations = try await StationQuery().suggestedEntities()
    let shown = stations.map { s -> String in
      guard var r = s.displayRepresentation.subtitle else { return "" }
      r.locale = Locale(identifier: "de")
      return String(localized: r)
    }
    XCTAssertEqual(shown, ["Küche, Taste 1", "Küche, Taste 33 (Taste 3 zweimal)"])
  }

  func testPlayStation() async throws {
    let stations = try await StationQuery().suggestedEntities()
    XCTAssertEqual(stations.map(\.ref.name), ["News", "Jazz"])
    let found = try await StationQuery().entities(matching: "jazz")
    let again = try await StationQuery().entities(for: found.map(\.id))
    var i = PlayStationIntent()
    i.station = try XCTUnwrap(again.first)
    _ = try await i.perform()
    XCTAssertEqual(speaker.commands, ["POST /api/play/9"])
  }

  func testStationByItsShortName() async throws {
    speaker.presets = #"[{"slot":1,"name":"News"},{"slot":2,"name":"WRTI Classical"}]"#
    let stations = try await StationQuery().suggestedEntities()
    XCTAssertEqual(stations.map(\.short), [[], ["WRTI"]])
    if #available(iOS 17.0, *) {
      XCTAssertEqual(
        stations.map { $0.displayRepresentation.synonyms.map { String(localized: $0) } },
        [[], ["WRTI"]])
    }
    var i = PlayStationIntent()
    i.station = try await StationQuery().entities(matching: "WRTI").first
    _ = try await i.perform()
    XCTAssertEqual(speaker.commands, ["POST /api/play/2"])
  }

  func testTheOtherActions() async throws {
    _ = try await PauseIntent().perform()
    _ = try await ResumeIntent().perform()
    _ = try await NextTrackIntent().perform()
    _ = try await PreviousTrackIntent().perform()
    _ = try await SwitchOffIntent().perform()
    _ = try await SwitchOnIntent().perform()
    var set = SetVolumeIntent()
    set.volume = 25
    _ = try await set.perform()
    _ = try await LouderIntent().perform()
    _ = try await QuieterIntent().perform()
    XCTAssertEqual(
      speaker.commands,
      [
        "POST /api/pause", "POST /api/resume", "POST /api/next", "POST /api/prev",
        #"POST /api/box/power {"on":false}"#, #"POST /api/box/power {"on":true}"#,
        #"PUT /api/box/volume {"value":25}"#, #"PUT /api/box/volume {"value":25}"#,
        #"PUT /api/box/volume {"value":15}"#,
      ])
  }

  func testASleepingSpeaker() async throws {
    speaker.source = "STANDBY"
    _ = try await ResumeIntent().perform()
    XCTAssertEqual(speaker.commands, [#"POST /api/box/power {"on":true}"#])
    do {
      _ = try await NextTrackIntent().perform()
      XCTFail("nothing to skip on a speaker that is off")
    } catch { XCTAssertEqual(error as? SpeakerFailure, .switchedOff("Küche")) }
  }

  func testPlayMusicOnASpeakerThatPlays() async throws {
    speaker.playStatus = "PLAY_STATE"
    _ = try await ResumeIntent().perform()
    XCTAssertEqual(speaker.commands, [])
  }

  func testPlayMusicWithNothingToGoOnWith() async throws {
    speaker.resumed = "not_playing"
    do {
      _ = try await ResumeIntent().perform()
      XCTFail("nothing plays")
    } catch { XCTAssertEqual(error as? SpeakerFailure, .refused("Küche")) }
    XCTAssertEqual(speaker.commands, ["POST /api/resume"])
  }

  func testNoSpeakersYet() async {
    UserDefaults.standard.removeObject(forKey: SpeakerBook.defaultsKey)
    do {
      _ = try await PauseIntent().perform()
      XCTFail("no speaker to pause")
    } catch { XCTAssertEqual(error as? SpeakerFailure, .noSpeakers) }
  }

  func testAnswersAreTranslated() {
    var r = SpeakerFailure.emptyKey(3, "Küche").localizedStringResource
    XCTAssertEqual(r.key, "Key %lld on %@ is empty.")
    r.locale = Locale(identifier: "de")
    XCTAssertEqual(String(localized: r), "Taste 3 auf Küche ist leer.")
    r = SpeakerFailure.emptyKey(7, "Küche").localizedStringResource
    r.locale = Locale(identifier: "de")
    XCTAssertEqual(String(localized: r), "Taste 11 (Taste 1 zweimal) auf Küche ist leer.")
    r = SpeakerFailure.emptyKey(3, "Küche").localizedStringResource
    r.locale = Locale(identifier: "tr")
    XCTAssertEqual(String(localized: r), "Küche hoparlöründe tuş 3 boş.")
  }

  /// Every text in the table, so a wrong %@ or %lld in a key shows up.
  func testEveryAnswerIsInTheTable() throws {
    let path = try XCTUnwrap(Bundle.main.path(forResource: "de", ofType: "lproj"))
    let de = try XCTUnwrap(Bundle(path: path))
    let all: [SpeakerFailure] = [
      .noSpeakers, .notOnWifi("x"), .localNetworkDenied, .notAnswering("x"), .emptyKey(1, "x"),
      .emptyKey(7, "x"),
      .needsUpdate("x"), .switchedOff("x"), .stationGone("y", "x"), .pairIncomplete("x"),
      .chooseInSpotify("x"), .musicServerOff, .refused("x"),
    ]
    let answers: [LocalizedStringResource] = [
      "\("x"), key \(1)", "\("y") starts on \("x").", "Key \(1) starts on \("x").",
      "\("x"), key \(11) (key \(1) twice)", "Key \(11) (key \(1) twice) starts on \("x").",
      "\("x") is paused.", "The music on \("x") continues.", "Next track on \("x").",
      "Previous track on \("x").", "\("x") is off.", "\("x") is on.", "\("x") is at volume \(1).",
    ]
    for r in all.map(\.localizedStringResource) + answers {
      XCTAssertNotEqual(
        de.localizedString(forKey: r.key, value: "missing", table: nil), "missing", r.key)
    }
  }
}

final class BonjourSearchTests: XCTestCase {
  func testTxtRecord() {
    XCTAssertTrue(BonjourSearch.matches(["deviceID": "aa:bb:cc:dd:ee:01"], ids: [idA]))
    XCTAssertTrue(BonjourSearch.matches(["boxDeviceID": idA], ids: [idA]))
    XCTAssertFalse(BonjourSearch.matches(["deviceID": idB, "model": idA], ids: [idA]))
  }

  func testFindsASpeakerThatMoved() async throws {
    let speaker = try await FakeSpeaker.start(announce: idA)
    defer { speaker.stop() }
    // Ends as soon as it is found. A CI machine can stand still for longer
    // than the 3.5 s an intent has for this.
    let result = await BonjourSearch.find(ids: [idA], within: 60)
    if result == .denied { throw XCTSkip("this machine does not allow the local network") }
    guard case .found(let host, let port) = result else { return XCTFail("\(result)") }
    XCTAssertEqual(port, speaker.port)
    XCTAssertFalse(host.isEmpty || host.contains("%"), host)
    let other = await BonjourSearch.find(ids: [idB])
    XCTAssertEqual(other, .notFound)
  }
}

/// Answers like an STR agent and notes every command.
private final class FakeSpeaker {
  private let listener: NWListener
  private let queue = DispatchQueue(label: "fake.speaker")
  private var log: [String] = []
  private var _source = "LOCAL_INTERNET_RADIO"
  private var _playStatus = "PAUSE_STATE"
  private var _resumed = "playing"
  private var _presets = #"[{"slot":1,"name":"News"},{"slot":9,"name":"Jazz"}]"#

  var commands: [String] { queue.sync { log } }
  var port: Int { Int(listener.port?.rawValue ?? 0) }
  var source: String {
    get { queue.sync { _source } }
    set { queue.sync { _source = newValue } }
  }
  var playStatus: String {
    get { queue.sync { _playStatus } }
    set { queue.sync { _playStatus = newValue } }
  }
  var resumed: String {
    get { queue.sync { _resumed } }
    set { queue.sync { _resumed = newValue } }
  }
  var presets: String {
    get { queue.sync { _presets } }
    set { queue.sync { _presets = newValue } }
  }

  private init(announce id: String?) throws {
    listener = try NWListener(using: .tcp)
    if let id = id {
      listener.service = NWListener.Service(
        name: "STR Test", type: "_streborn._tcp", txtRecord: NWTXTRecord(["deviceID": id]))
    }
  }

  /// Returns once the speaker can be reached and, with [id], also found: the
  /// network's word that its service is registered comes later than `.ready`.
  static func start(announce id: String? = nil) async throws -> FakeSpeaker {
    let s = try FakeSpeaker(announce: id)
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
      let finish = { (result: Result<Void, Error>) in
        s.listener.stateUpdateHandler = nil
        s.listener.serviceRegistrationUpdateHandler = nil
        done.resume(with: result)
      }
      s.listener.stateUpdateHandler = { state in
        switch state {
        case .ready where id == nil: finish(.success(()))
        // No local network permission: the search says so itself.
        case .waiting(.dns(-65570)): finish(.success(()))
        case .failed(let e): finish(.failure(e))
        default: break
        }
      }
      if id != nil {
        s.listener.serviceRegistrationUpdateHandler = { change in
          if case .add = change { finish(.success(())) }
        }
      }
      s.listener.newConnectionHandler = { [weak s] c in
        guard let s = s else { return }
        c.start(queue: s.queue)
        s.read(c, Data())
      }
      s.listener.start(queue: s.queue)
    }
    return s
  }

  func stop() { listener.cancel() }

  private func read(_ c: NWConnection, _ before: Data) {
    c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, end, error in
      let all = before + (data ?? Data())
      let text = String(decoding: all, as: UTF8.self)
      let parts = text.components(separatedBy: "\r\n\r\n")
      let length =
        parts[0].lowercased().components(separatedBy: "content-length: ").dropFirst().first
        .flatMap { Int($0.prefix { $0.isNumber }) } ?? 0
      if parts.count > 1, parts[1].utf8.count >= length {
        self.answer(c, head: parts[0], body: parts[1])
      } else if !end, error == nil {
        self.read(c, all)
      }
    }
  }

  private func answer(_ c: NWConnection, head: String, body: String) {
    let words = head.split(separator: " ")
    let method = String(words[0])
    let path = String(words[1])
    if method != "GET" { log.append("\(method) \(path)" + (body.isEmpty ? "" : " \(body)")) }
    let out: String
    switch (method, path) {
    case ("GET", "/api/agent/version"):
      out = #"{"version":"v1.24.0","build":"x","deviceID":"\#(idA)"}"#
    case ("GET", "/api/presets"):
      out = _presets
    case ("GET", "/api/box/volume"): out = #"{"value":20}"#
    case ("GET", "/api/status"):
      out =
        #"<nowPlaying deviceID="x" source="\#(_source)"><playStatus>\#(_playStatus)</playStatus></nowPlaying>"#
    case ("POST", "/api/resume"): out = #"{"status":"\#(_resumed)"}"#
    default: out = "{}"
    }
    let reply =
      "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(out.utf8.count)\r\nConnection: close\r\n\r\n\(out)"
    c.send(content: Data(reply.utf8), completion: .contentProcessed { _ in c.cancel() })
  }

  /// The machine's own private IPv4 address.
  static func lanAddress() -> String? {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return nil }
    defer { freeifaddrs(list) }
    var next = list
    while let i = next {
      next = i.pointee.ifa_next
      guard let a = i.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET),
        String(cString: i.pointee.ifa_name).hasPrefix("en")
      else { continue }
      var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      if getnameinfo(
        a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
      {
        return String(cString: host)
      }
    }
    return nil
  }
}

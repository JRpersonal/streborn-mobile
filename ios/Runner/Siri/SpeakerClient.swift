import Foundation
import Network

/// Why a command did not happen. The texts are in SpeakerIntents.swift.
enum SpeakerFailure: Error, Equatable {
  case noSpeakers
  case notOnWifi(String)
  case localNetworkDenied
  case notAnswering(String)
  case emptyKey(Int, String)
  case needsUpdate(String)
  case switchedOff(String)
  case stationGone(String, String)
  case pairIncomplete(String)
  case chooseInSpotify(String)
  case musicServerOff
  case refused(String)
}

/// The calls the speaker's own phone page makes for the same buttons
/// (internal/webui/assets/index.html in the STR repo).
enum SpeakerCommand: Equatable {
  case play(slot: Int)
  case pause
  case resume
  case next
  case previous
  case power(Bool)
  case volume(Int)

  var path: String {
    switch self {
    case .play(let slot): return "/api/play/\(slot)"
    case .pause: return "/api/pause"
    case .resume: return "/api/resume"
    case .next: return "/api/next"
    case .previous: return "/api/prev"
    case .power: return "/api/box/power"
    case .volume: return "/api/box/volume"
    }
  }

  var method: String {
    if case .volume = self { return "PUT" }
    return "POST"
  }

  var body: [String: Any]? {
    switch self {
    case .power(let on): return ["on": on]
    case .volume(let v): return ["value": min(max(v, 0), 100)]
    default: return nil
    }
  }

  /// Waking a speaker takes it several seconds. An intent has 30 s in all,
  /// of which finding the speaker can take 8.
  var timeout: TimeInterval {
    switch self {
    case .play, .resume: return 14
    case .power: return 18
    default: return 10
    }
  }

  /// The speaker goes on with a start after the caller stopped waiting.
  var continuesAfterTimeout: Bool {
    switch self {
    case .play, .resume, .power(true): return true
    default: return false
    }
  }

  func request(host: String, port: Int) -> URLRequest? {
    guard var r = SpeakerClient.request(host: host, port: port, path: path, timeout: timeout)
    else { return nil }
    r.httpMethod = method
    r.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if let body = body { r.httpBody = try? JSONSerialization.data(withJSONObject: body) }
    return r
  }
}

/// Finds one speaker and sends it commands. Every call is a single request;
/// nothing repeats on its own.
struct SpeakerClient {
  enum Search: Equatable {
    case found(host: String, port: Int)
    case notFound
    case denied
  }

  typealias Fetch = (URLRequest) async throws -> (Data, HTTPURLResponse)

  /// What the intents send with; a variable for the tests only.
  static var standardFetch: Fetch = urlSessionFetch

  var fetch: Fetch = SpeakerClient.standardFetch
  var search: (Set<String>) async -> Search = { await BonjourSearch.find(ids: $0) }
  var onWifi: () async -> Bool = NetworkState.onLocalNetwork

  /// A speaker that answered with the right identity.
  struct Target: Equatable {
    var host: String
    var port: Int
    var name: String
  }

  // MARK: Finding

  /// The stored address first. When another device answers there, or none,
  /// one short Bonjour search for the same speaker at a new address.
  func locate(_ s: SavedSpeaker) async throws -> Target {
    let ids = Set(s.ids)
    if let port = await answeringPort(host: s.host, preferred: s.port, ids: ids) {
      return Target(host: s.host, port: port, name: s.displayName)
    }
    switch await search(ids) {
    case .denied:
      throw SpeakerFailure.localNetworkDenied
    case .found(let host, let port):
      if let port = await answeringPort(host: host, preferred: port, ids: ids) {
        return Target(host: host, port: port, name: s.displayName)
      }
    case .notFound:
      break
    }
    guard await onWifi() else { throw SpeakerFailure.notOnWifi(s.displayName) }
    throw SpeakerFailure.notAnswering(s.displayName)
  }

  /// Another port is only worth a try when the host answered at all.
  private func answeringPort(host: String, preferred: Int, ids: Set<String>) async -> Int? {
    var ports = [preferred]
    for p in [8888, 17008] where p != preferred { ports.append(p) }
    for port in ports {
      guard
        let r = Self.request(host: host, port: port, path: "/api/agent/version", timeout: 2.5)
      else { return nil }
      do {
        let (data, response) = try await fetch(r)
        if response.statusCode == 200, Self.isSpeaker(data, ids: ids) { return port }
      } catch let e as URLError where e.code == .cannotConnectToHost {
        continue
      } catch {
        return nil
      }
    }
    return nil
  }

  /// The same test as `AgentInfo.fromJson` in Dart, plus the identity. A
  /// speaker stored without an id (very old STR) passes with any.
  static func isSpeaker(_ data: Data, ids: Set<String>) -> Bool {
    guard let m = try? JSONSerialization.jsonObject(with: data) as? [String: String],
      let version = m["version"], !version.isEmpty,
      ["build", "boxHealth", "presetRows", "goLibrespot", "usbStick", "internet"]
        .contains(where: { m[$0] != nil })
    else { return false }
    let own = [m["deviceID"], m["boxDeviceID"]].compactMap { $0 }
      .map(SpeakerBook.normalizedId).filter { !$0.isEmpty }
    return ids.isEmpty || own.isEmpty || own.contains(where: ids.contains)
  }

  // MARK: Commands

  /// Sends [command] and returns the answer, empty when the speaker is still
  /// busy starting.
  @discardableResult
  func send(_ command: SpeakerCommand, to t: Target, followPair: Bool = true) async throws
    -> [String: Any]
  {
    guard let r = command.request(host: t.host, port: t.port) else {
      throw SpeakerFailure.notAnswering(t.name)
    }
    let data: Data
    let response: HTTPURLResponse
    do {
      (data, response) = try await fetch(r)
    } catch let e as URLError where e.code == .timedOut && command.continuesAfterTimeout {
      return [:]
    } catch {
      throw SpeakerFailure.notAnswering(t.name)
    }
    let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    if response.statusCode == 200 {
      // An agent that does not know the path answers with its phone page.
      guard let json = json else { throw SpeakerFailure.needsUpdate(t.name) }
      return json
    }
    if followPair, response.statusCode == 409, let master = Self.pairMaster(json) {
      let target = try await locate(master)
      return try await send(
        command, to: Target(host: target.host, port: target.port, name: t.name),
        followPair: false)
    }
    throw Self.failure(
      command, status: response.statusCode, json: json, name: t.name)
  }

  /// The half of a stereo pair that takes the commands, from the refusal of
  /// the other half.
  static func pairMaster(_ json: [String: Any]?) -> SavedSpeaker? {
    guard let json = json, json["error"] as? String == "box-grouped",
      json["stereo"] as? Bool == true,
      let host = json["masterIP"] as? String, !host.isEmpty
    else { return nil }
    let id = SpeakerBook.normalizedId(json["master"] as? String ?? "")
    let port = (json["masterURL"] as? String).flatMap { URL(string: $0)?.port } ?? 8888
    return SavedSpeaker(ids: id.isEmpty ? [] : [id], name: "", host: host, port: port)
  }

  static func failure(
    _ command: SpeakerCommand, status: Int, json: [String: Any]?, name: String
  ) -> SpeakerFailure {
    let code = json?["code"] as? String ?? ""
    if json?["error"] as? String == "stereo-incomplete" { return .pairIncomplete(name) }
    if code.hasPrefix("spotify-not-logged-in") || code.hasPrefix("spotify-key-account-no-login") {
      return .chooseInSpotify(name)
    }
    if code.hasPrefix("library-server-offline") { return .musicServerOff }
    if case .play(let slot) = command, json == nil {
      if status == 404 { return .emptyKey(slot, name) }
      // Only agents with one row of keys refuse 7 to 12.
      if status == 400, slot > 6 { return .needsUpdate(name) }
    }
    if status == 405 { return .needsUpdate(name) }
    return .refused(name)
  }

  // MARK: Reading

  func keys(of t: Target) async -> [SpeakerKey]? {
    guard let data = await get("/api/presets", t, timeout: 5) else { return nil }
    return SpeakerKey.parse(data)
  }

  func volume(of t: Target) async throws -> Int {
    guard let r = Self.request(host: t.host, port: t.port, path: "/api/box/volume", timeout: 7)
    else { throw SpeakerFailure.notAnswering(t.name) }
    guard let (data, response) = try? await fetch(r) else {
      throw SpeakerFailure.notAnswering(t.name)
    }
    let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    if response.statusCode == 200, let v = json?["value"] as? Int { return v }
    throw response.statusCode == 200 || response.statusCode == 405
      ? SpeakerFailure.needsUpdate(t.name) : SpeakerFailure.refused(t.name)
  }

  /// How far "louder" and "quieter" go, on the scale of 0 to 100.
  static let volumeStep = 5

  /// Returns the level the speaker really took: it may have an upper limit.
  func setVolume(_ level: Int, on t: Target) async throws -> Int {
    try await send(.volume(level), to: t)["value"] as? Int ?? level
  }

  func changeVolume(by delta: Int, on t: Target) async throws -> Int {
    try await setVolume(min(max(volume(of: t) + delta, 0), 100), on: t)
  }

  /// What the speaker plays from, e.g. `STANDBY`; empty when it did not say.
  func source(of t: Target) async -> String { await nowPlaying(of: t).source }

  /// The source, and whether it plays right now. An answer with an age is an
  /// old one, from a speaker that no longer answers its own agent.
  func nowPlaying(of t: Target) async -> (source: String, playing: Bool) {
    guard let r = Self.request(host: t.host, port: t.port, path: "/api/status", timeout: 6),
      let (data, response) = try? await fetch(r), response.statusCode == 200
    else { return ("", false) }
    let xml = String(decoding: data, as: UTF8.self)
    let old = response.value(forHTTPHeaderField: "X-STR-Status-Age") != nil
    return (Self.source(inStatus: xml), !old && Self.plays(inStatus: xml))
  }

  static func plays(inStatus xml: String) -> Bool {
    xml.range(
      of: "<playStatus>(PLAY|BUFFERING)_STATE</playStatus>", options: .regularExpression) != nil
  }

  static func source(inStatus xml: String) -> String {
    guard let tag = xml.range(of: "<nowPlaying[^>]*>", options: .regularExpression),
      let attr = xml[tag].range(of: " source=\"[^\"]*\"", options: .regularExpression)
    else { return "" }
    return xml[attr].dropFirst(9).dropLast().uppercased()
  }

  private func get(_ path: String, _ t: Target, timeout: TimeInterval) async -> Data? {
    guard let r = Self.request(host: t.host, port: t.port, path: path, timeout: timeout),
      let (data, response) = try? await fetch(r), response.statusCode == 200
    else { return nil }
    return data
  }

  // MARK: Plumbing

  static func request(host: String, port: Int, path: String, timeout: TimeInterval)
    -> URLRequest?
  {
    var c = URLComponents()
    c.scheme = "http"
    c.host = host
    c.port = port
    c.path = path
    guard let url = c.url else { return nil }
    var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
    r.timeoutInterval = timeout
    r.setValue("application/json, application/xml", forHTTPHeaderField: "Accept")
    // Named in the speaker's log, so a diagnostic tells Siri from the app.
    r.setValue("ST-Reborn-Siri", forHTTPHeaderField: "User-Agent")
    return r
  }

  private static let session: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.waitsForConnectivity = false
    return URLSession(configuration: c)
  }()

  static func urlSessionFetch(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
    let (data, response) = try await session.data(for: r)
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    return (data, http)
  }
}

/// One short `_streborn._tcp` search for a speaker by its id.
enum BonjourSearch {
  static let searchTime: TimeInterval = 3.5

  static func find(ids: Set<String>, within time: TimeInterval = searchTime) async
    -> SpeakerClient.Search
  {
    await withCheckedContinuation { done in
      Run(ids: ids, done: { done.resume(returning: $0) }).start(within: time)
    }
  }

  static func matches(_ txt: [String: String], ids: Set<String>) -> Bool {
    txt.contains { key, value in
      ["deviceid", "boxdeviceid", "mac"].contains(key.lowercased())
        && ids.contains(SpeakerBook.normalizedId(value))
    }
  }

  /// Everything runs on [queue]; the browser's handlers keep the run alive
  /// until [finish] cancels them.
  private final class Run {
    private let queue = DispatchQueue(label: "de.streborn.app.siri.bonjour")
    private let browser = NWBrowser(
      for: .bonjourWithTXTRecord(type: "_streborn._tcp", domain: nil), using: NWParameters())
    private let ids: Set<String>
    private var done: ((SpeakerClient.Search) -> Void)?
    private var connection: NWConnection?

    init(ids: Set<String>, done: @escaping (SpeakerClient.Search) -> Void) {
      self.ids = ids
      self.done = done
    }

    func start(within time: TimeInterval) {
      browser.stateUpdateHandler = { state in
        switch state {
        case .waiting(.dns(-65570)), .failed(.dns(-65570)):
          // kDNSServiceErr_PolicyDenied: no local network permission.
          self.finish(.denied)
        case .failed:
          self.finish(.notFound)
        default:
          break
        }
      }
      browser.browseResultsChangedHandler = { results, _ in
        guard self.connection == nil else { return }
        for r in results {
          if case .bonjour(let txt) = r.metadata,
            BonjourSearch.matches(txt.dictionary, ids: self.ids)
          {
            self.resolve(r.endpoint)
            return
          }
        }
      }
      browser.start(queue: queue)
      queue.asyncAfter(deadline: .now() + time) { self.finish(.notFound) }
    }

    /// Network.framework names a service's address only on a connection.
    private func resolve(_ endpoint: NWEndpoint) {
      let params = NWParameters.tcp
      if let ip = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
        ip.version = .v4
      }
      let c = NWConnection(to: endpoint, using: params)
      connection = c
      c.stateUpdateHandler = { state in
        switch state {
        case .ready:
          if case .hostPort(let host, let port)? = c.currentPath?.remoteEndpoint {
            // An address can carry its interface ("192.0.2.1%en0").
            let plain = "\(host)".split(separator: "%").first.map(String.init) ?? ""
            self.finish(.found(host: plain, port: Int(port.rawValue)))
          } else {
            self.finish(.notFound)
          }
        case .failed:
          self.finish(.notFound)
        default:
          break
        }
      }
      c.start(queue: queue)
    }

    private func finish(_ result: SpeakerClient.Search) {
      guard let done = done else { return }
      self.done = nil
      browser.stateUpdateHandler = nil
      browser.browseResultsChangedHandler = nil
      browser.cancel()
      connection?.stateUpdateHandler = nil
      connection?.cancel()
      connection = nil
      done(result)
    }
  }
}

enum NetworkState {
  /// Whether the device is in a Wi-Fi or wired network at all.
  static func onLocalNetwork() async -> Bool {
    await withCheckedContinuation { done in
      let monitor = NWPathMonitor()
      monitor.pathUpdateHandler = { path in
        // Only the first answer counts; the continuation takes one.
        monitor.pathUpdateHandler = nil
        monitor.cancel()
        done.resume(
          returning: path.availableInterfaces.contains {
            $0.type == .wifi || $0.type == .wiredEthernet
          })
      }
      monitor.start(queue: DispatchQueue(label: "de.streborn.app.siri.path"))
    }
  }
}

import MetricKit
import UIKit

/// Keeps what is known about the app's last crash until the user has decided
/// about it. Two sources: [STRCrashCatcher...], which sees every crash inside
/// the app, and MetricKit, which also knows about the ones the system caused
/// (a stack that ran over, a launch that took too long).
final class CrashReports: NSObject, MXMetricManagerSubscriber {
  static let shared = CrashReports()

  private let folder: URL
  private var pendingFile: URL { folder.appendingPathComponent("pending.txt") }
  private var currentFile: URL { folder.appendingPathComponent("current.txt") }

  /// Set when the last run left its own report, so that MetricKit's account of
  /// the same crash does not ask the user a second time.
  private var hadOwnReport = false
  private let lock = NSLock()

  init(folder: URL? = nil) {
    self.folder =
      folder
      ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("crash", isDirectory: true)
    super.init()
  }

  /// Takes over what the last run left, then watches this one.
  func start() {
    collect()
    STRCrashCatcherInstall(currentFile.path, Self.header())
    let center = NotificationCenter.default
    for (name, state) in [
      (UIApplication.didBecomeActiveNotification, Self.active),
      (UIApplication.willResignActiveNotification, Self.inactive),
      (UIApplication.didEnterBackgroundNotification, Self.background),
      (UIApplication.willTerminateNotification, Self.quitting),
    ] {
      center.addObserver(forName: name, object: nil, queue: nil) { _ in
        STRCrashCatcherSetState(state)
      }
    }
    MXMetricManager.shared.add(self)
  }

  func collect() {
    let files = FileManager.default
    try? files.createDirectory(at: folder, withIntermediateDirectories: true)
    guard let size = try? files.attributesOfItem(atPath: currentFile.path)[.size] as? Int, size > 0
    else { return }
    hadOwnReport = true
    try? files.removeItem(at: pendingFile)
    try? files.moveItem(at: currentFile, to: pendingFile)
  }

  var pending: String? {
    lock.lock()
    defer { lock.unlock() }
    guard let data = try? Data(contentsOf: pendingFile), !data.isEmpty else { return nil }
    return String(decoding: data.prefix(64 * 1024), as: UTF8.self)
  }

  func clear() {
    lock.lock()
    defer { lock.unlock() }
    try? FileManager.default.removeItem(at: pendingFile)
  }

  func didReceive(_ payloads: [MXMetricPayload]) {}

  func didReceive(_ payloads: [MXDiagnosticPayload]) {
    guard let crash = payloads.compactMap({ $0.crashDiagnostics?.last }).last else { return }
    lock.lock()
    defer { lock.unlock() }
    if hadOwnReport {
      hadOwnReport = false
      return
    }
    let meta = crash.metaData
    var text = "app: \(crash.applicationVersion) (\(meta.applicationBuildVersion))\n"
    text += "system: \(meta.osVersion)\ndevice: \(meta.deviceType)\nreported by: system\n"
    if let v = crash.exceptionType { text += "exception type: \(v)\n" }
    if let v = crash.exceptionCode { text += "exception code: \(v)\n" }
    if let v = crash.signal { text += "signal: \(v)\n" }
    if let v = crash.terminationReason { text += "ended because: \(v)\n" }
    text += Self.stack(crash.callStackTree.jsonRepresentation())
    try? text.write(to: pendingFile, atomically: true, encoding: .utf8)
  }

  /// The crashed thread out of MetricKit's JSON, one "image +offset" a line.
  static func stack(_ json: Data) -> String {
    guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
      let stacks = root["callStacks"] as? [[String: Any]],
      let crashed = stacks.first(where: { $0["threadAttributed"] as? Bool == true })
        ?? stacks.first
    else { return "stack: none\n" }
    var out = "stack:\n"
    var images: [String] = []
    var next = crashed["callStackRootFrames"] as? [[String: Any]] ?? []
    var count = 0
    while let frame = next.first, count < 64 {
      let name = frame["binaryName"] as? String ?? "?"
      let offset = (frame["offsetIntoBinaryTextSegment"] as? NSNumber)?.uint64Value ?? 0
      out += "\(name) +0x\(String(offset, radix: 16))\n"
      let id = (frame["binaryUUID"] as? String ?? "").replacingOccurrences(of: "-", with: "")
      let image = "\(name) \(id.lowercased())"
      if !images.contains(image) { images.append(image) }
      next = frame["subFrames"] as? [[String: Any]] ?? []
      count += 1
    }
    return out + "images:\n" + images.joined(separator: "\n") + "\n"
  }

  private static func header() -> String {
    let info = Bundle.main.infoDictionary ?? [:]
    let version = info["CFBundleShortVersionString"] as? String ?? "?"
    let build = info["CFBundleVersion"] as? String ?? "?"
    let process = ProcessInfo.processInfo
    let v = process.operatingSystemVersion
    let system = process.isiOSAppOnMac ? "macOS" : UIDevice.current.systemName
    return "app: \(version) (\(build))\n"
      + "system: \(system) \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)\n"
      + "device: \(model(process.isiOSAppOnMac ? "hw.model" : "hw.machine"))\n"
  }

  private static func model(_ key: String) -> String {
    var size = 0
    guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return "?" }
    var value = [CChar](repeating: 0, count: size)
    guard sysctlbyname(key, &value, &size, nil, 0) == 0 else { return "?" }
    return String(cString: value)
  }

  #if DEBUG
    /// Crashes on purpose, for the check in .github/workflows/ci.yml.
    static func crashForTest(_ kind: String?) {
      guard let kind = kind else { return }
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        if kind == "exception" {
          NSException(name: .genericException, reason: "test at 192.0.2.7", userInfo: nil).raise()
        } else if kind == "memory" {
          UnsafeMutablePointer<Int>(bitPattern: 0x40)!.pointee = 1
        } else if kind == "trap" {
          fatalError("test")
        }
      }
    }
  #endif

  // The handler reads these after a crash, so they have to live for good.
  private static let active = UnsafePointer(strdup("on screen")!)
  private static let inactive = UnsafePointer(strdup("leaving or covered")!)
  private static let background = UnsafePointer(strdup("in the background")!)
  private static let quitting = UnsafePointer(strdup("quitting")!)
}

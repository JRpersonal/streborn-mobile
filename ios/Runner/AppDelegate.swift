import AVFoundation
import Flutter
import MediaPlayer
import Network
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    CrashReports.shared.start()
    #if DEBUG
      CrashReports.crashForTest(ProcessInfo.processInfo.environment["STR_TEST_CRASH"])
    #endif
    if #available(iOS 16.0, *) {
      SiriNames.shared.start()
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    Self.registerPlugins(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "StrPlatform") {
      StrPlatform.register(with: registrar)
    }
  }

  static func registerPlugins(with registry: FlutterPluginRegistry) {
    GeneratedPluginRegistrant.register(with: registry)
    WebViewKeeper.keep(registry)
  }
}

/// Keeps the web view plugin's registrar alive for as long as the app runs.
///
/// When iOS closes the app's scene in the background, webview_flutter_wkwebview
/// lets go of its registrar, but a web view that still loads goes on reporting
/// its address and progress through `unowned` references to it, and that read
/// ends the app. A registrar that stays answers those late calls by ignoring
/// them, which is what the plugin sets it up for before letting go. The plugin
/// does not hand it out, hence the look inside; RunnerTests/WebViewTests.swift
/// and the CI check of the release build fail when a new version hides it.
enum WebViewKeeper {
  private static var kept: [Any] = []

  static func keep(_ registry: FlutterPluginRegistry) {
    guard let plugin = registry.valuePublished(byPlugin: "WebViewFlutterPlugin"),
      let field = Mirror(reflecting: plugin).children.first(where: {
        $0.label == "proxyApiRegistrar"
      }),
      let registrar = Mirror(reflecting: field.value).children.first?.value
    else {
      assertionFailure("webview_flutter_wkwebview has no proxyApiRegistrar any more")
      return
    }
    kept.append(registrar)
  }
}

/// The app's own platform channel (lib/src/platform/device_platform.dart):
/// whether the iPhone app runs on a Mac, the networks it is on, the local
/// network permission, and opening the app's settings page.
final class StrPlatform: NSObject, FlutterPlugin {
  private let channel: FlutterMethodChannel
  private var browser: NWBrowser?
  private var stopTimer: Timer?
  private var lastState: String?
  private let volumeKeys = VolumeKeys()
  private var networkMonitor: NWPathMonitor?
  private var networks: [[String: String]]?
  private var networksAsked: [FlutterResult] = []

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
    volumeKeys.onStep = { [weak self] delta in
      self?.channel.invokeMethod("volumeKey", arguments: delta)
    }
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "de.streborn.app/platform", binaryMessenger: registrar.messenger())
    let instance = StrPlatform(channel: channel)
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isiOSAppOnMac":
      result(ProcessInfo.processInfo.isiOSAppOnMac)
    case "isTablet":
      result(UIDevice.current.userInterfaceIdiom == .pad)
    case "fromStore":
      // A TestFlight copy has a "sandboxReceipt"; its reviews go nowhere.
      let receipt = Bundle.main.appStoreReceiptURL
      result(
        receipt?.lastPathComponent == "receipt"
          && FileManager.default.fileExists(atPath: receipt?.path ?? ""))
    case "crashReport":
      result(CrashReports.shared.pending)
    case "clearCrashReport":
      CrashReports.shared.clear()
      result(nil)
    case "openSettings":
      guard let url = URL(string: UIApplication.openSettingsURLString) else {
        result(false)
        return
      }
      UIApplication.shared.open(url, options: [:]) { ok in result(ok) }
    case "networks":
      askNetworks(result)
    case "startLocalNetworkCheck":
      startCheck()
      result(nil)
    case "stopLocalNetworkCheck":
      stopCheck()
      result(nil)
    case "captureVolumeKeys":
      if call.arguments as? Bool == true {
        volumeKeys.start()
      } else {
        volumeKeys.stop()
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// The networks this device is on, for the Wi-Fi hint
  /// (lib/src/platform/home_network.dart), and from then on every change. A
  /// VPN is not told apart here: the Dart side knows it by its address.
  private func askNetworks(_ result: @escaping FlutterResult) {
    if let networks = networks {
      result(networks)
      return
    }
    networksAsked.append(result)
    guard networkMonitor == nil else { return }
    let monitor = NWPathMonitor()
    monitor.pathUpdateHandler = { [weak self] path in
      guard let self = self else { return }
      let now: [[String: String]] = path.availableInterfaces.compactMap {
        (interface: NWInterface) -> [String: String]? in
        switch interface.type {
        case .wifi: return ["kind": "wifi", "interface": interface.name]
        case .wiredEthernet: return ["kind": "wired", "interface": interface.name]
        case .cellular: return ["kind": "mobile", "interface": interface.name]
        default: return nil
        }
      }
      self.networks = now
      let asked = self.networksAsked
      self.networksAsked = []
      asked.forEach { $0(now) }
      // Also when the list is the same: a VPN may have come or gone.
      if asked.isEmpty {
        self.channel.invokeMethod("networks", arguments: now)
      }
    }
    monitor.start(queue: .main)
    networkMonitor = monitor
  }

  private func report(_ state: String) {
    guard state != lastState else { return }
    lastState = state
    channel.invokeMethod("localNetwork", arguments: state)
  }

  /// Local network privacy has no API to read its state. A Bonjour browse
  /// for the STR service type tells it: refused access shows as the browser
  /// waiting (or failing) with kDNSServiceErr_PolicyDenied; "ready" after
  /// that, or any result, means the user has just allowed it. Bounded to
  /// 60 s; the app also stops it with its discovery run.
  private func startCheck() {
    stopCheck()
    lastState = nil
    let params = NWParameters()
    params.includePeerToPeer = false
    let b = NWBrowser(for: .bonjour(type: "_streborn._tcp", domain: nil), using: params)
    b.stateUpdateHandler = { [weak self] state in
      guard let self = self else { return }
      switch state {
      case .waiting(let error), .failed(let error):
        // -65570 is kDNSServiceErr_PolicyDenied (dns_sd.h).
        if case .dns(let code) = error, code == -65570 {
          self.report("denied")
        }
      case .ready:
        if self.lastState == "denied" {
          self.report("granted")
        }
      default:
        break
      }
    }
    b.browseResultsChangedHandler = { [weak self] results, _ in
      if !results.isEmpty {
        self?.report("granted")
      }
    }
    b.start(queue: .main)
    browser = b
    stopTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in
      self?.stopCheck()
    }
  }

  private func stopCheck() {
    stopTimer?.invalidate()
    stopTimer = nil
    browser?.cancel()
    browser = nil
  }
}

/// The iPhone's volume buttons as speaker volume steps, while a speaker's
/// page is on screen. iOS has no event for these buttons, so this watches
/// the output volume, reports each change as one step and puts the volume
/// back. An MPVolumeView in the window keeps the system's volume overlay
/// away and is the only way to set the volume. [stop] leaves the iPhone at
/// the volume it had before.
final class VolumeKeys {
  var onStep: ((Int) -> Void)?

  private var observation: NSKeyValueObservation?
  private var volumeView: MPVolumeView?
  private var original: Float = 0
  private var baseline: Float = 0

  func start() {
    // On a Mac the volume keys belong to the Mac.
    guard observation == nil, !ProcessInfo.processInfo.isiOSAppOnMac,
      let window = Self.keyWindow()
    else { return }
    let session = AVAudioSession.sharedInstance()
    do {
      // Ambient and mixing: music playing on the iPhone goes on.
      try session.setCategory(.ambient, options: [.mixWithOthers])
      try session.setActive(true)
    } catch {
      return
    }
    let view = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 100, height: 40))
    view.alpha = 0.01
    view.isAccessibilityElement = false
    view.accessibilityElementsHidden = true
    window.addSubview(view)
    volumeView = view
    original = session.outputVolume
    // At the very ends a press changes nothing and so could not be seen.
    baseline = min(max(original, 0.1), 0.9)
    observation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
      guard let value = change.newValue else { return }
      DispatchQueue.main.async { self?.changed(to: value) }
    }
    if baseline != original { set(baseline) }
  }

  func stop() {
    guard observation != nil else { return }
    observation?.invalidate()
    observation = nil
    if baseline != original { set(original) }
    let view = volumeView
    volumeView = nil
    // The view must outlive the last volume change, or its overlay shows.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
      view?.removeFromSuperview()
    }
    try? AVAudioSession.sharedInstance().setActive(
      false, options: [.notifyOthersOnDeactivation])
  }

  private func changed(to value: Float) {
    guard observation != nil, abs(value - baseline) > 0.01 else { return }
    // The way from the original volume to the baseline is not a press.
    onStep?(value > baseline ? 1 : -1)
    set(baseline)
  }

  private func set(_ value: Float) {
    let slider = volumeView?.subviews.compactMap { $0 as? UISlider }.first
    // The slider follows only once the view is laid out.
    DispatchQueue.main.async { slider?.value = value }
  }

  private static func keyWindow() -> UIWindow? {
    UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }
  }
}

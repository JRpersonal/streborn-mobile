import Flutter
import Network
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "StrPlatform") {
      StrPlatform.register(with: registrar)
    }
  }
}

/// The app's own platform channel (lib/src/platform/device_platform.dart):
/// whether the iPhone app runs on a Mac, the local network permission, and
/// opening the app's settings page.
final class StrPlatform: NSObject, FlutterPlugin {
  private let channel: FlutterMethodChannel
  private var browser: NWBrowser?
  private var stopTimer: Timer?
  private var lastState: String?

  init(channel: FlutterMethodChannel) {
    self.channel = channel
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
    case "openSettings":
      guard let url = URL(string: UIApplication.openSettingsURLString) else {
        result(false)
        return
      }
      UIApplication.shared.open(url, options: [:]) { ok in result(ok) }
    case "startLocalNetworkCheck":
      startCheck()
      result(nil)
    case "stopLocalNetworkCheck":
      stopCheck()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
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

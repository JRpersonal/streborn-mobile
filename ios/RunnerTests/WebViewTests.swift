import Flutter
import WebKit
import XCTest

@testable import Runner
@testable import webview_flutter_wkwebview

/// iOS may close the app's scene while a speaker's page is still loading.
/// The web view then outlives the plugin that made it.
final class WebViewTests: XCTestCase {
  @MainActor
  func testAPageThatLoadsAfterTheSceneIsGoneDoesNotEndTheApp() throws {
    let engine = FlutterEngine(name: "scene-gone")
    XCTAssertTrue(engine.run())
    AppDelegate.registerPlugins(with: engine)
    let plugin = try XCTUnwrap(
      engine.valuePublished(byPlugin: "WebViewFlutterPlugin") as? WebViewFlutterPlugin)

    weak var registrar: ProxyAPIRegistrar?
    var webView: WKWebView!
    try autoreleasepool {
      let live = try XCTUnwrap(plugin.proxyApiRegistrar)
      registrar = live
      webView = try WebViewProxyAPIDelegate().pigeonDefaultConstructor(
        pigeonApi: live.apiDelegate.pigeonApiUIViewWKWebView(live),
        initialConfiguration: WKWebViewConfiguration())
      // As WebKitWebViewController does for every web view.
      for key in ["estimatedProgress", "URL", "canGoBack"] {
        webView.addObserver(webView, forKeyPath: key, options: .new, context: nil)
      }
    }

    let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first)
    autoreleasepool {
      (plugin as FlutterSceneLifeCycleDelegate).sceneDidDisconnect?(scene)
    }
    XCTAssertNil(plugin.proxyApiRegistrar, "the plugin no longer lets go: is the keeper needed?")

    webView.loadHTMLString("<title>late</title>", baseURL: URL(string: "http://192.0.2.10:8888/"))
    let loaded = expectation(
      for: NSPredicate { view, _ in
        let view = view as! WKWebView
        return view.title == "late" && !view.isLoading
      }, evaluatedWith: webView)
    wait(for: [loaded], timeout: 60)
    XCTAssertEqual(webView.url?.host, "192.0.2.10")
    XCTAssertEqual(registrar?.ignoreCallsToDart, true)
  }

  /// Flutter has already picked the handler of a message when the scene goes,
  /// and runs it after that. The web view it names is no longer known then.
  @MainActor
  func testAMessageOnItsWayWhenTheSceneGoesDoesNotEndTheApp() throws {
    let engine = HandlerTable()
    let plugin = WebViewFlutterPlugin(binaryMessenger: LateCallSafeMessenger(engine))
    // The app keeps it as well (WebViewKeeper).
    let registrar = try XCTUnwrap(plugin.proxyApiRegistrar)
    let webView = WKWebView()
    registrar.instanceManager.addDartCreatedInstance(webView, withIdentifier: 7)
    registrar.instanceManager.addDartCreatedInstance(
      webView.configuration.userContentController, withIdentifier: 8)

    // As Dart encodes them: a list of the object, by its number, and what the
    // call takes. A read, one with an answer that comes later (the call of a
    // user's crash report), and one to another object than the web view.
    let calls: [(name: String, message: Data)] = [
      ("UIViewWKWebView.getUrl", Data([12, 1, 128, 3, 7, 0, 0, 0])),
      (
        "UIViewWKWebView.evaluateJavaScript",
        Data([12, 2, 128, 3, 7, 0, 0, 0, 7, 3]) + Data("1+1".utf8)
      ),
      ("WKUserContentController.removeAllUserScripts", Data([12, 1, 128, 3, 8, 0, 0, 0])),
    ]
    let onTheirWay = try calls.map { call in
      try XCTUnwrap(
        engine.handlers["dev.flutter.pigeon.webview_flutter_wkwebview.\(call.name)"], call.name)
    }
    for (call, run) in zip(calls, onTheirWay) {
      let answered = expectation(description: call.name)
      run(call.message) { reply in
        XCTAssertNotNil(reply, "\(call.name): the message is not understood")
        answered.fulfill()
      }
      wait(for: [answered], timeout: 60)
    }

    let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first)
    (plugin as FlutterSceneLifeCycleDelegate).sceneDidDisconnect?(scene)
    for (call, run) in zip(calls, onTheirWay) {
      var replies: [Data?] = []
      run(call.message) { replies.append($0) }
      XCTAssertEqual(replies, [nil], call.name)
    }
    withExtendedLifetime(registrar) {}
  }

  @MainActor
  func testTheAppGivesTheWebViewPluginTheSafeMessenger() throws {
    let engine = FlutterEngine(name: "late-calls")
    XCTAssertTrue(engine.run())
    AppDelegate.registerPlugins(with: engine)
    let plugin = try XCTUnwrap(
      engine.valuePublished(byPlugin: "WebViewFlutterPlugin") as? WebViewFlutterPlugin)
    XCTAssertTrue(plugin.proxyApiRegistrar?.binaryMessenger is LateCallSafeMessenger)
  }
}

/// Holds the handlers like the engine does, for a test to run them later.
private final class HandlerTable: NSObject, FlutterBinaryMessenger {
  var handlers: [String: FlutterBinaryMessageHandler] = [:]

  func setMessageHandlerOnChannel(
    _ channel: String, binaryMessageHandler handler: FlutterBinaryMessageHandler? = nil
  ) -> FlutterBinaryMessengerConnection {
    handlers[channel] = handler
    return 0
  }

  func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {}
  func send(onChannel channel: String, message: Data?) {}
  func send(
    onChannel channel: String, message: Data?, binaryReply callback: FlutterBinaryReply? = nil
  ) {}
}

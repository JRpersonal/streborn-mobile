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
}

import '../discovery/address.dart';
import 'page_bridge.dart';

enum NavDecision {
  /// Load it in the app's web view.
  inApp,

  /// Hand it to the system (browser, mail app, ...).
  external,

  /// Drop it.
  block,
}

/// Decides where a navigation from a speaker's phone page goes.
///
/// The web view is for speakers only: http(s) on a LAN host (private or
/// link-local IPv4, `.local`, a bare name) stays in the app, so the phone
/// page's own links to the other speakers in the house work. Any other web
/// address, and mail/tel links, go to the system. This is also what keeps
/// the app-wide cleartext permission (Android) from being used for anything
/// but the local network. Donation links are dropped: neither store allows
/// them inside the app ([isDonationUrl]).
NavDecision decideNavigation(String url, {bool isMainFrame = true}) {
  final uri = Uri.tryParse(url);
  if (uri == null) return NavDecision.block;
  final scheme = uri.scheme.toLowerCase();
  if (scheme == 'about' || scheme == 'data' || scheme == 'blob') {
    return NavDecision.inApp;
  }
  if (scheme == 'http' || scheme == 'https') {
    if (isLanHost(uri.host)) return NavDecision.inApp;
    if (isDonationUrl(url)) return NavDecision.block;
    // A sub-frame cannot be "opened in the browser"; leave it to the page.
    return isMainFrame ? NavDecision.external : NavDecision.inApp;
  }
  if (scheme == 'mailto' || scheme == 'tel') {
    return isMainFrame ? NavDecision.external : NavDecision.block;
  }
  return NavDecision.block;
}

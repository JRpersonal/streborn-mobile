import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../l10n/app_localizations.dart';
import '../app_version.dart';
import '../discovery/speaker.dart';
import 'navigation_policy.dart';

/// Shows the speaker's own phone page (served by the agent at `/`).
///
/// Power rule: the phone page polls its speaker while it is open. A page
/// left running in a backgrounded app would keep the speaker out of deep
/// standby all night, so when the app is hidden the web view is blanked, and
/// the page is loaded again when the app comes back.
class SpeakerScreen extends StatefulWidget {
  const SpeakerScreen({super.key, required this.speaker});

  final Speaker speaker;

  @override
  State<SpeakerScreen> createState() => _SpeakerScreenState();
}

class _SpeakerScreenState extends State<SpeakerScreen> {
  late final WebViewController _web;
  late final AppLifecycleListener _life;

  /// Where to go back to after a blank-out (the page may have followed a
  /// link to another speaker).
  late Uri _resumeUrl = widget.speaker.pageUrl;
  bool _blanked = false;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: _onNavigation,
        onPageStarted: (_) {
          if (mounted && !_blanked) {
            setState(() {
              _loading = true;
              _failed = false;
            });
          }
        },
        onPageFinished: (_) {
          if (mounted) setState(() => _loading = false);
        },
        onWebResourceError: (e) {
          if ((e.isForMainFrame ?? true) && !_blanked && mounted) {
            setState(() {
              _loading = false;
              _failed = true;
            });
          }
        },
      ));
    unawaited(_start());
    _life = AppLifecycleListener(onHide: _pause, onShow: _resume);
  }

  /// Marks the user agent as the app's, then loads the page. The marker has
  /// to be in place before the first load: the page reads it once, in its
  /// `<head>`, and hides its browser-only parts (the "Add to Home screen" tip,
  /// its logo tile) from it.
  Future<void> _start() async {
    try {
      final ua = await _web.getUserAgent();
      await _web.setUserAgent(appUserAgent(ua));
    } catch (_) {
      // A platform that cannot report or set the user agent still gets the
      // page, only as a browser would see it.
    }
    // Hidden meanwhile: _resume loads the page when the app is shown again.
    if (!mounted || _blanked) return;
    await _web.loadRequest(_resumeUrl);
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  FutureOr<NavigationDecision> _onNavigation(NavigationRequest req) {
    switch (decideNavigation(req.url, isMainFrame: req.isMainFrame)) {
      case NavDecision.inApp:
        return NavigationDecision.navigate;
      case NavDecision.external:
        unawaited(launchUrl(Uri.parse(req.url),
            mode: LaunchMode.externalApplication));
        return NavigationDecision.prevent;
      case NavDecision.block:
        return NavigationDecision.prevent;
    }
  }

  Future<void> _pause() async {
    if (_blanked) return;
    _blanked = true;
    try {
      final cur = await _web.currentUrl();
      final uri = cur == null ? null : Uri.tryParse(cur);
      if (uri != null &&
          decideNavigation(cur!) == NavDecision.inApp &&
          uri.scheme.startsWith('http')) {
        _resumeUrl = uri;
      }
    } catch (_) {}
    if (!_blanked) return; // shown again while we asked for the URL
    // Unloading the page stops its scripts, timers and requests for good,
    // on both platforms, which a mere pause does not guarantee.
    await _web.loadHtmlString('<!doctype html><title></title>');
  }

  Future<void> _resume() async {
    if (!_blanked) return;
    _blanked = false;
    await _web.loadRequest(_resumeUrl);
  }

  Future<void> _reload() async {
    setState(() {
      _failed = false;
      _loading = true;
    });
    await _web.loadRequest(_resumeUrl);
  }

  Future<void> _back() async {
    if (await _web.canGoBack()) {
      await _web.goBack();
    } else if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: 48,
          leading: IconButton(
            tooltip: l.switchSpeaker,
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: Text(widget.speaker.displayName),
          actions: [
            IconButton(
              tooltip: l.reload,
              icon: const Icon(Icons.refresh),
              onPressed: _reload,
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(2),
            child: _loading
                ? const LinearProgressIndicator(minHeight: 2)
                : const SizedBox(height: 2),
          ),
        ),
        body: _failed
            ? _LoadFailed(
                onRetry: _reload,
                onSwitch: () => Navigator.of(context).pop(),
              )
            : WebViewWidget(controller: _web),
      ),
    );
  }
}

class _LoadFailed extends StatelessWidget {
  const _LoadFailed({required this.onRetry, required this.onSwitch});

  final VoidCallback onRetry;
  final VoidCallback onSwitch;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.wifi_off,
                size: 48, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 16),
            Text(l.pageLoadFailed, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: onRetry, child: Text(l.tryAgain)),
            TextButton(onPressed: onSwitch, child: Text(l.switchSpeaker)),
          ],
        ),
      ),
    );
  }
}

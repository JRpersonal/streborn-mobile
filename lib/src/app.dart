import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import 'discovery/discovery_controller.dart';
import 'discovery/mdns.dart';
import 'discovery/prober.dart';
import 'discovery/registry.dart';
import 'discovery/speaker_store.dart';
import 'platform/app_review.dart';
import 'platform/crash_report.dart';
import 'platform/device_platform.dart';
import 'ui/crash_notice.dart';
import 'ui/remote_focus_ring.dart';
import 'ui/speaker_list_screen.dart';

/// Brand accent of the phone page (its light-theme coral), as the seed for
/// the Material 3 colour scheme.
const _seed = Color(0xFFA8321F);

/// Builds the discovery stack. Tests pass fakes for the network edges.
class AppServices {
  AppServices({
    MdnsBrowser? mdns,
    Prober? prober,
    SpeakerStore? store,
    LocalAddressLister? localAddresses,
    Duration mdnsFallbackDelay = const Duration(seconds: 4),
    bool requirePrivateLan = true,
    DevicePlatform? platform,
    this.crashReports = const ChannelCrashReports(),
    this.reviews = const SystemStoreReviews(),
  }) : controller = DiscoveryController(
          registry: SpeakerRegistry(),
          prober: prober ?? Prober(),
          mdns: mdns ?? NsdMdnsBrowser(),
          store: store ?? PrefsSpeakerStore(),
          localAddresses: localAddresses,
          mdnsFallbackDelay: mdnsFallbackDelay,
          requirePrivateLan: requirePrivateLan,
          platform: platform,
        );

  final DiscoveryController controller;
  final CrashReports crashReports;
  final StoreReviews reviews;
}

class StRebornApp extends StatefulWidget {
  const StRebornApp({super.key, required this.services});

  final AppServices services;

  @override
  State<StRebornApp> createState() => _StRebornAppState();
}

class _StRebornAppState extends State<StRebornApp> {
  @override
  void dispose() {
    widget.services.controller.dispose();
    super.dispose();
  }

  ThemeData _theme(Brightness b) => ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: _seed, brightness: b),
        useMaterial3: true,
      );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: ThemeMode.system,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      // A TV has no mail app, so there is nothing to offer after a crash.
      builder: widget.services.controller.platform.kind == DeviceKind.tv
          ? (_, child) => RemoteFocusRing(child: child!)
          : (_, child) => CrashNotice(
              reports: widget.services.crashReports, child: child!),
      home: SpeakerListScreen(
          controller: widget.services.controller,
          reviews: widget.services.reviews),
    );
  }
}

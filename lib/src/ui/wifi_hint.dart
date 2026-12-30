import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../platform/device_platform.dart';

/// The value of the `device` select in the strings that word a hint for
/// the device the app runs on.
String deviceArg(DeviceKind k) => switch (k) {
      DeviceKind.android => 'android',
      DeviceKind.tablet => 'tablet',
      DeviceKind.iphone => 'iphone',
      DeviceKind.ipad => 'ipad',
      DeviceKind.mac => 'mac',
      DeviceKind.tv => 'tv',
    };

/// Whether a button can lead to the system's Wi-Fi settings. Apple has no
/// public way there, so the text names the path instead.
bool canOpenWifiSettings(DeviceKind k) => !k.isApple;

/// What the button to the Wi-Fi settings says. A TV may be on a cable.
String wifiSettingsLabel(AppLocalizations l, DeviceKind k) =>
    k == DeviceKind.tv ? l.openSettings : l.wifiSettings;

/// "This phone is not on Wi-Fi", what to do about it, and on Android the way
/// to the settings. It needs no close button: it goes when Wi-Fi is back.
///
/// With [signIn] it says instead that the Wi-Fi waits for a sign-in. Android
/// opens that page with a tap on the network in the same settings.
class WifiHint extends StatelessWidget {
  /// A card among other things.
  const WifiHint.card({super.key, required this.platform, this.signIn = false})
      : _card = true;

  /// All there is to see.
  const WifiHint.page({super.key, required this.platform, this.signIn = false})
      : _card = false;

  final DevicePlatform platform;
  final bool signIn;
  final bool _card;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final kind = platform.kind;
    final device = deviceArg(kind);
    final align = _card ? TextAlign.start : TextAlign.center;
    final icon = signIn
        ? Icons.wifi_password
        : kind == DeviceKind.tv || kind == DeviceKind.mac
            ? Icons.lan_outlined
            : Icons.wifi_off;
    final text = Column(
      crossAxisAlignment:
          _card ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(signIn ? l.signInTitle : l.noWifiTitle(device),
            style: theme.textTheme.titleMedium, textAlign: align),
        SizedBox(height: _card ? 4 : 8),
        Text(signIn ? l.signInHint : l.noWifiHint(device),
            style: theme.textTheme.bodyMedium, textAlign: align),
        if (canOpenWifiSettings(kind)) ...[
          SizedBox(height: _card ? 12 : 24),
          FilledButton.icon(
            // Among other things the first of those has the focus.
            autofocus: kind == DeviceKind.tv && !(signIn && _card),
            icon: const Icon(Icons.settings_outlined),
            label: Text(wifiSettingsLabel(l, kind)),
            onPressed: () => unawaited(platform.openWifiSettings()),
          ),
        ],
      ],
    );
    return Semantics(
      container: true,
      liveRegion: true,
      child: _card
          ? Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, color: theme.colorScheme.primary),
                    const SizedBox(width: 12),
                    Expanded(child: text),
                  ],
                ),
              ),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 64, color: theme.colorScheme.primary),
                const SizedBox(height: 16),
                text,
              ],
            ),
    );
  }
}

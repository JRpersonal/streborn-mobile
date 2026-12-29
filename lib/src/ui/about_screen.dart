import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/app_localizations.dart';
import '../app_version.dart';
import '../platform/app_review.dart';
import '../platform/device_platform.dart';
import 'readable_width.dart';

/// The legal notice. Its trademark and "unofficial" lines are required in
/// every STR client (README, website footer, app About); do not remove them.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key, this.showSiri = false, this.reviews});

  /// Null where the app cannot be reviewed (a TV).
  final StoreReviews? reviews;

  /// Whether Siri can control speakers on this device (ios/Runner/Siri).
  final bool showSiri;

  /// App Intents came with iOS 16. [osVersion] is what
  /// `Platform.operatingSystemVersion` says, e.g. "Version 27.3 (Build ...)".
  static bool siriKnowsSpeakers(DeviceKind kind, String osVersion) {
    if (kind != DeviceKind.iphone && kind != DeviceKind.ipad) return false;
    final major = RegExp(r'\d+').firstMatch(osVersion)?[0];
    return (int.tryParse(major ?? '') ?? 0) >= 16;
  }

  static final websiteUrl = Uri.parse('https://st-reborn.de/?from=app');

  /// The bug form for this app (.github/ISSUE_TEMPLATE in the STR repo).
  static final feedbackUrl = Uri.parse(
      'https://github.com/JRpersonal/streborn/issues/new?template=mobile-beta-bug.yml&appversion=$appVersion');

  static const feedbackAddress = 'str@sichtbar-app.de';

  /// A mail for people without a GitHub account. App version and system stand
  /// below the space for the text, so the sender sees everything that is sent.
  static Uri feedbackMail(String system) => Uri.parse(
      'mailto:$feedbackAddress'
      '?subject=${Uri.encodeComponent('ST Reborn app feedback')}'
      '&body=${Uri.encodeComponent('\n\n\nST Reborn $appVersion, $system')}');

  static Future<void> _mail(BuildContext context) async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final uri = feedbackMail(
        '${Platform.operatingSystem} ${Platform.operatingSystemVersion}');
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on PlatformException {
      opened = false;
    }
    if (opened) return;
    await Clipboard.setData(const ClipboardData(text: feedbackAddress));
    messenger.showSnackBar(
        SnackBar(content: Text(l.mailAddressCopied(feedbackAddress))));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = Theme.of(context).textTheme;
    Widget para(String s, [TextStyle? style]) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(s, style: style ?? t.bodyMedium),
        );
    return Scaffold(
      appBar: AppBar(title: Text(l.about)),
      body: ListView(
        padding: readable(context, const EdgeInsets.all(16)),
        children: [
          para('${l.appTitle} $appVersion', t.headlineSmall),
          para(l.aboutWhat),
          if (showSiri) para(l.aboutSiri),
          para(l.aboutTrademark),
          para(l.aboutUnofficial),
          para(l.aboutAsIs),
          para(l.aboutPrivacy),
          para(l.aboutCopyright, t.bodySmall),
          if (reviews case final r?) _RateButton(reviews: r),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.mail_outlined),
              label: Text(l.aboutFeedbackMail),
              onPressed: () => _mail(context),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.feedback_outlined),
              label: Text(l.aboutFeedback),
              onPressed: () =>
                  launchUrl(feedbackUrl, mode: LaunchMode.externalApplication),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.open_in_new),
              label: Text(l.aboutWebsite),
              onPressed: () =>
                  launchUrl(websiteUrl, mode: LaunchMode.externalApplication),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.description_outlined),
              label: Text(l.aboutLicenses),
              onPressed: () => showLicensePage(
                context: context,
                applicationName: l.appTitle,
                applicationLegalese: '${l.aboutCopyright}\n\n'
                    '${l.aboutTrademark}\n${l.aboutUnofficial}',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Leads to the review in the store. Only there once the store has the app.
class _RateButton extends StatefulWidget {
  const _RateButton({required this.reviews});
  final StoreReviews reviews;

  @override
  State<_RateButton> createState() => _RateButtonState();
}

class _RateButtonState extends State<_RateButton> {
  late final Future<bool> _possible = widget.reviews.possible();

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
        future: _possible,
        builder: (context, possible) => possible.data != true
            ? const SizedBox.shrink()
            : Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.star_outline),
                  label: Text(AppLocalizations.of(context).aboutRate),
                  onPressed: widget.reviews.openStore,
                ),
              ),
      );
}

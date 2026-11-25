import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/app_localizations.dart';

/// The legal notice. Its trademark and "unofficial" lines are required in
/// every STR client (README, website footer, app About); do not remove them.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static final websiteUrl = Uri.parse('https://st-reborn.de');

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
        padding: const EdgeInsets.all(16),
        children: [
          para(l.appTitle, t.headlineSmall),
          para(l.aboutWhat),
          para(l.aboutTrademark),
          para(l.aboutUnofficial),
          para(l.aboutAsIs),
          para(l.aboutPrivacy),
          para(l.aboutCopyright, t.bodySmall),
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

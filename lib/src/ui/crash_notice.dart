import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/app_localizations.dart';
import '../platform/crash_report.dart';
import 'about_screen.dart';

/// Says once, above whatever screen is open, that the app crashed the last
/// time, and offers to send the report by mail. The report is thrown away as
/// soon as the user has decided.
class CrashNotice extends StatefulWidget {
  const CrashNotice({super.key, required this.reports, required this.child});

  final CrashReports reports;
  final Widget child;

  @override
  State<CrashNotice> createState() => _CrashNoticeState();
}

class _CrashNoticeState extends State<CrashNotice> {
  late final AppLifecycleListener _life;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    // iOS hands its own account of a crash over some time after the start, so
    // coming back to the app asks again.
    _life = AppLifecycleListener(onShow: () => unawaited(_check()));
    unawaited(_check());
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    if (_shown) return;
    final raw = await widget.reports.pending();
    if (raw == null || _shown || !mounted) return;
    _shown = true;
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    void done() {
      messenger.hideCurrentMaterialBanner();
      unawaited(widget.reports.clear());
    }

    messenger.showMaterialBanner(MaterialBanner(
      key: const ValueKey('crash-notice'),
      leading: const Icon(Icons.report_outlined),
      content: Text(l.crashNotice),
      actions: [
        TextButton(onPressed: done, child: Text(l.crashNo)),
        TextButton(
          onPressed: () {
            done();
            unawaited(_send(messenger, l, crashReportText(raw)));
          },
          child: Text(l.crashSend),
        ),
      ],
    ));
  }

  Future<void> _send(ScaffoldMessengerState messenger, AppLocalizations l,
      String report) async {
    var opened = false;
    try {
      opened = await launchUrl(
          crashReportMail(AboutScreen.feedbackAddress, report),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (opened) return;
    await Clipboard.setData(ClipboardData(text: report));
    messenger.showSnackBar(SnackBar(
      content: Text(l.crashCopied(AboutScreen.feedbackAddress)),
      duration: const Duration(seconds: 12),
    ));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

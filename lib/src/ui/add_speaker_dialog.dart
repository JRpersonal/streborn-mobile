import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../discovery/discovery_controller.dart';
import '../discovery/speaker.dart';
import 'wifi_hint.dart';

/// Manual entry: an address (host or host:port), checked with the same probe
/// as every other mechanism before it is accepted. Pops with the speaker.
class AddSpeakerDialog extends StatefulWidget {
  const AddSpeakerDialog({super.key, required this.controller});

  final DiscoveryController controller;

  @override
  State<AddSpeakerDialog> createState() => _AddSpeakerDialogState();
}

class _AddSpeakerDialogState extends State<AddSpeakerDialog> {
  final _text = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final l = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await widget.controller.addManual(_text.text);
    if (!mounted) return;
    switch (r.outcome) {
      case ManualAddOutcome.invalidAddress:
        setState(() {
          _busy = false;
          _error = l.manualInvalid;
        });
      case ManualAddOutcome.notAnAgent:
        setState(() {
          _busy = false;
          _error = widget.controller.network.missing
              ? l.noWifiTitle(deviceArg(widget.controller.platform.kind))
              : widget.controller.signInNeeded
                  ? l.signInTitle
                  : l.manualNotFound;
        });
      case ManualAddOutcome.added:
        Navigator.of(context).pop<Speaker>(r.speaker);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l.manualTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _text,
            autofocus: true,
            enabled: !_busy,
            keyboardType: TextInputType.url,
            autocorrect: false,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: l.manualLabel,
              hintText: l.manualHint,
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
          const SizedBox(height: 12),
          Text(l.manualHelp, style: Theme.of(context).textTheme.bodySmall),
          if (_busy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(l.add),
        ),
      ],
    );
  }
}

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Draws a clear frame around whatever has the focus. On a TV this is the
/// only sign of where a press of OK goes; Material's own tint is too faint to
/// see from a sofa.
///
/// The speaker's page draws its own frame around its buttons, so a focus that
/// fills most of the screen gets none here.
class RemoteFocusRing extends StatefulWidget {
  const RemoteFocusRing({super.key, required this.child});

  final Widget child;

  @override
  State<RemoteFocusRing> createState() => _RemoteFocusRingState();
}

class _RemoteFocusRingState extends State<RemoteFocusRing>
    with SingleTickerProviderStateMixin {
  final _rect = ValueNotifier<Rect?>(null);
  late final Ticker _ticker;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    FocusManager.instance.addListener(_follow);
    // Follows scrolling and dialogs opening for a moment after a move.
    _ticker = createTicker((t) {
      _update();
      if (t > const Duration(milliseconds: 600)) _ticker.stop();
    });
    _follow();
  }

  void _follow() {
    _ticker
      ..stop()
      ..start();
  }

  void _update() {
    if (!mounted) return;
    final node = FocusManager.instance.primaryFocus;
    final screen = MediaQuery.sizeOf(context);
    Rect? r;
    if (node != null && node is! FocusScopeNode && node.context != null) {
      final box = node.context!.findRenderObject();
      if (box is RenderBox && box.attached && box.hasSize) r = node.rect;
    }
    if (r != null && r.height > screen.height * 0.6) r = null;
    // A text field shows its own cursor and line.
    if (node?.context?.findAncestorWidgetOfExactType<EditableText>() != null) {
      r = null;
    }
    _rect.value = r;
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_follow);
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
    _ticker.dispose();
    _rect.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: (_) {
            if (!_ticker.isActive) _follow();
            return false;
          },
          child: widget.child,
        ),
        ValueListenableBuilder(
          valueListenable: _rect,
          builder: (_, r, _) => r == null
              ? const SizedBox.shrink()
              : Positioned.fromRect(
                  rect: r,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      key: const ValueKey('remote-focus'),
                      decoration: BoxDecoration(
                        border:
                            Border.all(color: const Color(0xFF2F80ED), width: 4),
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

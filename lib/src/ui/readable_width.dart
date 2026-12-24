import 'package:flutter/widgets.dart';

/// The widest a list or a text gets. A tablet has room for more, but lines
/// that long are hard to read and a speaker's row falls apart.
const double maxReadableWidth = 680;

/// [base], widened left and right so the content stays in a centred column of
/// at most [maxReadableWidth]. As list padding, not a narrower list: the whole
/// screen still scrolls.
EdgeInsets readable(BuildContext context, EdgeInsets base) {
  final side = (MediaQuery.sizeOf(context).width - maxReadableWidth) / 2;
  return side <= 0 ? base : base + EdgeInsets.symmetric(horizontal: side);
}

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DoubleProperty, FlagProperty;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";

/// The round checkbox of anything picked out of a list: a chat, a message, a
/// chat to forward to. The tick, and the empty box of [offered], each fade and
/// grow in place, so nothing around them moves.
class Tick extends StatelessWidget {
  const new({
    required this.size,
    required this.ticked,
    this.offered = false,
    super.key,
  });
  final double size;
  final bool ticked;

  /// Unticked, but showing that it can be.
  final bool offered;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DoubleProperty("size", size))
      ..add(FlagProperty("ticked", value: ticked, ifTrue: "ticked"))
      ..add(FlagProperty("offered", value: offered, ifTrue: "offered"));
  }

  @override
  Widget build(BuildContext c) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    Widget face(Color fill, Color ink, IconData icon, {required bool on}) =>
        AnimatedOpacity(
          opacity: on ? 1 : 0,
          duration: c.motion,
          curve: Curves.easeOutCubic,
          child: AnimatedScale(
            scale: on ? 1 : 0.8,
            duration: c.motion,
            curve: Curves.easeOutCubic,
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
              child: Icon(icon, size: size * 0.55, color: ink),
            ),
          ),
        );
    return IgnorePointer(
      child: Stack(
        alignment: Alignment.center,
        children: [
          face(
            cs.surfaceContainerHighest,
            cs.onSurfaceVariant,
            Symbols.check_box_outline_blank_rounded,
            on: offered && !ticked,
          ),
          face(cs.primary, cs.onPrimary, Symbols.check_rounded, on: ticked),
        ],
      ),
    );
  }
}

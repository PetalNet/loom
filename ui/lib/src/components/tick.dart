import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DoubleProperty, FlagProperty;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";

/// The round checkbox of anything picked out of a list: a chat, a message, a
/// chat to forward to. The tick, and the empty ring of [offered], each fade and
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

  /// The ring of an [offered] box, for tests.
  static const ValueKey<String> emptyRing = ValueKey("empty tick");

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
    Widget face(
      BoxDecoration decoration, {
      required bool on,
      Widget? mark,
      Key? key,
    }) => AnimatedOpacity(
          opacity: on ? 1 : 0,
          duration: c.motion,
          curve: Curves.easeOutCubic,
          child: AnimatedScale(
            scale: on ? 1 : 0.8,
            duration: c.motion,
            curve: Curves.easeOutCubic,
            child: Container(
              key: key,
              width: size,
              height: size,
              decoration: decoration,
              child: mark,
            ),
          ),
        );
    return IgnorePointer(
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Material's empty round box: a ring, on the surface's colour so it
          // shows over a photo too.
          face(
            key: emptyRing,
            BoxDecoration(
              color: cs.surface,
              shape: BoxShape.circle,
              border: Border.all(color: cs.onSurfaceVariant, width: 2),
            ),
            on: offered && !ticked,
          ),
          face(
            BoxDecoration(color: cs.primary, shape: BoxShape.circle),
            on: ticked,
            mark: Icon(
              Symbols.check_rounded,
              size: size * 0.55,
              color: cs.onPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

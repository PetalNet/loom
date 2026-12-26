import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        StringProperty;
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";
import "unfold.dart";

/// A line that says something else for a while, such as a handle's label that
/// becomes "Copied": the new words fade in as the old ones fade out, on one
/// clock. With [announce] a screen reader says them.
class SwapText extends StatelessWidget {
  const new(
    this.text, {
    required this.style,
    this.announce = false,
    this.sized = false,
    super.key,
  });
  final String text;
  final TextStyle style;
  final bool announce;

  /// Whether it is as wide and high as its words, and what is around it moves
  /// as they change.
  final bool sized;

  @override
  Widget build(BuildContext context) {
    final Duration motion = context.motion;
    final words = LayoutBuilder(
      builder: (context, room) => AnimatedSwitcher(
        duration: motion,
        layoutBuilder: (now, before) => Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [
            // What leaves takes no room and is not read out again.
            for (final old in before)
              Positioned.fill(
                child: ExcludeSemantics(
                  child: OverflowBox(
                    alignment: AlignmentDirectional.centerStart,
                    maxWidth: room.maxWidth,
                    child: old,
                  ),
                ),
              ),
            ?now,
          ],
        ),
        child: Semantics(
          key: ValueKey(text),
          liveRegion: announce,
          child: Text(text, style: style),
        ),
      ),
    );
    // With reduced motion there is no growing to do, and AnimatedSize can't
    // do it in no time.
    if (!sized || motion == Duration.zero) return words;
    return AnimatedSize(
      duration: motion,
      curve: Unfold.curve,
      alignment: AlignmentDirectional.centerStart,
      child: words,
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("text", text))
      ..add(DiagnosticsProperty<TextStyle>("style", style))
      ..add(FlagProperty("announce", value: announce, ifTrue: "announced"))
      ..add(FlagProperty("sized", value: sized, ifTrue: "sized"));
  }
}

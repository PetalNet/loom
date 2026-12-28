import "dart:math" as math;

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DoubleProperty, FlagProperty;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";

/// [child], an agent's face [size] across, with the small badge that says so
/// (#439) at its lower start corner; the networks' marks have the other one.
/// The badge grows in and out, and takes no room.
class AgentBadged extends StatelessWidget {
  const new({
    required this.agent,
    required this.size,
    required this.child,
    super.key,
  });
  final bool agent;
  final double size;
  final Widget child;

  @override
  Widget build(BuildContext c) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    final double badge = math.max(12, size * .34);
    return Stack(
      clipBehavior: Clip.none,
      // The face is laid out as it would be without this around it.
      fit: StackFit.passthrough,
      children: [
        child,
        PositionedDirectional(
          start: -2,
          bottom: -2,
          child: AnimatedSwitcher(
            duration: c.motion,
            transitionBuilder: (mark, shown) =>
                ScaleTransition(scale: shown, child: mark),
            child: agent
                ? Semantics(
                    label: "Agent",
                    child: Container(
                      width: badge,
                      height: badge,
                      decoration: BoxDecoration(
                        color: cs.tertiaryContainer,
                        shape: BoxShape.circle,
                        // A ring in the surface's colour sets it off.
                        border: Border.all(color: cs.surface, width: 1.5),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Symbols.smart_toy_rounded,
                        size: badge * .66,
                        fill: 1,
                        color: cs.onTertiaryContainer,
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("agent", value: agent, ifTrue: "agent"))
      ..add(DoubleProperty("size", size));
  }
}

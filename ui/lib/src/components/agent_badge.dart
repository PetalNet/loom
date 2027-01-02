import "dart:math" as math;

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DoubleProperty, FlagProperty;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";
import "network_mark.dart";

/// The same mark for a network fan and for a standalone sender face.
class AgentMark extends StatelessWidget {
  const new({required this.size, required this.ring, super.key});
  final double size;
  final double ring;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return MarkWrap(
      size: size,
      ring: ring,
      child: Semantics(
        label: "Agent",
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(markRadius(size)),
            color: cs.primaryContainer,
          ),
          child: Icon(
            Symbols.asterisk_rounded,
            size: size * .78,
            color: cs.onPrimaryContainer,
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DoubleProperty("size", size))
      ..add(DoubleProperty("ring", ring));
  }
}

/// A standalone sender face with no network marks.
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
    final double badge = math.max(12, size * .34);
    return Stack(
      clipBehavior: Clip.none,
      // The face is laid out as it would be without this around it.
      fit: StackFit.passthrough,
      children: [
        child,
        PositionedDirectional(
          end: 0,
          bottom: 0,
          child: AnimatedSwitcher(
            duration: c.motion,
            transitionBuilder: (mark, shown) =>
                ScaleTransition(scale: shown, child: mark),
            child: agent
                ? AgentMark(size: badge, ring: 0)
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

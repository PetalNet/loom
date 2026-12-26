import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty, FlagProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";

/// A part of a list or menu that opens downward and closes again.
///
/// Its height and its opacity ride one value, so what follows it moves on the
/// same frame as its content shows. The content stays until it has closed,
/// rather than vanishing and leaving a gap to shrink (#390). With reduced
/// motion it opens and closes at once.
class Unfold extends HookWidget {
  const new({
    required this.open,
    required this.child,
    this.sideways = false,
    super.key,
  });
  final bool open;
  final Widget child;

  /// Also grows from the start edge to the content's width, for content
  /// wider than what it opens under: a box sized to its contents then
  /// widens on the same frames as it deepens, and never jumps.
  final bool sideways;

  /// The easing of every [Unfold], for anything that must move with one.
  static const Curve curve = Curves.easeOutCubic;

  @override
  Widget build(BuildContext c) {
    final AnimationController shown = useAnimationController(
      initialValue: open ? 1 : 0,
    );
    final Duration motion = c.motion;
    useEffect(() {
      final to = open ? 1.0 : 0.0;
      if (motion == Duration.zero) {
        shown.value = to;
      } else if (shown.value != to || shown.isAnimating) {
        shown.animateTo(to, duration: motion, curve: curve);
      }
      return null;
    }, [open, motion]);
    return UnfoldTransition(open: shown, sideways: sideways, child: child);
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("open", value: open, ifTrue: "open"))
      ..add(FlagProperty("sideways", value: sideways, ifTrue: "sideways"));
  }
}

/// An [Unfold] for something that comes and goes: open while there is a
/// [child], and closing with the last one still in it, which then takes no
/// input. What is there from the start shows at once.
class UnfoldSlot extends HookWidget {
  const new({required this.child, super.key});
  final Widget? child;

  @override
  Widget build(BuildContext c) {
    final ObjectRef<Widget?> last = useRef(child);
    last.value = child ?? last.value;
    final gone = child == null;
    return Unfold(
      open: !gone,
      child: IgnorePointer(
        ignoring: gone,
        child: ExcludeFocus(
          excluding: gone,
          child: ExcludeSemantics(
            excluding: gone,
            child: last.value ?? const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}

/// An [Unfold] that [open] drives, from 0 to 1, for one that has to keep step
/// with other things.
class UnfoldTransition extends StatelessWidget {
  const new({
    required this.open,
    required this.child,
    this.sideways = false,
    super.key,
  });
  final Animation<double> open;
  final Widget child;

  /// See [Unfold.sideways].
  final bool sideways;

  @override
  Widget build(BuildContext c) => AnimatedBuilder(
    animation: open,
    child: child,
    builder: (_, content) {
      final double t = open.value;
      if (t == 0) return const SizedBox.shrink();
      return ClipRect(
        // Open, it leaves alone what its content draws past the edge.
        clipBehavior: t == 1 ? Clip.none : Clip.hardEdge,
        child: Align(
          alignment: sideways
              ? AlignmentDirectional.topStart
              : Alignment.topCenter,
          heightFactor: t,
          widthFactor: sideways ? t : null,
          child: Opacity(opacity: t, child: content),
        ),
      );
    },
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Animation<double>>("open", open))
      ..add(FlagProperty("sideways", value: sideways, ifTrue: "sideways"));
  }
}

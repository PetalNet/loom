import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        ObjectFlagProperty;
import "package:flutter/physics.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../shared/carried.dart";

/// How far up or down, as a part of the screen's height, a photo must be for
/// letting go to send it on its way.
const _commit = .2;

/// A flick this fast (px/s) decides by its direction alone.
const _flick = 600.0;

/// A full-screen viewer on black that a swipe up or down sends away. [child]
/// follows the finger, while the black and [chrome] over it fade by how far it
/// has gone. Everything is worked out from [away].
class SwipeAway extends HookWidget {
  const new({
    required this.away,
    required this.enabled,
    required this.onGone,
    required this.child,
    required this.chrome,
    super.key,
  });

  /// Where [child] is, in screen heights: 0 at rest, -1 gone off the top.
  /// Needs no bounds.
  final AnimationController away;

  /// Whether a new swipe may begin. Turned off, a drag is the child's own.
  final bool enabled;

  /// Told once a swipe has carried [child] off the screen.
  final VoidCallback onGone;

  final Widget child;
  final Widget chrome;

  @override
  Widget build(BuildContext c) {
    final bool moved = useListenableSelector(away, () => away.value != 0);
    final ObjectRef<bool> taken = useRef(false);
    final double height = MediaQuery.sizeOf(c).height;
    final bool still = MediaQuery.disableAnimationsOf(c);

    /// Goes on from where it is, at [speed] screen heights a second.
    void settle({required bool leave, double speed = 0}) {
      final double from = away.value;
      final double to = leave ? (from == 0 ? speed : from).sign : 0;
      if (still || from == to) {
        away.value = to;
        if (leave) onGone();
        return;
      }
      // Going back, slow enough not to come out on the other side.
      final double most = math.sqrt(pageSpring.stiffness) * from.abs();
      final SpringSimulation spring = springTo(
        pageSpring,
        from,
        to,
        speed: leave ? speed : speed.clamp(-most, most),
      );
      unawaited(
        away.animateWith(speed == 0 ? spring : Carried(spring)).then((_) {
          if (leave && c.mounted) onGone();
        }),
      );
    }

    /// Lets go at [velocity] px/s. The farther side of [_commit] leaves, and a
    /// flick decides by where it is headed.
    void release(double velocity) {
      final double at = away.value;
      final bool leave =
          !taken.value &&
          (velocity.abs() > _flick ? velocity * at >= 0 : at.abs() > _commit);
      settle(leave: leave, speed: velocity / height);
    }

    /// One value fades the black and the controls.
    Widget faded(Widget child) => AnimatedBuilder(
      animation: away,
      builder: (_, child) =>
          Opacity(opacity: math.max(0, 1 - away.value.abs()), child: child),
      child: child,
    );

    return Stack(
      children: [
        Positioned.fill(child: faded(const ColoredBox(color: Colors.black))),
        Positioned.fill(
          child: SafeArea(
            child: Stack(
              children: [
                Positioned.fill(
                  child: Listener(
                    onPointerDown: (_) => taken.value = false,
                    // The system took the finger for a gesture of its own.
                    onPointerCancel: (_) => taken.value = true,
                    child: GestureDetector(
                      // A moving photo is caught anywhere.
                      behavior: moved
                          ? HitTestBehavior.opaque
                          : HitTestBehavior.deferToChild,
                      onVerticalDragDown: enabled ? (_) => away.stop() : null,
                      onVerticalDragUpdate: enabled
                          ? (d) => away.value += d.delta.dy / height
                          : null,
                      onVerticalDragEnd: enabled
                          ? (d) => release(d.primaryVelocity ?? 0)
                          : null,
                      // Caught, and then let go without a drag.
                      onVerticalDragCancel: enabled
                          ? () {
                              if (moved && !away.isAnimating) release(0);
                            }
                          : null,
                      child: IgnorePointer(
                        ignoring: moved,
                        child: AnimatedBuilder(
                          animation: away,
                          builder: (_, child) => Transform.translate(
                            offset: Offset(0, away.value * height),
                            child: child,
                          ),
                          child: child,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(ignoring: moved, child: faded(chrome)),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<AnimationController>("away", away))
      ..add(FlagProperty("enabled", value: enabled, ifTrue: "enabled"))
      ..add(ObjectFlagProperty<VoidCallback>.has("onGone", onGone));
  }
}

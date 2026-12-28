import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        DoubleProperty,
        EnumProperty,
        ObjectFlagProperty;
import "package:flutter/gestures.dart" show PointerDeviceKind, VelocityTracker;
import "package:flutter/physics.dart" show SpringSimulation;
import "package:flutter/semantics.dart" show CustomSemanticsAction;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../shared/carried.dart";
import "../../settings/presentation/chat_preferences.dart";

/// Physical directions are independent of the language's writing direction.
/// A horizontal recognizer yields to the vertical inbox scroll gesture.
/// Only touch swipes; Alt+arrow keys and accessibility actions run the same
/// choices.
///
/// The feel is in docs/motion.md: the row follows the finger and gives past
/// [reach], and one thud says that letting go will do it. Backing out is a
/// faint click, and nothing buzzes twice for one swipe.
class SwipeRow extends HookWidget {
  const new({
    required this.child,
    required this.left,
    required this.right,
    required this.run,
    required this.haptics,
    this.backdrop,
    this.archived = false,
    this.radius = 16,
    super.key,
  });

  /// How far the row opens before the action is armed, in dp, and how far
  /// back it goes before it no longer is. The gap keeps a finger that trembles
  /// at the edge from rattling.
  static const armedAt = 48.0;
  static const disarmedAt = 40.0;

  /// How far the row follows the finger exactly. Past it the row gives, less
  /// and less, by [slack] at most. A row that stays open rests here.
  static const reach = 72.0;
  static const slack = 24.0;

  /// A flick this fast, in dp a second, runs the action before it is armed,
  /// once the row is open by [flickFrom].
  static const flick = 900.0;
  static const flickFrom = 24.0;

  /// The speed back toward its place at which letting go of an armed row is a
  /// change of mind.
  static const regret = 300.0;

  /// How long a row that is about to leave the list stays open for that. One
  /// that is still there then, as after a failure, goes back.
  static const hold = Duration(milliseconds: 600);

  final Widget child;

  /// Whether haptic feedback is on.
  final bool Function() haptics;

  /// The row's own fill, if it has one. It stays put under the row and the
  /// revealed action, inside the one rounded clip, so a filled row that is
  /// swiped has no rounded edge of its own where the two meet (#425).
  final Widget? backdrop;
  final SwipeChoice left;
  final SwipeChoice right;
  final ValueChanged<SwipeChoice> run;

  /// The row's chat is archived, so the Archive swipe takes it back out.
  final bool archived;

  /// The row's corner radius, which the swiped shape keeps.
  final double radius;

  @override
  Widget build(BuildContext c) {
    String label(SwipeChoice a) => a.on(archived: archived).$1;

    final bool enabled = left != SwipeChoice.none || right != SwipeChoice.none;
    // Where the row is, in [reach]es, and how far its action is lit.
    final AnimationController at = useAnimationController(
      lowerBound: double.negativeInfinity,
      upperBound: double.infinity,
      initialValue: 0,
    );
    final AnimationController lit = useAnimationController(duration: c.motion);
    // Where the finger has the row, before it gives.
    final ObjectRef<double> finger = useRef<double>(0);
    // Its speed. The recognizer's own is none for a finger that went out and
    // came straight back.
    final ObjectRef<VelocityTracker?> tracker = useRef(null);
    // The side whose action is armed, -1 or 1, or 0.
    final ObjectRef<int> armed = useRef(0);
    // Runs while a row waits to leave the list.
    final ObjectRef<Timer?> leaving = useRef<Timer?>(null);
    // A flicked row is on its way out to show its action, and then turns back.
    final ObjectRef<bool> turning = useRef(false);
    useEffect(
      () =>
          () => leaving.value?.cancel(),
      const [],
    );

    // Flutter's names are not in order of strength on Android, where
    // heavyImpact is a weaker tick than mediumImpact.
    void buzz(Future<void> Function() kind) {
      if (haptics()) unawaited(kind());
    }

    // The gear only opens, so it promises no more than a click.
    void thud(SwipeChoice action) => buzz(
      action == SwipeChoice.setup
          ? HapticFeedback.selectionClick
          : HapticFeedback.mediumImpact,
    );

    void arm(int side) {
      armed.value = side;
      unawaited(side == 0 ? lit.reverse() : lit.forward());
    }

    void rested() {
      if (at.value != 0) return;
      armed.value = 0;
      lit.value = 0;
    }

    /// Springs to [to], in reaches, at the finger's [speed] in dp a second.
    void settle(double to, [double speed = 0]) {
      leaving.value?.cancel();
      leaving.value = null;
      turning.value = false;
      if (c.motion == Duration.zero) {
        at.value = to;
        return rested();
      }
      final double way = to - at.value;
      // Slow enough toward its place not to come out on the other side, and
      // away from it not to fly off.
      final double most = speed * way > 0
          ? math.sqrt(moveSpring.stiffness) * way.abs()
          : 1200 / reach;
      final double from = (speed / reach).clamp(-most, most);
      final SpringSimulation spring = springTo(
        moveSpring,
        at.value,
        to,
        speed: from,
      );
      unawaited(
        at
            .animateWith(from == 0 ? spring : Carried(spring))
            .whenComplete(rested),
      );
    }

    useEffect(() {
      // It turns just short of the end, at the little speed it has left, so it
      // does not stop there first.
      void turn() {
        if (turning.value && at.value.abs() >= .95) {
          settle(0, at.velocity * reach);
        }
      }

      at.addListener(turn);
      return () => at.removeListener(turn);
    });

    void trigger(SwipeChoice action) {
      settle(0);
      if (action != SwipeChoice.none) run(action);
    }

    // With a screen reader no finger has felt the action arm.
    void ask(SwipeChoice action) {
      thud(action);
      trigger(action);
    }

    void grab() {
      leaving.value?.cancel();
      leaving.value = null;
      turning.value = false;
      at.stop();
      final double x = at.value * reach;
      finger.value = _pulled(x);
      if (armed.value != 0 && x.abs() < disarmedAt) arm(0);
    }

    void follow(double by) {
      finger.value = (finger.value + by).clamp(
        left == SwipeChoice.none ? 0.0 : double.negativeInfinity,
        right == SwipeChoice.none ? 0.0 : double.infinity,
      );
      final double x = _given(finger.value);
      at.value = x / reach;
      final int side = x.sign.toInt();
      if (armed.value == 0) {
        if (x.abs() < armedAt) return;
        arm(side);
        thud(side < 0 ? left : right);
      } else if (x.abs() < disarmedAt || side != armed.value) {
        arm(0);
        buzz(HapticFeedback.selectionClick);
      }
    }

    void release(double speed) {
      final double x = at.value * reach;
      if (x == 0) return rested();
      final double outward = speed * x.sign;
      final wasArmed = armed.value != 0;
      final bool go = wasArmed
          ? outward > -regret
          : x.abs() >= flickFrom && outward >= flick;
      if (!go) {
        if (wasArmed) {
          arm(0);
          buzz(HapticFeedback.selectionClick);
        }
        return settle(0, speed);
      }
      final SwipeChoice action = x < 0 ? left : right;
      if (!wasArmed) {
        arm(x.sign.toInt());
        thud(action);
      }
      if (action == SwipeChoice.setup) return settle(x.sign, speed);
      final bool leaves =
          action == SwipeChoice.archive || action == SwipeChoice.low;
      if (leaves && c.motion != Duration.zero) {
        settle(x.sign, speed);
        leaving.value = Timer(hold, () => settle(0));
      } else if (!wasArmed && c.motion != Duration.zero) {
        settle(x.sign, speed);
        turning.value = true;
      } else {
        settle(0, speed);
      }
      run(action);
    }

    return CallbackShortcuts(
      bindings: {
        if (left != SwipeChoice.none)
          const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () =>
              trigger(left),
        if (right != SwipeChoice.none)
          const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): () =>
              trigger(right),
      },
      child: Semantics(
        customSemanticsActions: {
          if (left != SwipeChoice.none)
            CustomSemanticsAction(label: "Swipe left · ${label(left)}"): () =>
                ask(left),
          if (right != SwipeChoice.none)
            CustomSemanticsAction(label: "Swipe right · ${label(right)}"): () =>
                ask(right),
        },
        child: GestureDetector(
          // A finger's swipe. A mouse or trackpad uses the row's hover
          // actions and menu instead.
          supportedDevices: const {
            PointerDeviceKind.touch,
            PointerDeviceKind.stylus,
            PointerDeviceKind.invertedStylus,
          },
          // From where the drag begins, so the row does not jump by the slop.
          onHorizontalDragStart: enabled
              ? (d) {
                  tracker.value = VelocityTracker.withKind(
                    d.kind ?? PointerDeviceKind.touch,
                  );
                  grab();
                }
              : null,
          // A tap or a scroll closes the open gear.
          onHorizontalDragCancel: enabled
              ? () {
                  if (leaving.value == null &&
                      !at.isAnimating &&
                      at.value != 0) {
                    settle(0);
                  }
                }
              : null,
          onHorizontalDragUpdate: enabled
              ? (d) {
                  if (d.sourceTimeStamp case final Duration at?) {
                    tracker.value?.addPosition(at, d.globalPosition);
                  }
                  follow(d.delta.dx);
                }
              : null,
          onHorizontalDragEnd: enabled
              ? (_) => release(
                  tracker.value?.getVelocity().pixelsPerSecond.dx ?? 0,
                )
              : null,
          // The revealed action and the row are one rounded shape (#425):
          // the strip fills the gap the row leaves, square where they meet,
          // and both ride the same value so they move as one (#390).
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: AnimatedBuilder(
              animation: Listenable.merge([at, lit]),
              child: child,
              builder: (context, content) {
                final double x = at.value * reach;
                final SwipeChoice shown = x < 0 ? left : right;
                final double open = x.abs();
                final double ready = (open / armedAt).clamp(0.0, 1.0);
                final double on = swift.transform(lit.value);
                final ColorScheme cs = Theme.of(context).colorScheme;
                return Stack(
                  children: [
                    if (backdrop case final fill?)
                      Positioned.fill(child: IgnorePointer(child: fill)),
                    if (open > 0 && shown != SwipeChoice.none)
                      Positioned(
                        key: const ValueKey("swipe-reveal"),
                        top: 0,
                        bottom: 0,
                        left: x > 0 ? 0 : null,
                        right: x < 0 ? 0 : null,
                        width: open,
                        child: ClipRect(
                          child: ColoredBox(
                            color: Color.lerp(
                              cs.secondaryContainer,
                              cs.primary,
                              on,
                            )!.withValues(alpha: ready),
                            child: OverflowBox(
                              minWidth: 48,
                              maxWidth: 48,
                              child: Opacity(
                                opacity: ready,
                                child: Transform.scale(
                                  scale: .6 + .2 * ready + .2 * on,
                                  child: IconButton(
                                    tooltip: shown == SwipeChoice.setup
                                        ? "Set up swipe actions"
                                        : label(shown),
                                    color: Color.lerp(
                                      cs.onSecondaryContainer,
                                      cs.onPrimary,
                                      on,
                                    ),
                                    // Once run, it is only waiting to leave.
                                    onPressed: () {
                                      if (leaving.value == null) trigger(shown);
                                    },
                                    icon: Icon(shown.on(archived: archived).$2),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    Transform.translate(offset: Offset(x, 0), child: content),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(EnumProperty<SwipeChoice>("left", left))
      ..add(EnumProperty<SwipeChoice>("right", right))
      ..add(DiagnosticsProperty<bool>("archived", archived))
      ..add(DiagnosticsProperty<Widget?>("backdrop", backdrop))
      ..add(DoubleProperty("radius", radius))
      ..add(ObjectFlagProperty<ValueChanged<SwipeChoice>>.has("run", run))
      ..add(ObjectFlagProperty<bool Function()>.has("haptics", haptics));
  }
}

/// Where a row pulled by [finger] shows, which gives past [SwipeRow.reach].
double _given(double finger) {
  final double over = finger.abs() - SwipeRow.reach;
  if (over <= 0) return finger;
  return finger.sign *
      (SwipeRow.reach +
          SwipeRow.slack * (1 - math.exp(-over / SwipeRow.slack)));
}

/// The pull that shows a row at [x]: [_given] the other way round.
double _pulled(double x) {
  final double over = math.min(x.abs() - SwipeRow.reach, SwipeRow.slack * .99);
  if (over <= 0) return x;
  return x.sign *
      (SwipeRow.reach - SwipeRow.slack * math.log(1 - over / SwipeRow.slack));
}

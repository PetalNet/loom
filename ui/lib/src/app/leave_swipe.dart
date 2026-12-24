import "dart:async";

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty, ObjectFlagProperty;
import "package:flutter/gestures.dart";
import "package:flutter/physics.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_ui/material_ui.dart";

import "../shared/page_swipe.dart";

/// How far across the screen the page must be for letting go to leave it.
const _commit = .5;

/// A flick this fast (px/s) decides by its direction alone.
const _flick = 400.0;

/// How much further sideways than up or down a drag must go to be a leave.
/// Anything steeper is the list's scroll.
const _slope = 1.5;

/// How far the page underneath sits to the side while covered, as a part of
/// the screen's width. It moves back into place as the page above leaves.
const _parallax = .25;

/// How much the page underneath is darkened while covered, which is also
/// what tells the two pages apart.
const _shade = .32;

/// Settles in about a quarter of a second, without going past the end.
final _spring = SpringDescription.withDampingRatio(mass: 1, stiffness: 420);

/// A page that opens and closes at once, as go_router's NoTransitionPage
/// does, and that a drag may slide away to show the page under it. Off until
/// the page asks for it with [useLeaveSwipe].
class LeaveSwipePage extends Page<void> {
  const new({required this.child, super.key});
  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) => LeaveSwipeRoute(this);
}

/// The route of a [LeaveSwipePage]. The drag moves the route's own
/// transition, so the page underneath is the real one, in place and live.
class LeaveSwipeRoute extends PageRoute<void> {
  new(LeaveSwipePage page) : super(settings: page);

  bool Function()? _allowed;

  @override
  bool get maintainState => true;
  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  Duration get transitionDuration => Duration.zero;

  /// Slides the page under this one, whatever kind of page that is.
  @override
  DelegatedTransitionBuilder get delegatedTransition => _under;

  /// Pages opened over this one bring their own transition; only another
  /// page of this kind moves it.
  @override
  bool canTransitionTo(TransitionRoute<dynamic> nextRoute) =>
      nextRoute is LeaveSwipeRoute;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> _,
    Animation<double> _,
  ) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: (settings as LeaveSwipePage).child,
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _LeaveDragArea(
    route: this,
    child: _under(
      context,
      animation,
      secondaryAnimation,
      allowSnapshotting,
      SlideTransition(
        position: animation.drive(
          Tween(begin: const Offset(1, 0), end: Offset.zero),
        ),
        textDirection: Directionality.of(context),
        child: child,
      ),
    )!,
  );

  static Widget? _under(
    BuildContext context,
    Animation<double> _,
    Animation<double> covered,
    bool _,
    Widget? child,
  ) => SlideTransition(
    position: covered.drive(
      Tween(
        begin: Offset.zero,
        end: MediaQuery.disableAnimationsOf(context)
            ? Offset.zero
            : const Offset(-_parallax, 0),
      ),
    ),
    textDirection: Directionality.of(context),
    child: AnimatedBuilder(
      animation: covered,
      builder: (_, child) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: _shade * covered.value),
        ),
        child: child,
      ),
      child: child,
    ),
  );

  /// Whether Back would close this page now, and the page lets a drag do it.
  bool get _ready =>
      isCurrent &&
      !isFirst &&
      !willHandlePopInternally &&
      popDisposition == RoutePopDisposition.pop &&
      (_allowed?.call() ?? false);

  bool get _atRest => controller!.isCompleted;

  /// Past half way out.
  bool get _mostlyGone => controller!.value < _commit;

  void _hold() => controller!.stop();

  void _drag(double by) => controller!.value -= by;

  /// Finishes the slide from where the finger left it, at its speed ([speed]
  /// in screen widths a second, positive when leaving).
  void _settle({required bool leave, required bool still, double speed = 0}) {
    final double end = leave ? 0 : 1;
    if (still || controller!.value == end) {
      controller!.value = end;
      if (leave) navigator!.pop();
      return;
    }
    final spring = SpringSimulation(
      _spring,
      controller!.value,
      end,
      -speed,
      tolerance: const Tolerance(distance: .002, velocity: .05),
      snapToEnd: true,
    );
    // Popped only once it is off the screen, so the slide can be caught
    // until then. A caught slide never completes this.
    unawaited(
      (leave
              ? controller!.animateBackWith(spring)
              : controller!.animateWith(spring))
          .then((_) {
            if (leave && isCurrent) navigator!.pop();
          }),
    );
  }

  /// The page is no longer one to leave this way: put it back at once.
  void _reset() {
    if (isActive && !_atRest) controller!.value = 1;
  }
}

/// Lets a drag towards the end of the line slide this page away, while
/// [enabled]. [when] is asked as each drag begins.
void useLeaveSwipe(
  BuildContext context, {
  required bool enabled,
  required bool Function() when,
}) {
  final ModalRoute<Object?>? route = ModalRoute.of(context);
  final ObjectRef<bool Function()> asked = useRef(when)..value = when;
  useEffect(() {
    if (!enabled || route is! LeaveSwipeRoute) return null;
    bool allowed() => asked.value();
    route._allowed = allowed;
    return () {
      if (route._allowed != allowed) return;
      route._allowed = null;
      // This runs while widgets build, when nothing may move.
      WidgetsBinding.instance.addPostFrameCallback((_) => route._reset());
    };
    // asked is a ref, the same one for as long as the page is.
    // ignore_keys: asked
  }, [route, enabled]);
  // Only while this page is in front: a chat over a channel is still a chat.
  final bool front = enabled && route is LeaveSwipeRoute && route.isCurrent;
  useEffect(() {
    if (!front) return null;
    holdPageSwipe(held: true);
    return () => holdPageSwipe(held: false);
  }, [front]);
}

/// Over the whole page, moving or not, so a slide can be caught anywhere and
/// nothing under it is pressed by mistake.
class _LeaveDragArea extends StatelessWidget {
  const new({required this.route, required this.child});
  final LeaveSwipeRoute route;
  final Widget child;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<LeaveSwipeRoute>("route", route));
  }

  @override
  Widget build(BuildContext c) {
    final bool moving = !route._atRest;
    return RawGestureDetector(
      behavior: moving ? HitTestBehavior.opaque : HitTestBehavior.translucent,
      excludeFromSemantics: true,
      gestures: _leaveDrag(c, route),
      child: IgnorePointer(ignoring: moving, child: child),
    );
  }
}

/// Gives the leave drag the first say over [child], a part of the page with
/// sideways drags of its own, for as long as [when] says so. Taps still go to
/// [child].
class LeaveSwipeArea extends StatelessWidget {
  const new({required this.when, required this.child, super.key});
  final bool Function() when;
  final Widget child;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(ObjectFlagProperty<bool Function()>.has("when", when));
  }

  @override
  Widget build(BuildContext c) => Stack(
    fit: StackFit.passthrough,
    children: [
      child,
      if (ModalRoute.of(c) case final LeaveSwipeRoute route)
        Positioned.fill(
          child: RawGestureDetector(
            behavior: HitTestBehavior.translucent,
            excludeFromSemantics: true,
            gestures: _leaveDrag(c, route, when: when),
          ),
        ),
    ],
  );
}

Map<Type, GestureRecognizerFactory> _leaveDrag(
  BuildContext c,
  LeaveSwipeRoute route, {
  bool Function()? when,
}) {
  final sign = Directionality.of(c) == TextDirection.rtl ? -1.0 : 1.0;
  final bool still = MediaQuery.disableAnimationsOf(c);
  final double width = MediaQuery.sizeOf(c).width;
  void letGo() {
    if (!route._atRest && route.isCurrent) {
      route._settle(leave: route._mostlyGone, still: still);
    }
  }

  return {
    _LeaveDrag: GestureRecognizerFactoryWithHandlers<_LeaveDrag>(
      _LeaveDrag.new,
      (drag) {
        drag
          .._route = route
          .._when = when
          .._sign = sign
          .._width = width
          .._edges = MediaQuery.systemGestureInsetsOf(c)
          ..gestureSettings = MediaQuery.gestureSettingsOf(c)
          ..supportedDevices = const {
            PointerDeviceKind.touch,
            PointerDeviceKind.stylus,
            PointerDeviceKind.invertedStylus,
          }
          ..onlyAcceptDragOnThreshold = true
          ..onDown = (_) {
            if (!route._atRest) route._hold();
          }
          ..onUpdate = (d) {
            if (route.isCurrent) route._drag(d.delta.dx * sign / width);
          }
          ..onEnd = (d) {
            if (route._atRest || !route.isCurrent) return;
            // The system took the finger for its own gesture.
            if (drag._cancelled) {
              route._settle(leave: false, still: still);
              return;
            }
            final double speed = (d.primaryVelocity ?? 0) * sign;
            route._settle(
              leave: speed.abs() > _flick ? speed > 0 : route._mostlyGone,
              still: still,
              speed: speed / width,
            );
          }
          ..onCancel = letGo;
      },
    ),
  };
}

/// A drag towards the end of the line, decided once: from its first slop's
/// worth of movement, by direction and slope. Everything inside the page is
/// asked first, so its own drags win where they exist.
class _LeaveDrag extends HorizontalDragGestureRecognizer {
  late LeaveSwipeRoute _route;
  bool Function()? _when;
  late double _sign;
  late double _width;
  late EdgeInsets _edges;

  /// The page was already moving when the finger landed: it follows the
  /// finger at once, either way.
  bool _caught = false;
  bool _against = false;
  bool _cancelled = false;
  bool _tracking = false;
  double _dy = 0;

  @override
  bool isPointerAllowed(PointerEvent event) {
    if (!super.isPointerAllowed(event)) return false;
    if (_tracking) return true;
    if (!_route._atRest) return _route.isCurrent;
    final double x = event.position.dx;
    // The system's own swipe from the edge.
    if (x < _edges.left || x > _width - _edges.right) return false;
    return _route._ready && (_when?.call() ?? true);
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (!_tracking) {
      _tracking = true;
      _caught = !_route._atRest;
      _against = _cancelled = false;
      _dy = 0;
    }
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) _dy += event.delta.dy;
    if (event is PointerCancelEvent) _cancelled = true;
    super.handleEvent(event);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    super.didStopTrackingLastPointer(pointer);
    _tracking = false;
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind kind,
    double? slop,
  ) {
    if (_against) return false;
    if (_caught) return globalDistanceMoved != 0;
    if (!super.hasSufficientGlobalDistanceToAccept(kind, slop)) {
      _against = _dy.abs() > computeHitSlop(kind, gestureSettings);
      return false;
    }
    if (globalDistanceMoved * _sign > _dy.abs() * _slope) return true;
    // Also remembered here: with nothing else to compete with, the arena has
    // already given this drag the finger and a rejection changes nothing.
    _against = true;
    resolve(GestureDisposition.rejected);
    return false;
  }
}

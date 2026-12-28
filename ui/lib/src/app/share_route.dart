// How the share viewer opens (docs/shared-posts.md, docs/motion.md): it grows
// out of the card that was tapped and goes back into it, or fades once
// another post is on screen.
import "dart:math" as math;
import "dart:ui" show lerpDouble;

import "package:material_ui/material_ui.dart";

import "theme.dart";

class ShareRoute extends PageRoute<void> {
  new({
    required this.motion,
    required this.card,
    required this.initial,
    required this.builder,
  });

  /// Zero under reduced motion.
  final Duration motion;

  /// Where the card is now; null once it has gone.
  final Rect? Function() card;

  /// The share that was tapped.
  final String initial;

  /// The page, which says which share is on screen.
  final Widget Function(ValueChanged<String> onCurrent) builder;

  late String _current = initial;

  @override
  Duration get transitionDuration => motion * 1.2;

  @override
  Duration get reverseTransitionDuration => motion;

  // The chat stays as it is under the viewer, and keeps loading for it.
  @override
  bool get opaque => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => builder((id) => _current = id);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => LayoutBuilder(
    builder: (_, box) => AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (_, child) {
        final Size size = box.biggest;
        final Rect full = Offset.zero & size;
        final Rect? from = _current == initial ? card() : null;
        final double t = easeEnter.transform(animation.value);
        final Rect at = from == null ? full : Rect.lerp(from, full, t)!;
        return Stack(
          children: [
            Positioned.fromRect(
              rect: at,
              child: Opacity(
                opacity: from == null ? t : math.min(1, t * 3),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(
                    lerpDouble(from == null ? 0 : 16, 0, t)!,
                  ),
                  child: FittedBox(
                    fit: BoxFit.cover,
                    clipBehavior: Clip.hardEdge,
                    child: SizedBox.fromSize(size: size, child: child),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

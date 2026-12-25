// Photos sent together, drawn as one stack in the timeline (#399, #62), the
// way Beeper groups them: it takes far less room than a tile per photo.
import "dart:math" as math;

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        IterableProperty,
        ObjectFlagProperty;
import "package:flutter/gestures.dart"
    show GestureBinding, PointerDeviceKind, PointerDownEvent, PointerEvent;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../shared/browser_menu.dart";
import "../../session/domain/session.dart";
import "message_arrival.dart";
import "message_parts.dart";

/// A stack shows at most this many photos; the last one counts the rest.
const stackShown = 5;

/// The space between two photos of a stack.
const stackGap = 2.0;

/// Where each shown photo of a stack of [count] sits in a box [width] wide,
/// oldest first: two side by side, three as one large and two small, four
/// as a square, and five or more as two over three.
List<Rect> stackLayout(int count, double width) {
  final double half = (width - stackGap) / 2;
  final double third = (width - stackGap * 2) / 3;
  switch (count) {
    case 2:
      return [
        Rect.fromLTWH(0, 0, half, half),
        Rect.fromLTWH(half + stackGap, 0, half, half),
      ];
    case 3:
      final double height = third * 2 + stackGap;
      final double big = width - stackGap - third;
      return [
        Rect.fromLTWH(0, 0, big, height),
        Rect.fromLTWH(big + stackGap, 0, third, third),
        Rect.fromLTWH(big + stackGap, third + stackGap, third, third),
      ];
    case 4:
      return [
        for (var i = 0; i < 4; i++)
          Rect.fromLTWH(
            i.isEven ? 0 : half + stackGap,
            i < 2 ? 0 : half + stackGap,
            half,
            half,
          ),
      ];
    default:
      return [
        Rect.fromLTWH(0, 0, half, half),
        Rect.fromLTWH(half + stackGap, 0, half, half),
        for (var i = 0; i < 3; i++)
          Rect.fromLTWH(i * (third + stackGap), half + stackGap, third, third),
      ];
  }
}

/// A photo's place in a stack, and its own rounding there.
typedef _Cell = ({Rect box, BorderRadius shape});

/// The shown photos' cells for a stack of [count] in a box [width] wide,
/// and the size of the whole block, whose own corners are [corners]. One
/// photo is the lone tile it was before a second joined it, at [lone].
(List<_Cell>, Size) _cells(
  int count,
  double width,
  Size lone,
  BorderRadius corners,
) {
  final List<Rect> boxes = count < 2
      ? [Offset.zero & lone]
      : stackLayout(count, width);
  final size = count < 2
      ? lone
      : Size(width, boxes.fold<double>(0, (h, r) => math.max(h, r.bottom)));
  // A corner on the block's own outline is the block's; one that meets
  // another photo is nearly square.
  const inner = Radius.circular(4);
  return (
    [
      for (final box in boxes)
        () {
          final bool left = box.left < 1;
          final bool top = box.top < 1;
          final bool right = box.right > size.width - 1;
          final bool bottom = box.bottom > size.height - 1;
          return (
            box: box,
            shape: BorderRadius.only(
              topLeft: left && top ? corners.topLeft : inner,
              topRight: right && top ? corners.topRight : inner,
              bottomLeft: left && bottom ? corners.bottomLeft : inner,
              bottomRight: right && bottom ? corners.bottomRight : inner,
            ),
          );
        }(),
    ],
    size,
  );
}

/// Which photo of a stack the pointer means, for what acts on the whole row
/// (the hover buttons, a swipe to reply): the photo the mouse was last over,
/// or the one a finger came down on. Without one, the row means its newest
/// photo.
class StackAim extends ChangeNotifier {
  Event? _photo;
  BuildContext? _cell;
  int? _touch;
  bool _mouse = false;

  /// The photo meant, while its cell is still on screen.
  Event? get photo => (_cell?.mounted ?? false) ? _photo : null;

  /// That photo's cell, to anchor a menu to.
  BuildContext? get cell => (_cell?.mounted ?? false) ? _cell : null;

  /// The photo under the mouse, which the stack marks.
  Event? get hovered => _mouse ? photo : null;

  void _point(Event photo, BuildContext cell, {int? touch}) {
    _photo = photo;
    _cell = cell;
    _touch = touch;
    _mouse = touch == null;
    notifyListeners();
  }

  /// The mouse left the row.
  void clear() {
    if (_photo == null) return;
    _photo = null;
    _cell = null;
    _touch = null;
    _mouse = false;
    notifyListeners();
  }
}

/// Two or more photos or videos as one rounded block. Each opens on a tap
/// and takes its own long press or right click, so a reaction or a reply
/// still goes to the photo under the finger or the pointer.
///
/// A photo that comes in while the stack is on screen joins it in one
/// motion (#399, #25): the photos already there glide to their new places
/// and the block changes size with them, while the new photo fades in where
/// they make room. Reduced motion shows the new layout at once.
class PhotoStack extends ConsumerStatefulWidget {
  const new({
    required this.photos,
    required this.corners,
    required this.onOpen,
    required this.onMenu,
    this.arrival,
    this.aim,
    super.key,
  }) : assert(photos.length > 1, "one photo is a tile, not a stack");

  /// Oldest first; every one has media.
  final List<Event> photos;

  /// The block's, grouped with the messages around it.
  final BorderRadius corners;

  /// Opens the photo in the lightbox.
  final ValueChanged<Event> onOpen;

  /// The message menu for one photo: at a right-click's pointer, or for a
  /// hold, null, lifting its cell.
  final void Function(Event photo, BuildContext cell, Offset? pointer) onMenu;

  /// Set when the stack's newest photos came in on this frame.
  final Arrival? arrival;

  /// Told which photo the pointer means.
  final StackAim? aim;

  @override
  ConsumerState<PhotoStack> createState() => _PhotoStackState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<String>("photos", photos.map((e) => e.id)))
      ..add(DiagnosticsProperty<BorderRadius>("corners", corners))
      ..add(ObjectFlagProperty<ValueChanged<Event>>.has("onOpen", onOpen))
      ..add(
        ObjectFlagProperty<void Function(Event, BuildContext, Offset?)>.has(
          "onMenu",
          onMenu,
        ),
      )
      ..add(FlagProperty("arrival", value: arrival != null, ifTrue: "joining"))
      ..add(DiagnosticsProperty<StackAim?>("aim", aim));
  }
}

class _PhotoStackState extends ConsumerState<PhotoStack>
    with SingleTickerProviderStateMixin {
  /// Runs while new photos join; null for a stack that shows settled.
  AnimationController? _join;
  late final Animation<double> _move;
  late final Animation<double> _fade;

  /// How many photos the stack had before the new ones.
  int _before = 0;

  /// The lone tile the stack grew from. Kept from the first build, so a
  /// photo whose own shape comes in with its bytes cannot jerk the motion.
  Size? _tile;

  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    final Arrival? arrival = widget.arrival;
    if (arrival == null ||
        arrival.joined < 1 ||
        arrival.joined >= widget.photos.length ||
        !arrival.take()) {
      return;
    }
    _before = widget.photos.length - arrival.joined;
    final AnimationController join = _join = AnimationController(
      vsync: this,
      duration: arrivalMotion,
    );
    // The same motion as a message easing in, so the chat moves one way.
    _move = CurvedAnimation(parent: join, curve: Easing.standard);
    _fade = CurvedAnimation(
      parent: join,
      curve: const Interval(0, .7, curve: Easing.standardDecelerate),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AnimationController? join = _join;
    if (join == null || join.isCompleted) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      join.value = 1;
    } else if (!join.isAnimating) {
      join.forward();
    }
  }

  @override
  void didUpdateWidget(PhotoStack old) {
    super.didUpdateWidget(old);
    // Another count than the one the motion was for: show it settled.
    if (old.photos.length != widget.photos.length) _join?.value = 1;
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    _join?.dispose();
    super.dispose();
  }

  /// A finger that comes down anywhere but on the photo last touched no
  /// longer means that photo. Cells hear a touch before this does.
  void _onPointer(PointerEvent event) {
    final StackAim? aim = widget.aim;
    if (aim == null ||
        event is! PointerDownEvent ||
        event.kind == PointerDeviceKind.mouse ||
        aim._mouse ||
        aim._touch == event.pointer) {
      return;
    }
    aim.clear();
  }

  @override
  Widget build(BuildContext c) {
    final List<Event> photos = widget.photos;
    final AnimationController? join = _join;
    final Size first = _tile ??= MediaView.tileSize(
      c,
      ref,
      photos.first.media!,
    );
    return LayoutBuilder(
      builder: (c, limits) {
        // Never wider than the bubble it sits in, which on a phone is a
        // little narrower than a tile may be.
        final double width = math.min(MediaView.tileWidth(c), limits.maxWidth);
        final Size lone = first.width > width
            ? first * (width / first.width)
            : first;
        final (List<_Cell> cells, Size size) = _cells(
          photos.length,
          width,
          lone,
          widget.corners,
        );
        final int more = photos.length - cells.length;
        if (join == null || join.isCompleted) {
          return _block(c, cells, cells, size, 1, 1, more, more);
        }
        final (List<_Cell> from, Size fromSize) = _cells(
          _before,
          width,
          lone,
          widget.corners,
        );
        final int moreBefore = math.max(0, _before - from.length);
        return AnimatedBuilder(
          animation: join,
          builder: (c, _) => _block(
            c,
            from,
            cells,
            Size.lerp(fromSize, size, _move.value)!,
            _move.value,
            _fade.value,
            moreBefore,
            more,
          ),
        );
      },
    );
  }

  /// The block with each photo [t] of the way from its cell in [from] to
  /// its cell in [to]; a photo with no cell in [from] is new, and is [fade]
  /// of the way in. [moreBefore] and [more] count the photos not shown.
  Widget _block(
    BuildContext c,
    List<_Cell> from,
    List<_Cell> to,
    Size size,
    double t,
    double fade,
    int moreBefore,
    int more,
  ) {
    final List<Event> photos = widget.photos;
    final StackAim? aim = widget.aim;
    final ColorScheme scheme = Theme.of(c).colorScheme;
    Widget cell(int i) {
      final Event photo = photos[i];
      final bool fresh = i >= from.length;
      final Rect box = fresh
          ? to[i].box
          : Rect.lerp(from[i].box, to[i].box, t)!;
      final BorderRadius shape = fresh
          ? to[i].shape
          : BorderRadius.lerp(from[i].shape, to[i].shape, t)!;
      final hidden = i == to.length - 1 ? more : 0;
      Widget framed(BuildContext cell, double marked) => ClipRRect(
        borderRadius: shape,
        // The same hairline as a lone tile, on each photo's own shape;
        // heavier and in the accent on the photo the mouse means.
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border.all(
              color: Color.lerp(scheme.outlineVariant, scheme.primary, marked)!,
              width: 1 + marked,
            ),
            borderRadius: shape,
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              MediaView(
                key: ValueKey((photo.roomId, photo.id)),
                media: photo.media!,
                cell: to[i].box.size,
                onOpen: () => widget.onOpen(photo),
              ),
              if (hidden > 0)
                IgnorePointer(
                  child: Opacity(
                    // The count comes in with the photo that made it.
                    opacity: moreBefore > 0 ? 1 : fade,
                    child: ColoredBox(
                      color: const Color(0x99000000),
                      child: Center(
                        child: Text(
                          "+$hidden",
                          style: type(22, FontWeight.w600, Colors.white),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
      return Positioned.fromRect(
        key: ValueKey(photo.id),
        rect: box,
        child: Opacity(
          opacity: fresh ? fade : 1,
          child: Semantics(
            button: true,
            label: hidden > 0
                ? "Photo ${i + 1} of ${photos.length}, "
                      "and $hidden more"
                : "Photo ${i + 1} of ${photos.length}",
            child: Builder(
              builder: (cell) => MouseRegion(
                onEnter: (_) => aim?._point(photo, cell),
                child: Listener(
                  onPointerDown: (e) {
                    if (e.kind != PointerDeviceKind.mouse) {
                      aim?._point(photo, cell, touch: e.pointer);
                    }
                  },
                  child: GestureDetector(
                    // A right click opens this photo's menu, not the
                    // row's, which is its newest photo's; and Loom's, not
                    // the browser's too.
                    onSecondaryTapDown: (_) => skipBrowserMenu(),
                    onSecondaryTapUp: (d) =>
                        widget.onMenu(photo, cell, d.globalPosition),
                    child: GestureDetector(
                      // A finger's hold, as on a bubble.
                      supportedDevices: const {
                        PointerDeviceKind.touch,
                        PointerDeviceKind.stylus,
                        PointerDeviceKind.invertedStylus,
                        PointerDeviceKind.unknown,
                      },
                      onLongPress: () => widget.onMenu(photo, cell, null),
                      child: aim == null
                          ? framed(cell, 0)
                          : ListenableBuilder(
                              listenable: aim,
                              builder: (_, _) => TweenAnimationBuilder<double>(
                                tween: Tween(end: aim.hovered == photo ? 1 : 0),
                                duration: c.motion,
                                builder: (_, marked, _) => framed(cell, marked),
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox.fromSize(
      size: size,
      child: Stack(
        // It clips: a photo still on its way overhangs the block as it
        // changes size.
        children: [
          // New photos lie under the ones making room for them.
          for (var i = from.length; i < to.length; i++) cell(i),
          for (var i = 0; i < from.length; i++) cell(i),
        ],
      ),
    );
  }
}

import "dart:math" as math;

import "package:flutter/foundation.dart";
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/touch_hold.dart";
import "../../../shared/browser_menu.dart";
import "../../../shared/carried.dart";

/// Distance (logical pixels) a finger must travel after a long press before
/// pin reordering starts. Above `kTouchSlop` (18 dp) so natural thumb roll on
/// release still opens the menu instead of being mistaken for a drag.
const _dragSlop = 24.0;

/// How much larger a pin is while it is held.
const _lifted = .05;

/// A stationary hold opens the menu on release. A drag past [_dragSlop] moves
/// exactly one contact to the target's slot. A mouse drags without holding
/// and opens the menu with a right click. Filtered grids keep only the menu
/// gesture.
///
/// The pin's copy follows the pointer while the pin itself stays in its cell,
/// faded. Let go, the copy travels to wherever that cell is by then, its new
/// one or the one it came from (#390).
class PinDrag extends StatefulWidget {
  const new({
    required this.id,
    required this.enabled,
    required this.onMove,
    required this.onDrag,
    required this.onMenu,
    required this.onOpen,
    required this.child,
    this.selected = false,
    this.selectedFill,
    this.radius = 16,
    this.shown = kAlwaysCompleteAnimation,
    super.key,
  });
  final String id;
  final bool enabled;
  final bool selected;

  /// The open chat's highlight, where the hover colour is not enough.
  final Color? selectedFill;
  final double radius;
  final void Function(String, String) onMove;
  final ValueChanged<bool> onDrag;

  /// Opens the menu from this pin's [BuildContext]: at a right-click's global
  /// position, or null for a hold.
  final void Function(BuildContext, Offset? pointer) onMenu;
  final VoidCallback onOpen;

  /// How much of the pin's cell shows. Dropped where the grid closes over it,
  /// the pin goes with its cell.
  final Animation<double> shown;
  final Widget child;

  @override
  State<PinDrag> createState() => _PinDragState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("id", id))
      ..add(DiagnosticsProperty<bool>("enabled", enabled))
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"))
      ..add(ColorProperty("selectedFill", selectedFill))
      ..add(DoubleProperty("radius", radius))
      ..add(DiagnosticsProperty<Animation<double>>("shown", shown))
      ..add(
        ObjectFlagProperty<void Function(String, String)>.has("onMove", onMove),
      )
      ..add(ObjectFlagProperty<ValueChanged<bool>>.has("onDrag", onDrag))
      ..add(
        ObjectFlagProperty<void Function(BuildContext, Offset?)>.has(
          "onMenu",
          onMenu,
        ),
      )
      ..add(ObjectFlagProperty<VoidCallback>.has("onOpen", onOpen));
  }
}

class _PinDragState extends State<PinDrag>
    with TickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  /// From in its cell, 0, to lifted, 1. The copy's size and what is left of
  /// the pin in its cell both come from it.
  late final _lift = AnimationController(vsync: this);

  /// The way of the let go copy to its cell. Only its place may go past 1.
  late final _way = AnimationController.unbounded(vsync: this);
  bool _holding = false;
  bool _mouse = false;
  bool _moved = false;
  Offset _displacement = Offset.zero;
  EdgeDraggingAutoScroller? _scroller;

  /// The copy on its way to its cell.
  OverlayEntry? _copy;

  /// How far from its cell a held pin was let go that had not been moved. It
  /// goes back in place, under its menu.
  Offset? _wobble;

  @override
  bool get wantKeepAlive => _holding || _copy != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A page over this one stops its clocks, and the copy, which floats over
    // both, would stay where it is.
    if (!TickerMode.valuesOf(context).enabled && !_holding) _land();
  }

  @override
  void dispose() {
    // A drag ends without a word to a pin that went meanwhile.
    _scroller?.stopAutoScroll();
    _removeCopy();
    _lift.dispose();
    _way.dispose();
    super.dispose();
  }

  void _removeCopy() {
    _copy
      ?..remove()
      ..dispose();
    _copy = null;
  }

  /// Puts the pin in its cell at once.
  void _land() {
    _way.stop();
    _removeCopy();
    _wobble = null;
    _lift.value = 0;
    updateKeepAlive();
  }

  void _start() {
    _way.stop();
    _removeCopy();
    _displacement = Offset.zero;
    _moved = false;
    setState(() {
      _holding = true;
      _wobble = null;
    });
    updateKeepAlive();
    _lift
      ..value = 0
      ..animateTo(1, duration: context.motion, curve: swift);
  }

  void _update(BuildContext context, DragUpdateDetails update) {
    _displacement += update.delta;
    if (!_moved && _displacement.distance > _dragSlop) {
      _moved = true;
      widget.onDrag(true);
      if (Scrollable.maybeOf(context) case final scrollable?) {
        _scroller = EdgeDraggingAutoScroller(scrollable, velocityScalar: 10);
      }
    }
    if (_moved) {
      _scroller?.startAutoScrollIfNecessary(
        Rect.fromCenter(center: update.globalPosition, width: 40, height: 80),
      );
    }
  }

  void _end(DraggableDetails details) {
    _scroller?.stopAutoScroll();
    _scroller = null;
    final bool moved = _moved;
    _moved = false;
    _holding = false;
    _release(details, moved: moved);
    updateKeepAlive();
    if (moved) widget.onDrag(false);
    // A mouse opens the menu with a right click instead.
    if (!_mouse && !moved && !details.wasAccepted) {
      widget.onMenu(context, null);
    }
  }

  /// Sends the pin from where it was let go back to its cell.
  void _release(DraggableDetails details, {required bool moved}) {
    final Offset? cell = _cell();
    // Under another page there is nothing to see, and over it nothing to show.
    final bool covered =
        !TickerMode.valuesOf(context).enabled ||
        !(ModalRoute.of(context)?.isCurrent ?? true);
    if (context.motion == Duration.zero || cell == null || covered) {
      return setState(_land);
    }
    if (!moved) {
      // All of its wobble shows at once, however far it had been lifted.
      final double from = math.max(_lift.value, .01);
      setState(() => _wobble = (details.offset - cell) / from);
      _lift
        ..value = from
        ..animateTo(
          0,
          duration: context.motion,
          curve: swift,
        ).whenCompleteOrCancel(() {
          if (mounted && _lift.value == 0) setState(() => _wobble = null);
        });
      return;
    }
    _fly(details, cell);
  }

  void _fly(DraggableDetails details, Offset cell) {
    final OverlayState overlay = Overlay.of(context);
    final Size size = (context.findRenderObject()! as RenderBox).size;
    final double lifted = _lift.value;
    final ThemeData theme = Theme.of(context);
    var to = cell;
    _lift.stop();
    final OverlayEntry copy = _copy = OverlayEntry(
      builder: (c) => AnimatedBuilder(
        // [PinDrag.shown] is only read: it may be set while the page is built,
        // and this is no part of the page.
        animation: _way,
        builder: (c, pin) {
          // Its cell may still be on the way to another place itself.
          to = _cell() ?? to;
          final double way = _way.value;
          final Offset at = (overlay.context.findRenderObject()! as RenderBox)
              .globalToLocal(Offset.lerp(details.offset, to, way)!);
          return Positioned(
            left: at.dx,
            top: at.dy,
            child: Opacity(
              opacity: widget.shown.value.clamp(0, 1),
              child: Transform.scale(
                scale: 1 + _lifted * lifted * (1 - way.clamp(0, 1)),
                child: pin,
              ),
            ),
          );
        },
        child: ExcludeSemantics(
          child: IgnorePointer(
            child: Theme(data: theme, child: _floating(size)),
          ),
        ),
      ),
    );
    overlay.insert(copy);
    final Offset path = cell - details.offset;
    final Offset finger = details.velocity.pixelsPerSecond;
    final double far = path.distanceSquared;
    // The part of the finger's speed that is along the path, in paths a
    // second. Without a path there is nowhere to go.
    final double speed = far < 1
        ? 0
        : (finger.dx * path.dx + finger.dy * path.dy) / far;
    _way
      ..value = 0
      ..animateWith(Carried(springTo(moveSpring, 0, 1, speed: speed)))
          .whenCompleteOrCancel(() {
            if (!mounted || _copy != copy) return;
            setState(_land);
          });
    setState(() {});
  }

  /// Where the pin's cell is on the screen, or null while it is not laid out.
  Offset? _cell() {
    if (!mounted) return null;
    final RenderObject? box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final Offset at = box.localToGlobal(Offset.zero);
    return at.isFinite ? at : null;
  }

  /// The pin as it floats over the page.
  Widget _floating(Size size) => Material(
    color: Colors.transparent,
    child: HeroMode(
      enabled: false,
      child: SizedBox.fromSize(size: size, child: widget.child),
    ),
  );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final tile = Semantics(
      selected: widget.selected,
      child: Material(
        color: widget.selected
            ? widget.selectedFill ?? Theme.of(context).hoverColor
            : Colors.transparent,
        borderRadius: BorderRadius.circular(widget.radius),
        clipBehavior: Clip.antiAlias,
        child: TouchHold(
          onHold: widget.enabled ? null : () => widget.onMenu(context, null),
          child: InkWell(
            onTap: widget.onOpen,
            onSecondaryTapDown: (_) => skipBrowserMenu(),
            onSecondaryTapUp: (d) => widget.onMenu(context, d.globalPosition),
            borderRadius: BorderRadius.circular(widget.radius),
            child: widget.child,
          ),
        ),
      ),
    );
    if (!widget.enabled) return tile;
    final Color fill = Theme.of(context).colorScheme.secondaryContainer;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(
          constraints.hasBoundedWidth ? constraints.maxWidth : 108,
          constraints.hasBoundedHeight ? constraints.maxHeight : 120,
        );
        final Widget feedback = AnimatedBuilder(
          animation: _lift,
          builder: (_, pin) =>
              Transform.scale(scale: 1 + _lifted * _lift.value, child: pin),
          child: _floating(size),
        );
        // While its copy is away the pin shows faintly in its cell.
        final Widget resting = AnimatedBuilder(
          animation: _lift,
          builder: (_, pin) {
            final double lift = _lift.value;
            final Offset? wobble = _wobble;
            return Opacity(
              opacity: wobble == null ? 1 - .75 * lift : 1,
              child: Transform.translate(
                offset: (wobble ?? Offset.zero) * lift,
                child: Transform.scale(
                  scale: wobble == null ? 1 : 1 + _lifted * lift,
                  child: pin,
                ),
              ),
            );
          },
          child: tile,
        );
        // Another pointer over the pin must not end the drag that is on.
        void pointer(PointerEvent e) {
          final mouse = e.kind == PointerDeviceKind.mouse;
          if (mouse != _mouse && !_holding) setState(() => _mouse = mouse);
        }

        // A mouse always hovers before it presses, so its press drags at
        // once as on any desktop; a finger holds first so the grid scrolls.
        return MouseRegion(
          onHover: pointer,
          child: Listener(
            onPointerDown: pointer,
            child: DragTarget<String>(
              onWillAcceptWithDetails: (d) => d.data != widget.id,
              onAcceptWithDetails: (d) => widget.onMove(d.data, widget.id),
              builder: (context, incoming, _) => AnimatedContainer(
                duration: context.withTheme(context.motion),
                curve: swift,
                decoration: BoxDecoration(
                  color: incoming.isEmpty ? fill.withValues(alpha: 0) : fill,
                  borderRadius: BorderRadius.circular(widget.radius),
                ),
                child: Semantics(
                  onLongPress: () => widget.onMenu(context, null),
                  child: _mouse
                      ? Draggable<String>(
                          data: widget.id,
                          maxSimultaneousDrags: 1,
                          onDragStarted: _start,
                          onDragUpdate: (d) => _update(context, d),
                          onDragEnd: _end,
                          feedback: feedback,
                          child: resting,
                        )
                      : LongPressDraggable<String>(
                          data: widget.id,
                          maxSimultaneousDrags: 1,
                          onDragStarted: _start,
                          onDragUpdate: (d) => _update(context, d),
                          onDragEnd: _end,
                          feedback: feedback,
                          child: resting,
                        ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

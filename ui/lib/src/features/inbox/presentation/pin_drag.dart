import "package:flutter/foundation.dart";
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/touch_hold.dart";
import "../../../shared/browser_menu.dart";

/// Distance (logical pixels) a finger must travel after a long press before
/// pin reordering starts. Above `kTouchSlop` (18 dp) so natural thumb roll on
/// release still opens the menu instead of being mistaken for a drag.
const _dragSlop = 24.0;

/// A stationary hold opens the menu on release. A drag past [_dragSlop] moves
/// exactly one contact to the target's slot. A mouse drags without holding
/// and opens the menu with a right click. Filtered grids keep only the menu
/// gesture.
class PinDrag extends HookWidget {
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
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ValueNotifier<bool> holding = useState(false);
    final ValueNotifier<bool> dragging = useState(false);
    useAutomaticKeepAlive(wantKeepAlive: holding.value);
    final ObjectRef<Offset> displacement = useRef(Offset.zero);
    final ObjectRef<bool> moved = useRef(false);
    final ObjectRef<EdgeDraggingAutoScroller?> scroller =
        useRef<EdgeDraggingAutoScroller?>(null);
    final ValueNotifier<bool> mouse = useState(false);
    final tile = Semantics(
      selected: selected,
      child: Material(
        color: selected
            ? selectedFill ?? Theme.of(context).hoverColor
            : Colors.transparent,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: TouchHold(
          onHold: enabled ? null : () => onMenu(context, null),
          child: InkWell(
            onTap: onOpen,
            onSecondaryTapDown: (_) => skipBrowserMenu(),
            onSecondaryTapUp: (d) => onMenu(context, d.globalPosition),
            borderRadius: BorderRadius.circular(radius),
            child: child,
          ),
        ),
      ),
    );
    if (!enabled) return tile;
    return LayoutBuilder(
      builder: (context, constraints) {
        final double feedbackWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : 108.0;
        final double feedbackHeight = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : 120.0;
        // A mouse always hovers before it presses, so its press drags at
        // once as on any desktop; a finger holds first so the grid scrolls.
        return MouseRegion(
          onHover: (e) => mouse.value = e.kind == PointerDeviceKind.mouse,
          child: Listener(
            onPointerDown: (e) =>
                mouse.value = e.kind == PointerDeviceKind.mouse,
            child: DragTarget<String>(
              onWillAcceptWithDetails: (d) => d.data != id,
              onAcceptWithDetails: (d) => onMove(d.data, id),
              builder: (context, incoming, _) => DecoratedBox(
                decoration: BoxDecoration(
                  color: incoming.isEmpty
                      ? null
                      : Theme.of(context).colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(radius),
                ),
                child: Semantics(
                  onLongPress: () => onMenu(context, null),
                  child: mouse.value
                      ? Draggable<String>(
                          data: id,
                          maxSimultaneousDrags: 1,
                          onDragStarted: () {
                            displacement.value = Offset.zero;
                            moved.value = false;
                            holding.value = true;
                            dragging.value = false;
                          },
                          onDragUpdate: (update) {
                            displacement.value += update.delta;
                            if (!moved.value &&
                                displacement.value.distance > _dragSlop) {
                              moved.value = true;
                              dragging.value = true;
                              onDrag(true);
                              final ScrollableState? scrollable =
                                  Scrollable.maybeOf(context);
                              if (scrollable != null) {
                                scroller.value = EdgeDraggingAutoScroller(
                                  scrollable,
                                  velocityScalar: 10,
                                );
                              }
                            }
                            if (moved.value) {
                              scroller.value?.startAutoScrollIfNecessary(
                                Rect.fromCenter(
                                  center: update.globalPosition,
                                  width: 40,
                                  height: 80,
                                ),
                              );
                            }
                          },
                          onDragEnd: (details) {
                            scroller.value?.stopAutoScroll();
                            scroller.value = null;
                            final bool wasMoved = moved.value;
                            holding.value = false;
                            dragging.value = false;
                            moved.value = false;
                            if (wasMoved) onDrag(false);
                            // A mouse opens the menu with a right click instead.
                            if (!mouse.value &&
                                !wasMoved &&
                                !details.wasAccepted) {
                              onMenu(context, null);
                            }
                          },
                          feedback: Transform.scale(
                            scale: 1.05,
                            child: Material(
                              color: Colors.transparent,
                              child: HeroMode(
                                enabled: false,
                                child: SizedBox(
                                  width: feedbackWidth,
                                  height: feedbackHeight,
                                  child: child,
                                ),
                              ),
                            ),
                          ),
                          childWhenDragging: Opacity(
                            opacity: dragging.value ? .25 : 0,
                            child: child,
                          ),
                          child: tile,
                        )
                      : LongPressDraggable<String>(
                          data: id,
                          maxSimultaneousDrags: 1,
                          onDragStarted: () {
                            displacement.value = Offset.zero;
                            moved.value = false;
                            holding.value = true;
                            dragging.value = false;
                          },
                          onDragUpdate: (update) {
                            displacement.value += update.delta;
                            if (!moved.value &&
                                displacement.value.distance > _dragSlop) {
                              moved.value = true;
                              dragging.value = true;
                              onDrag(true);
                              final ScrollableState? scrollable =
                                  Scrollable.maybeOf(context);
                              if (scrollable != null) {
                                scroller.value = EdgeDraggingAutoScroller(
                                  scrollable,
                                  velocityScalar: 10,
                                );
                              }
                            }
                            if (moved.value) {
                              scroller.value?.startAutoScrollIfNecessary(
                                Rect.fromCenter(
                                  center: update.globalPosition,
                                  width: 40,
                                  height: 80,
                                ),
                              );
                            }
                          },
                          onDragEnd: (details) {
                            scroller.value?.stopAutoScroll();
                            scroller.value = null;
                            final bool wasMoved = moved.value;
                            holding.value = false;
                            dragging.value = false;
                            moved.value = false;
                            if (wasMoved) onDrag(false);
                            // A mouse opens the menu with a right click instead.
                            if (!mouse.value &&
                                !wasMoved &&
                                !details.wasAccepted) {
                              onMenu(context, null);
                            }
                          },
                          feedback: Transform.scale(
                            scale: 1.05,
                            child: Material(
                              color: Colors.transparent,
                              child: HeroMode(
                                enabled: false,
                                child: SizedBox(
                                  width: feedbackWidth,
                                  height: feedbackHeight,
                                  child: child,
                                ),
                              ),
                            ),
                          ),
                          childWhenDragging: Opacity(
                            opacity: dragging.value ? .25 : 0,
                            child: child,
                          ),
                          child: tile,
                        ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("id", id))
      ..add(DiagnosticsProperty<bool>("enabled", enabled))
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"))
      ..add(ColorProperty("selectedFill", selectedFill))
      ..add(DoubleProperty("radius", radius))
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

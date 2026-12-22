import "package:flutter/foundation.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_ui/material_ui.dart";

/// A stationary hold opens the menu on release. A drag moves exactly one
/// contact to the target's slot. Filtered grids keep only the menu gesture.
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
    super.key,
  });
  final String id;
  final bool enabled;
  final bool selected;
  final void Function(String, String) onMove;
  final ValueChanged<bool> onDrag;
  final VoidCallback onMenu;
  final VoidCallback onOpen;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final holding = useState(false);
    useAutomaticKeepAlive(wantKeepAlive: holding.value);
    final displacement = useRef(Offset.zero);
    final moved = useRef(false);
    final scroller = useRef<EdgeDraggingAutoScroller?>(null);
    final tile = Semantics(
      selected: selected,
      child: Material(
        color: selected ? Theme.of(context).hoverColor : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          onSecondaryTap: onMenu,
          onLongPress: enabled ? null : onMenu,
          borderRadius: BorderRadius.circular(16),
          child: child,
        ),
      ),
    );
    if (!enabled) return tile;
    return DragTarget<String>(
      onWillAcceptWithDetails: (d) => d.data != id,
      onAcceptWithDetails: (d) => onMove(d.data, id),
      builder: (context, incoming, _) => DecoratedBox(
        decoration: BoxDecoration(
          color: incoming.isEmpty
              ? null
              : Theme.of(context).colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Semantics(
          onLongPress: onMenu,
          child: LongPressDraggable<String>(
            data: id,
            maxSimultaneousDrags: 1,
            onDragStarted: () {
              displacement.value = Offset.zero;
              moved.value = false;
              holding.value = true;
              onDrag(true);
              final scrollable = Scrollable.maybeOf(context);
              if (scrollable != null) {
                scroller.value = EdgeDraggingAutoScroller(
                  scrollable,
                  velocityScalar: 10,
                );
              }
            },
            onDragUpdate: (update) {
              displacement.value += update.delta;
              if (displacement.value.distance > 8) moved.value = true;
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
              holding.value = false;
              onDrag(false);
              if (!moved.value && !details.wasAccepted) onMenu();
            },
            dragAnchorStrategy: pointerDragAnchorStrategy,
            feedback: FractionalTranslation(
              translation: const Offset(-.5, -.5),
              child: Material(
                color: Colors.transparent,
                child: HeroMode(
                  enabled: false,
                  child: SizedBox(width: 108, height: 120, child: child),
                ),
              ),
            ),
            childWhenDragging: Opacity(opacity: .25, child: child),
            child: tile,
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("id", id))
      ..add(DiagnosticsProperty<bool>("enabled", enabled))
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"))
      ..add(
        ObjectFlagProperty<void Function(String, String)>.has("onMove", onMove),
      )
      ..add(ObjectFlagProperty<ValueChanged<bool>>.has("onDrag", onDrag))
      ..add(ObjectFlagProperty<VoidCallback>.has("onMenu", onMenu))
      ..add(ObjectFlagProperty<VoidCallback>.has("onOpen", onOpen));
  }
}

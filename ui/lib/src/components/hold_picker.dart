import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";

/// How a [HoldPicker] row is drawn right now: lit under the thumb or the
/// pointer, and what to call for a tap and for hover while the list stays
/// open (both null while a held finger is choosing).
typedef HoldPickerRow = ({
  bool lit,
  VoidCallback? onTap,
  ValueChanged<bool>? onHover,
});

/// One choice of a [HoldPicker]: its [HoldPicker.rowHeight] tall row, and
/// what choosing it does.
typedef HoldPickerItem = ({
  Widget Function(HoldPickerRow state) row,
  VoidCallback onPick,
});

/// A label that picks from a short list which grows out of it (hold3, locked
/// 22:14, "YES THAT"): the composer's Send via label and the inbox's view
/// switcher are both this.
///
/// Press, hold and slide picks: the list opens with the label still under the
/// thumb, the row the finger is on lights, and letting go chooses it; letting
/// go off the list changes nothing. A tap opens the same list and leaves it
/// open to tap or click, until a row is picked or a tap lands outside.
///
/// The list opens upward when [above] (a label at the bottom of the screen)
/// and downward otherwise. With fewer than two [items] there is nothing to
/// pick and the label does nothing.
class HoldPicker extends HookWidget {
  const new({
    required this.items,
    required this.label,
    required this.child,
    this.tooltip,
    this.above = false,
    this.onSwipeStart,
    this.onSwipeUpdate,
    this.onSwipeEnd,
    this.onSwipeCancel,
    super.key,
  });

  /// What to pick from, in order outward from the label.
  final List<HoldPickerItem> items;

  /// The label as the open list shows it, in the place of [child].
  final Widget label;

  /// The label itself.
  final Widget child;
  final String? tooltip;
  final bool above;

  /// A sideways drag on the label, for a label that also swipes.
  final VoidCallback? onSwipeStart;
  final ValueChanged<double>? onSwipeUpdate;
  final ValueChanged<double>? onSwipeEnd;
  final VoidCallback? onSwipeCancel;

  static const rowHeight = 52.0;
  static const width = 230.0;

  /// The room the list keeps for the label, and so the label's own height.
  static const labelHeight = 28.0;

  @override
  Widget build(BuildContext c) {
    final OverlayPortalController portal = useMemoized(
      OverlayPortalController.new,
    );
    final LayerLink link = useMemoized(LayerLink.new);
    final ValueNotifier<int?> hover = useState<int?>(null);
    // Opened by a tap: stays until a row is picked or a tap outside.
    final ValueNotifier<bool> sticky = useState(false);
    // The list must not move under a held finger when its items change.
    final ObjectRef<List<HoldPickerItem>?> frozen =
        useRef<List<HoldPickerItem>?>(null);
    void close() {
      frozen.value = null;
      portal.hide();
      hover.value = null;
      sticky.value = false;
    }

    final ColorScheme s = Theme.of(c).colorScheme;
    final List<HoldPickerItem> stack = frozen.value ?? items;
    final bool usable = items.length > 1;
    final Duration motion = c.motion;
    Widget at(int i) => stack[i].row((
      lit: hover.value == i,
      onTap: sticky.value
          ? () {
              final HoldPickerItem item = stack[i];
              close();
              item.onPick();
            }
          : null,
      onHover: sticky.value ? (on) => hover.value = on ? i : null : null,
    ));
    // The label stays visible beside the list, where it was.
    final slot = SizedBox(
      height: labelHeight,
      child: Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Align(alignment: Alignment.centerLeft, child: label),
      ),
    );
    final Alignment corner = above ? Alignment.bottomLeft : Alignment.topLeft;
    final List<Widget> rows = [for (var i = 0; i < stack.length; i++) at(i)];
    final anchored = CompositedTransformTarget(
      link: link,
      child: OverlayPortal(
        controller: portal,
        overlayChildBuilder: (_) => Stack(
          children: [
            if (sticky.value)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: close,
                ),
              ),
            CompositedTransformFollower(
              link: link,
              targetAnchor: corner,
              followerAnchor: corner,
              offset: Offset(-12, above ? 4 : -4),
              child: Align(
                alignment: corner,
                // The list and its shadow come in as one, out of the label.
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: motion,
                  curve: swift,
                  builder: (_, t, list) => Opacity(
                    opacity: t,
                    child: Transform.scale(
                      scale: .96 + .04 * t,
                      alignment: corner,
                      child: list,
                    ),
                  ),
                  child: Material(
                    color: s.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(20),
                    elevation: 3,
                    shadowColor: Colors.black,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: SizedBox(
                        width: width,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: above
                              ? [...rows.reversed, slot]
                              : [slot, ...rows],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        child: MouseRegion(
          cursor: usable ? SystemMouseCursors.click : MouseCursor.defer,
          // A finger slides or holds to pick; a mouse clicks for the list,
          // so a stray drag never changes anything.
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            supportedDevices: const {
              PointerDeviceKind.touch,
              PointerDeviceKind.stylus,
              PointerDeviceKind.invertedStylus,
            },
            onHorizontalDragStart: onSwipeStart == null
                ? null
                : (_) => onSwipeStart!(),
            onHorizontalDragUpdate: onSwipeUpdate == null
                ? null
                : (d) => onSwipeUpdate!(d.delta.dx),
            onHorizontalDragEnd: onSwipeEnd == null
                ? null
                : (d) => onSwipeEnd!(d.primaryVelocity ?? 0),
            onHorizontalDragCancel: onSwipeCancel,
            onLongPressStart: (_) {
              if (!usable) return;
              frozen.value = stack;
              sticky.value = false;
              hover.value = null;
              portal.show();
              unawaited(HapticFeedback.selectionClick());
            },
            onLongPressMoveUpdate: (d) {
              if (!portal.isShowing) return;
              // The label keeps its place in the list, so the rows start
              // past it.
              final double dy = d.localOffsetFromOrigin.dy;
              final double along = (above ? -dy : dy) - labelHeight / 2;
              final int i = (along / rowHeight).floor();
              final int? next =
                  d.localOffsetFromOrigin.dx.abs() > width ||
                      i < 0 ||
                      i >= stack.length
                  ? null
                  : i;
              if (next != hover.value) {
                hover.value = next;
                if (next != null) {
                  unawaited(HapticFeedback.selectionClick());
                }
              }
            },
            onLongPressCancel: close,
            onLongPressEnd: (_) {
              if (!portal.isShowing) return;
              final int? chosen = hover.value;
              final HoldPickerItem? item = chosen == null
                  ? null
                  : stack[chosen];
              close();
              item?.onPick();
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: usable
                  ? () {
                      frozen.value = stack;
                      sticky.value = true;
                      hover.value = null;
                      portal.show();
                    }
                  : null,
              child: child,
            ),
          ),
        ),
      ),
    );
    if (tooltip case final message?) {
      return Tooltip(message: message, child: anchored);
    }
    return anchored;
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IntProperty("items", items.length))
      ..add(StringProperty("tooltip", tooltip))
      ..add(FlagProperty("above", value: above, ifTrue: "above"))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onSwipeStart", onSwipeStart))
      ..add(
        ObjectFlagProperty<ValueChanged<double>?>.has(
          "onSwipeUpdate",
          onSwipeUpdate,
        ),
      )
      ..add(
        ObjectFlagProperty<ValueChanged<double>?>.has("onSwipeEnd", onSwipeEnd),
      )
      ..add(
        ObjectFlagProperty<VoidCallback?>.has("onSwipeCancel", onSwipeCancel),
      );
  }
}

/// One row of a [HoldPicker]'s list (hold3): what leads it, its name, an
/// optional second line, and a tick on the current choice. Lit under the
/// thumb or pointer.
class HoldPickerTile extends StatelessWidget {
  const new({
    required this.leading,
    required this.title,
    required this.current,
    required this.state,
    this.detail,
    this.trailing,
    super.key,
  });
  final Widget leading;
  final String title;

  /// A quieter second line, such as when the last message was.
  final Widget? detail;

  /// Shown before the tick, such as a count.
  final Widget? trailing;
  final bool current;
  final HoldPickerRow state;

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    final bool lit = state.lit;
    return Semantics(
      button: true,
      selected: current,
      child: Material(
        color: lit ? s.secondaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: state.onTap,
          onHover: state.onHover,
          child: SizedBox(
            height: HoldPicker.rowHeight,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                spacing: 12,
                children: [
                  leading,
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: type(
                            15,
                            lit ? FontWeight.w600 : FontWeight.w500,
                            lit ? s.onSecondaryContainer : s.onSurface,
                          ),
                        ),
                        ?detail,
                      ],
                    ),
                  ),
                  ?trailing,
                  if (current)
                    Icon(Symbols.check_rounded, size: 18, color: s.primary),
                ],
              ),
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
      ..add(StringProperty("title", title))
      ..add(FlagProperty("current", value: current, ifTrue: "current"))
      ..add(DiagnosticsProperty<HoldPickerRow>("state", state));
  }
}

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        DoubleProperty,
        EnumProperty,
        ObjectFlagProperty;
import "package:flutter/gestures.dart"
    show DragStartBehavior, PointerDeviceKind;
import "package:flutter/semantics.dart" show CustomSemanticsAction;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../settings/presentation/chat_preferences.dart";

/// Physical directions are independent of the language's writing direction.
/// A horizontal recognizer yields to the vertical inbox scroll gesture.
/// Only touch swipes; Alt+arrow keys and accessibility actions run the same
/// choices.
class SwipeRow extends HookWidget {
  const new({
    required this.child,
    required this.left,
    required this.right,
    required this.run,
    this.backdrop,
    this.archived = false,
    this.radius = 16,
    super.key,
  });
  final Widget child;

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
    String label(SwipeChoice a) =>
        archived && a == SwipeChoice.archive ? "Unarchive" : a.label;

    final ValueNotifier<double> offset = useState<double>(0);
    final ValueNotifier<bool> dragging = useState(false);
    final double amount = offset.value;
    final bool enabled = left != SwipeChoice.none || right != SwipeChoice.none;
    void trigger(SwipeChoice action) {
      offset.value = 0;
      if (action != SwipeChoice.none) run(action);
    }

    void finish() {
      dragging.value = false;
      final double delta = offset.value;
      final SwipeChoice selected = delta < 0 ? left : right;
      if (delta.abs() < 48) {
        offset.value = 0;
      } else if (selected == SwipeChoice.setup) {
        offset.value = delta.sign * 72;
      } else {
        trigger(selected);
      }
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
                trigger(left),
          if (right != SwipeChoice.none)
            CustomSemanticsAction(label: "Swipe right · ${label(right)}"): () =>
                trigger(right),
        },
        child: GestureDetector(
          // A finger's swipe. A mouse or trackpad uses the row's hover
          // actions and menu instead.
          supportedDevices: const {
            PointerDeviceKind.touch,
            PointerDeviceKind.stylus,
            PointerDeviceKind.invertedStylus,
          },
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragStart: enabled ? (_) => dragging.value = true : null,
          onHorizontalDragCancel: enabled
              ? () {
                  dragging.value = false;
                  offset.value = 0;
                }
              : null,
          onHorizontalDragUpdate: enabled
              ? (d) {
                  offset.value = (offset.value + d.delta.dx).clamp(
                    left == SwipeChoice.none ? 0.0 : -80.0,
                    right == SwipeChoice.none ? 0.0 : 80.0,
                  );
                }
              : null,
          onHorizontalDragEnd: enabled ? (_) => finish() : null,
          // The revealed action and the row are one rounded shape (#425):
          // the strip fills the gap the row leaves, square where they meet,
          // and both ride the same value so they move as one (#390).
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: TweenAnimationBuilder<double>(
              duration: dragging.value || MediaQuery.disableAnimationsOf(c)
                  ? Duration.zero
                  : c.motion,
              curve: Curves.easeOutCubic,
              tween: Tween(end: amount),
              child: child,
              builder: (context, x, content) {
                final SwipeChoice shown = x < 0 ? left : right;
                final double open = x.abs();
                final double ready = (open / 48).clamp(0.0, 1.0);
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
                            color: cs.secondaryContainer.withValues(
                              alpha: ready,
                            ),
                            child: OverflowBox(
                              minWidth: 48,
                              maxWidth: 48,
                              child: Opacity(
                                opacity: ready,
                                child: Transform.scale(
                                  scale: .6 + .4 * ready,
                                  child: IconButton(
                                    tooltip: shown == SwipeChoice.setup
                                        ? "Set up swipe actions"
                                        : label(shown),
                                    color: cs.onSecondaryContainer,
                                    onPressed: () => trigger(shown),
                                    icon: Icon(
                                      archived && shown == SwipeChoice.archive
                                          ? Symbols.unarchive_rounded
                                          : shown.icon,
                                    ),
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
      ..add(ObjectFlagProperty<ValueChanged<SwipeChoice>>.has("run", run));
  }
}

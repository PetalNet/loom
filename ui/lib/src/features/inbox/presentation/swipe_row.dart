import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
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
    this.archived = false,
    super.key,
  });
  final Widget child;
  final SwipeChoice left;
  final SwipeChoice right;
  final ValueChanged<SwipeChoice> run;

  /// The row's chat is archived, so the Archive swipe takes it back out.
  final bool archived;

  @override
  Widget build(BuildContext c) {
    String label(SwipeChoice a) =>
        archived && a == SwipeChoice.archive ? "Unarchive" : a.label;

    final offset = useState<double>(0);
    final dragging = useState(false);
    final amount = offset.value;
    final choice = amount < 0 ? left : right;
    final enabled = left != SwipeChoice.none || right != SwipeChoice.none;
    void trigger(SwipeChoice action) {
      offset.value = 0;
      if (action != SwipeChoice.none) run(action);
    }

    void finish() {
      dragging.value = false;
      final delta = offset.value;
      final selected = delta < 0 ? left : right;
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
          child: ClipRect(
            child: Stack(
              children: [
                if (amount != 0 && choice != SwipeChoice.none)
                  Positioned.fill(
                    child: Align(
                      alignment: amount < 0
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: SizedBox(
                        width: amount.abs().clamp(0.0, 72.0),
                        child: Center(
                          child: IconButton.filledTonal(
                            tooltip: choice == SwipeChoice.setup
                                ? "Set up swipe actions"
                                : label(choice),
                            onPressed: () => trigger(choice),
                            icon: Icon(
                              archived && choice == SwipeChoice.archive
                                  ? Symbols.unarchive_rounded
                                  : choice.icon,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                TweenAnimationBuilder<double>(
                  duration: dragging.value || MediaQuery.disableAnimationsOf(c)
                      ? Duration.zero
                      : c.motion,
                  tween: Tween(end: amount),
                  builder: (context, x, content) =>
                      Transform.translate(offset: Offset(x, 0), child: content),
                  child: child,
                ),
              ],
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
      ..add(ObjectFlagProperty<ValueChanged<SwipeChoice>>.has("run", run));
  }
}

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        IntProperty,
        IterableProperty,
        ObjectFlagProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../app/loom_theme.dart";
import "../app/theme.dart";

/// One thing the selection bar does to what is ticked.
typedef SelectionAction = ({String tip, IconData icon, VoidCallback onPressed});

/// A bottom bar's two faces (#423). While something is ticked the selection
/// bar stands where [child] was, in 52 dp, and the two trade places in one
/// fade, so neither pops in. The selection bar is built only while some of it
/// shows.
class SelectionSwap extends HookWidget {
  const new({
    required this.count,
    required this.actions,
    required this.onClear,
    required this.child,
    this.margin = EdgeInsets.zero,
    super.key,
  });
  final int count;
  final List<SelectionAction> actions;
  final VoidCallback onClear;

  /// What is shown while nothing is ticked.
  final Widget child;

  /// Where the bar sits from the bottom and sides of [child]. Where [child]
  /// is lower than the bar needs, the two take the bar's room as it comes.
  final EdgeInsets margin;

  static const height = 52.0;

  @override
  Widget build(BuildContext c) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    // The bar keeps its last count and actions while it fades away.
    final ObjectRef<({List<SelectionAction> actions, int count})> last = useRef(
      (count: count, actions: actions),
    );
    if (count > 0) last.value = (count: count, actions: actions);
    final (count: int n, actions: List<SelectionAction> acts) = last.value;
    final bool on = count > 0;
    final AnimationController fade = useAnimationController(
      initialValue: on ? 1 : 0,
    );
    final Duration motion = c.motion;
    useEffect(() {
      fade.animateTo(on ? 1 : 0, duration: motion);
      return null;
    }, [on, motion]);
    final double shown = Curves.easeOutCubic.transform(useAnimation(fade));
    Widget face(double opacity, Widget bar, {required bool live}) =>
        IgnorePointer(
          ignoring: !live,
          child: ExcludeSemantics(
            excluding: !live,
            child: ExcludeFocus(
              excluding: !live,
              child: Opacity(opacity: opacity, child: bar),
            ),
          ),
        );
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (height + margin.vertical) * shown,
          ),
          child: face(1 - shown, child, live: !on),
        ),
        if (shown > 0)
          Positioned(
            left: margin.left,
            right: margin.right,
            bottom: margin.bottom,
            height: height,
            child: face(
              shown,
              live: on,
              DecoratedBox(
                key: const ValueKey("selection bar"),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(26),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x99000000),
                      blurRadius: 8,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: Material(
                  color:
                      LoomChatStyle.of(c).barSurface ?? cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(26),
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: "Clear selection",
                          onPressed: onClear,
                          iconSize: 22,
                          visualDensity: VisualDensity.compact,
                          color: cs.onSurfaceVariant,
                          icon: const Icon(Symbols.close_rounded),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              "$n selected",
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: type(
                                14,
                                FontWeight.w600,
                                cs.onSurface,
                              ).merge(figures),
                            ),
                          ),
                        ),
                        for (final a in acts)
                          IconButton(
                            tooltip: a.tip,
                            onPressed: a.onPressed,
                            iconSize: 22,
                            visualDensity: VisualDensity.compact,
                            color: cs.onSurfaceVariant,
                            icon: Icon(a.icon),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IntProperty("count", count))
      ..add(IterableProperty<SelectionAction>("actions", actions))
      ..add(ObjectFlagProperty<VoidCallback>.has("onClear", onClear))
      ..add(DiagnosticsProperty<EdgeInsets>("margin", margin));
  }
}

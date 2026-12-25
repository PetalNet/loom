import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";

/// A strip that scrolls sideways. A mouse has no sideways drag and often no
/// sideways wheel, so while it is over the strip an arrow shows at each end
/// that has more past it.
class SideScroll extends HookWidget {
  const new({required this.padding, required this.child, super.key});
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext c) {
    final ScrollController scroll = useScrollController();
    final ValueNotifier<bool> hover = useState(false);
    final strip = SingleChildScrollView(
      controller: scroll,
      scrollDirection: Axis.horizontal,
      padding: padding,
      child: child,
    );
    if (!c.canHover) return strip;
    final ColorScheme cs = Theme.of(c).colorScheme;
    Widget arrow({required bool forward}) => ListenableBuilder(
      listenable: scroll,
      builder: (c, _) {
        final bool more =
            hover.value &&
            scroll.hasClients &&
            (forward
                ? scroll.position.extentAfter > 1
                : scroll.position.extentBefore > 1);
        return IgnorePointer(
          ignoring: !more,
          child: AnimatedOpacity(
            opacity: more ? 1 : 0,
            duration: c.motion,
            // Tab already walks the strip and scrolls it.
            child: ExcludeFocus(
              child: ExcludeSemantics(
                child: IconButton(
                  tooltip: forward ? "Later" : "Earlier",
                  style: IconButton.styleFrom(
                    backgroundColor: cs.surfaceContainerHighest,
                    foregroundColor: cs.onSurface,
                    visualDensity: VisualDensity.compact,
                    shadowColor: Colors.black,
                    elevation: 3,
                  ),
                  iconSize: 20,
                  onPressed: () {
                    final ScrollPosition at = scroll.position;
                    final double step = at.viewportDimension * .8;
                    final double to = (at.pixels + (forward ? step : -step))
                        .clamp(at.minScrollExtent, at.maxScrollExtent);
                    if (c.motion == Duration.zero) return at.jumpTo(to);
                    at.animateTo(
                      to,
                      duration: c.springMotion,
                      curve: Curves.easeOutCubic,
                    );
                  },
                  icon: Icon(
                    forward
                        ? Symbols.chevron_right_rounded
                        : Symbols.chevron_left_rounded,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    return MouseRegion(
      onEnter: (_) => hover.value = true,
      onExit: (_) => hover.value = false,
      child: Stack(
        children: [
          strip,
          for (final forward in [false, true])
            PositionedDirectional(
              top: padding.top,
              bottom: padding.bottom,
              start: forward ? null : 8,
              end: forward ? 8 : null,
              child: Center(child: arrow(forward: forward)),
            ),
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<EdgeInsets>("padding", padding));
  }
}

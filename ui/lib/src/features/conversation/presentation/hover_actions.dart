import "dart:async";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";

/// Desktop: hovering a bubble shows React, Reply and More beside it, since
/// a mouse has no long-press. Touch never hovers, so phones are unchanged.
class HoverActions extends HookWidget {
  const new({
    super.key,
    required this.own,
    required this.time,
    required this.onReact,
    required this.onReply,
    required this.onMore,
    required this.child,
    this.onLeave,
  });
  final bool own;

  /// The mouse left the row.
  final VoidCallback? onLeave;

  /// The message's clock time, shown past the actions: a mouse has no
  /// sideways swipe to bring the times in (#400).
  final String time;

  /// Gets the React button's global rect, for the picker to open beside.
  /// Null where the network takes no reactions (#35).
  final ValueChanged<Rect>? onReact;

  /// Null where the network carries no replies (#402).
  final VoidCallback? onReply;

  /// Gets the More button's global rect, for the menu to open beside.
  final ValueChanged<Rect> onMore;
  final Widget child;

  /// How long the mouse rests on a row before its actions show, so sweeping
  /// across the chat doesn't flash them on every row it crosses.
  static const _rest = Duration(milliseconds: 100);

  @override
  Widget build(BuildContext c) {
    final ValueNotifier<bool> hover = useState(false);
    final ObjectRef<Timer?> resting = useRef(null);
    useEffect(
      () =>
          () => resting.value?.cancel(),
      const [],
    );
    final ColorScheme cs = Theme.of(c).colorScheme;
    // On a phone the bar never shows, and the room it keeps would narrow
    // every bubble (Parker 12-08).
    if (!c.canHover) return child;
    Widget action(IconData icon, String tip, ValueChanged<Rect> onTap) =>
        Builder(
          builder: (b) => IconButton(
            tooltip: tip,
            onPressed: () {
              final box = b.findRenderObject()! as RenderBox;
              onTap(box.localToGlobal(Offset.zero) & box.size);
            },
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            style: IconButton.styleFrom(foregroundColor: cs.onSurfaceVariant),
            icon: Icon(icon),
          ),
        );
    final stamp = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Text(
        time,
        maxLines: 1,
        softWrap: false,
        style: type(12, FontWeight.w500, c.muted).merge(figures),
      ),
    );
    final bar = AnimatedOpacity(
      opacity: hover.value ? 1 : 0,
      duration: c.motion,
      child: IgnorePointer(
        ignoring: !hover.value,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (own) stamp,
            if (onReact case final react?)
              action(Symbols.add_reaction_rounded, "React", react),
            if (onReply case final reply?)
              action(Symbols.reply_rounded, "Reply", (_) => reply()),
            action(Symbols.more_vert_rounded, "More", onMore),
            if (!own) stamp,
          ],
        ),
      ),
    );
    return MouseRegion(
      onEnter: (_) => resting.value = Timer(_rest, () => hover.value = true),
      onExit: (_) {
        resting.value?.cancel();
        hover.value = false;
        onLeave?.call();
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (own) bar,
          Flexible(
            child: MouseRegion(cursor: SystemMouseCursors.click, child: child),
          ),
          if (!own) bar,
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<bool>("own", own))
      ..add(StringProperty("time", time))
      ..add(ObjectFlagProperty<ValueChanged<Rect>?>.has("onReact", onReact))
      ..add(ObjectFlagProperty<VoidCallback>.has("onReply", onReply))
      ..add(ObjectFlagProperty<ValueChanged<Rect>>.has("onMore", onMore))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onLeave", onLeave));
  }
}

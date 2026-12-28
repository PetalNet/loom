import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";

/// Desktop: hovering a bubble, or tabbing to it, shows quick reactions, React,
/// Reply and More in a pill above its top corner, gchat-style, since a mouse has no
/// long-press. Touch never hovers, so phones are unchanged. [narrow] only
/// tightens the pill's inset from the edge.
class HoverActions extends HookWidget {
  const new({
    super.key,
    required this.own,
    required this.time,
    required this.onReact,
    required this.onReply,
    required this.onMore,
    required this.child,
    required this.narrow,
    this.off = false,
    this.onThread,
    this.onLeave,
    this.quick = const [],
    this.onQuick,
  });
  final bool own;
  final bool narrow;

  /// No actions at all, as while messages are being ticked. The pill is in the
  /// overlay, out of reach of what stops the row from acting.
  final bool off;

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

  /// Opens the message's thread. Null where there can be none (#236).
  final VoidCallback? onThread;

  /// Reactions one click away, ahead of the buttons.
  final List<String> quick;
  final ValueChanged<String>? onQuick;

  /// Gets the More button's global rect, for the menu to open beside.
  final ValueChanged<Rect> onMore;
  final Widget child;

  /// How long the mouse rests on a row before its actions show, so sweeping
  /// across the chat doesn't flash them on every row it crosses.
  static const _rest = Duration(milliseconds: 100);

  @override
  Widget build(BuildContext c) {
    final OverlayPortalController portal = useMemoized(
      () => OverlayPortalController()..show(),
    );
    final ObjectRef<bool> leaving = useRef(false);
    final ValueNotifier<bool> hover = useState(false);
    final ObjectRef<Timer?> resting = useRef(null);
    useEffect(
      () =>
          () => resting.value?.cancel(),
      const [],
    );
    final ValueNotifier<bool> focused = useState(false);
    useEffect(() {
      if (!off) return null;
      // A removed pill reports no exit, so what showed it is forgotten here.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!c.mounted) return;
        resting.value?.cancel();
        hover.value = false;
        focused.value = false;
      });
      return null;
    }, [off]);
    final bool shown = !off && (hover.value || focused.value);
    final ColorScheme cs = Theme.of(c).colorScheme;
    // On a phone the bar never shows, and room for it would narrow every
    // bubble (Parker 12-08).
    if (!c.canHover) return child;
    Widget action(IconData icon, String tip, ValueChanged<Rect> onTap) =>
        Builder(
          builder: (b) => IconButton(
            tooltip: tip,
            onPressed: () {
              final box = b.findRenderObject()! as RenderBox;
              onTap(box.localToGlobal(Offset.zero) & box.size);
            },
            iconSize: 20,
            visualDensity: VisualDensity.compact,
            style: IconButton.styleFrom(foregroundColor: cs.onSurfaceVariant),
            icon: Icon(icon, weight: 600),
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
    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (own) stamp,
        if (onQuick case final put?)
          for (final emoji in quick)
            IconButton(
              tooltip: "React $emoji",
              onPressed: () => put(emoji),
              visualDensity: VisualDensity.compact,
              icon: Text(
                emoji,
                style: const TextStyle(
                  fontFamily: emojiFamily,
                  fontSize: 18,
                  height: 1,
                ),
              ),
            ),
        if (onReact case final react?)
          action(Symbols.add_reaction_rounded, "React", react),
        if (onReply case final reply?)
          action(Symbols.reply_rounded, "Reply", (_) => reply()),
        if (onThread case final open?)
          action(Symbols.forum_rounded, "Reply in thread", (_) => open()),
        action(Symbols.more_vert_rounded, "More", onMore),
        if (!own) stamp,
      ],
    );
    final bar = AnimatedOpacity(
      opacity: shown ? 1 : 0,
      duration: c.motion,
      child: IgnorePointer(
        ignoring: !shown,
        child: Material(
          color: cs.surfaceContainerHighest,
          shape: const StadiumBorder(),
          elevation: 2,
          child: buttons,
        ),
      ),
    );
    // Tab reaches the buttons too, so they show while one has the focus.
    final reachable = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (on) {
        focused.value = on;
        // Tab also reaches rows built past the screen's edge.
        if (!on) return;
        for (final ScrollPositionAlignmentPolicy edge in const [
          ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ]) {
          Scrollable.ensureVisible(c, alignmentPolicy: edge);
        }
      },
      child: bar,
    );
    // The row and its bar are two regions. A move from one to the other
    // leaves and enters in the same frame, so leaving waits for that.
    void enter() {
      leaving.value = false;
      if (!hover.value && !(resting.value?.isActive ?? false)) {
        resting.value = Timer(_rest, () => hover.value = true);
      }
    }

    void exit() {
      leaving.value = true;
      scheduleMicrotask(() {
        if (!leaving.value || !c.mounted) return;
        leaving.value = false;
        resting.value?.cancel();
        hover.value = false;
        onLeave?.call();
      });
    }

    final bubble = MouseRegion(cursor: SystemMouseCursors.click, child: child);
    final ltr = Directionality.of(c) == TextDirection.ltr;
    // The bar sticks out of its row, where a row takes no clicks, so it is
    // drawn and hit in the overlay.
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: portal,
      overlayChildBuilder: (_, info) => off
          ? const SizedBox.shrink()
          : CustomSingleChildLayout(
              delegate: _OnCorner(
                bubble: MatrixUtils.transformRect(
                  info.childPaintTransform,
                  Offset.zero & info.childSize,
                ),
                right: own == ltr,
                inset: narrow ? 4 : 8,
              ),
              // Hidden, it must not take clicks from the message under it.
              child: IgnorePointer(
                ignoring: !shown,
                child: MouseRegion(
                  onEnter: (_) => enter(),
                  onExit: (_) => exit(),
                  child: reachable,
                ),
              ),
            ),
      child: MouseRegion(
        onEnter: (_) => enter(),
        onExit: (_) => exit(),
        child: bubble,
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<bool>("own", own))
      ..add(DiagnosticsProperty<bool>("narrow", narrow))
      ..add(DiagnosticsProperty<bool>("off", off))
      ..add(StringProperty("time", time))
      ..add(IterableProperty<String>("quick", quick))
      ..add(ObjectFlagProperty<ValueChanged<String>?>.has("onQuick", onQuick))
      ..add(ObjectFlagProperty<ValueChanged<Rect>?>.has("onReact", onReact))
      ..add(ObjectFlagProperty<VoidCallback>.has("onReply", onReply))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onThread", onThread))
      ..add(ObjectFlagProperty<ValueChanged<Rect>>.has("onMore", onMore))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onLeave", onLeave));
  }
}

/// The bar above the bubble, over its top edge by [_OnCorner.overlap] so the
/// mouse gets from one to the other without leaving either, ending [inset]
/// short of the bubble's far corner. Someone else's short message has no room
/// for that before the pane's edge, so there the bar starts where the bubble
/// does.
class _OnCorner extends SingleChildLayoutDelegate {
  const new({required this.bubble, required this.right, required this.inset});
  final Rect bubble;

  /// Whether the bubble sits against the right of the pane.
  final bool right;
  final double inset;

  /// How much of the bar lies over the bubble: less than the space above its
  /// first line, so the message it acts on can still be read.
  static const overlap = 6.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) => Offset(
    right
        ? bubble.right - inset - child.width
        : math.max(bubble.right - inset - child.width, bubble.left),
    // Held at the list's top while any of the bubble still shows.
    bubble.bottom > 0
        ? math.max(bubble.top - child.height + overlap, 0)
        : bubble.top - child.height + overlap,
  );

  @override
  bool shouldRelayout(_OnCorner old) =>
      bubble != old.bubble || right != old.right || inset != old.inset;
}

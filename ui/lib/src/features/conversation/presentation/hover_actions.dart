import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter/rendering.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";

/// Desktop: hovering a bubble, or tabbing to it, shows React, Reply and More beside it, since
/// a mouse has no long-press. Touch never hovers, so phones are unchanged.
///
/// Where the pane is too [narrow] to keep room for them they float, over the
/// bubble if it leaves no space beside it.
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
    this.onThread,
    this.onLeave,
  });
  final bool own;
  final bool narrow;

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
    final ValueNotifier<bool> focused = useState(false);
    final bool shown = hover.value || focused.value;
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
    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (own) stamp,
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
        child: narrow
            ? Material(
                color: cs.surfaceContainerHighest,
                shape: const StadiumBorder(),
                child: buttons,
              )
            : buttons,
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
    final bubble = MouseRegion(cursor: SystemMouseCursors.click, child: child);
    return MouseRegion(
      onEnter: (_) => resting.value = Timer(_rest, () => hover.value = true),
      onExit: (_) {
        resting.value?.cancel();
        hover.value = false;
        onLeave?.call();
      },
      child: narrow
          ? _Floating(
              barLeft: own == (Directionality.of(c) == TextDirection.ltr),
              children: [bubble, reachable],
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (own) reachable,
                Flexible(child: bubble),
                if (!own) reachable,
              ],
            ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<bool>("own", own))
      ..add(DiagnosticsProperty<bool>("narrow", narrow))
      ..add(StringProperty("time", time))
      ..add(ObjectFlagProperty<ValueChanged<Rect>?>.has("onReact", onReact))
      ..add(ObjectFlagProperty<VoidCallback>.has("onReply", onReply))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onThread", onThread))
      ..add(ObjectFlagProperty<ValueChanged<Rect>>.has("onMore", onMore))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onLeave", onLeave));
  }
}

/// A bubble, then its bar: beside it while both fit, else the bar covers as
/// much of the bubble's far end as it must. The bubble's width is its own
/// either way.
class _Floating extends MultiChildRenderObjectWidget {
  const new({required this.barLeft, required super.children});
  final bool barLeft;

  @override
  RenderObject createRenderObject(BuildContext c) => _RenderFloating(barLeft);

  @override
  void updateRenderObject(BuildContext c, _RenderFloating box) =>
      box.barLeft = barLeft;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<bool>("barLeft", barLeft));
  }
}

class _FloatingData extends ContainerBoxParentData<RenderBox>;

class _RenderFloating extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _FloatingData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _FloatingData> {
  new(this._barLeft);

  bool _barLeft;
  bool get barLeft => _barLeft;
  set barLeft(bool value) {
    if (_barLeft == value) return;
    _barLeft = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FloatingData) child.parentData = _FloatingData();
  }

  Size _fit(BoxConstraints constraints, Size bubble, Size bar) =>
      constraints.constrain(
        Size(bubble.width + bar.width, math.max(bubble.height, bar.height)),
      );

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final BoxConstraints loose = constraints.loosen();
    return _fit(
      constraints,
      firstChild!.getDryLayout(loose),
      lastChild!.getDryLayout(loose),
    );
  }

  @override
  void performLayout() {
    final BoxConstraints loose = constraints.loosen();
    final RenderBox bubble = firstChild!..layout(loose, parentUsesSize: true);
    final RenderBox bar = lastChild!..layout(loose, parentUsesSize: true);
    size = _fit(constraints, bubble.size, bar.size);
    final double bubbleRoom = size.width - bubble.size.width;
    final double barRoom = size.width - bar.size.width;
    (bubble.parentData! as _FloatingData).offset = Offset(
      _barLeft ? bubbleRoom : 0,
      (size.height - bubble.size.height) / 2,
    );
    (bar.parentData! as _FloatingData).offset = Offset(
      _barLeft ? 0 : barRoom,
      // In the middle of one line, at the top of more.
      math.min((size.height - bar.size.height) / 2, 4),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<bool>("barLeft", barLeft));
  }
}

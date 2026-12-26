import "dart:async";

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, FlagProperty, ObjectFlagProperty;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";

/// A popup menu item whose hover, focus and pressed highlight has rounded
/// corners. The stock item draws a square highlight, which shows inside the
/// app's rounded, padded menus.
class RoundedMenuItem<T> extends PopupMenuItem<T> {
  const new({
    required super.child,
    super.value,
    super.onTap,
    super.enabled,
    this.first = false,
    this.last = false,
    super.key,
  }) : super(height: 44, padding: const EdgeInsets.symmetric(horizontal: 12));

  /// An action with its icon, in the error colour when [danger].
  new icon(
    IconData icon,
    String label, {
    super.value,
    bool danger = false,
    this.first = false,
    this.last = false,
    super.key,
  }) : super(
         height: 44,
         padding: const EdgeInsets.symmetric(horizontal: 12),
         child: Builder(
           builder: (c) {
             final Color? color = danger ? Theme.of(c).colorScheme.error : null;
             return Row(
               spacing: 8,
               children: [
                 Icon(icon, size: 20, color: color),
                 Flexible(
                   child: Text(
                     label,
                     maxLines: 1,
                     overflow: TextOverflow.ellipsis,
                     style: TextStyle(color: color),
                   ),
                 ),
               ],
             );
           },
         ),
       );

  /// Whether this item starts or ends its menu, whose corners it follows.
  final bool first;
  final bool last;

  @override
  PopupMenuItemState<T, RoundedMenuItem<T>> createState() =>
      _RoundedMenuItemState<T, RoundedMenuItem<T>>();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("first", value: first, ifTrue: "first"))
      ..add(FlagProperty("last", value: last, ifTrue: "last"));
  }
}

/// A menu action that copies: it says "Copied" on its own row, then the menu
/// closes, as the message menu's Copy does (no toasts, #56).
class CopyMenuItem<T> extends RoundedMenuItem<T> {
  new(
    super.icon,
    super.label, {
    required this.copy,
    super.first,
    super.last,
    super.key,
  }) : super.icon();

  final Future<void> Function() copy;

  @override
  PopupMenuItemState<T, CopyMenuItem<T>> createState() =>
      _CopyMenuItemState<T>();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(ObjectFlagProperty<Object>.has("copy", copy));
  }
}

/// The line between two groups of [RoundedMenuItem]s, inset to their icons.
const roundedMenuDivider = PopupMenuDivider(
  height: 9,
  indent: 12,
  endIndent: 12,
);

class _RoundedMenuItemState<T, W extends RoundedMenuItem<T>>
    extends PopupMenuItemState<T, W> {
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    // The item's ink is drawn on the nearest Material, so this one clips it.
    child: Material(
      type: MaterialType.transparency,
      borderRadius: menuItemRadius(first: widget.first, last: widget.last),
      clipBehavior: Clip.antiAlias,
      child: super.build(context),
    ),
  );
}

class _CopyMenuItemState<T> extends _RoundedMenuItemState<T, CopyMenuItem<T>> {
  bool _copied = false;

  @override
  void handleTap() {
    if (!_copied) unawaited(_copy());
  }

  Future<void> _copy() async {
    await widget.copy();
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    // It may have been closed by hand by now.
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.pop(context);
    }
  }

  @override
  Widget buildChild() {
    final Color done = Theme.of(context).colorScheme.primary;
    // The first label keeps its room, so that the menu keeps its width.
    return TweenAnimationBuilder<double>(
      tween: Tween(end: _copied ? 1 : 0),
      duration: context.motion,
      curve: swift,
      child: super.buildChild(),
      builder: (_, t, label) => Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [
          Opacity(opacity: 1 - t, child: label),
          if (_copied)
            Opacity(
              opacity: t,
              child: Semantics(
                liveRegion: true,
                child: Row(
                  spacing: 8,
                  children: [
                    Icon(Symbols.check_rounded, size: 20, color: done),
                    Flexible(
                      child: Text("Copied", style: TextStyle(color: done)),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

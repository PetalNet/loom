import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, FlagProperty;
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
  }) : super(
         height: 44,
         padding: const EdgeInsets.symmetric(horizontal: 12),
       );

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
             final color = danger ? Theme.of(c).colorScheme.error : null;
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
      _RoundedMenuItemState<T>();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("first", value: first, ifTrue: "first"))
      ..add(FlagProperty("last", value: last, ifTrue: "last"));
  }
}

/// The line between two groups of [RoundedMenuItem]s, inset to their icons.
const roundedMenuDivider = PopupMenuDivider(
  height: 9,
  indent: 12,
  endIndent: 12,
);

class _RoundedMenuItemState<T>
    extends PopupMenuItemState<T, RoundedMenuItem<T>> {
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

import "package:material_ui/material_ui.dart";

/// A popup menu item whose hover, focus and pressed highlight has rounded
/// corners. The stock item draws a square highlight, which shows inside the
/// app's rounded, padded menus.
class RoundedMenuItem<T> extends PopupMenuItem<T> {
  const new({
    required super.child,
    super.value,
    super.onTap,
    super.enabled,
    super.key,
  });

  /// The menu has a 24 dp corner and 6 dp of padding around its items.
  static const radius = BorderRadius.all(Radius.circular(18));

  @override
  PopupMenuItemState<T, RoundedMenuItem<T>> createState() =>
      _RoundedMenuItemState<T>();
}

class _RoundedMenuItemState<T>
    extends PopupMenuItemState<T, RoundedMenuItem<T>> {
  @override
  Widget build(BuildContext context) => Material(
    // The item's ink is drawn on the nearest Material, so this one clips it.
    type: MaterialType.transparency,
    borderRadius: RoundedMenuItem.radius,
    clipBehavior: Clip.antiAlias,
    child: super.build(context),
  );
}

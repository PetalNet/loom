import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter/gestures.dart" show kSecondaryMouseButton;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";
import "../shared/browser_menu.dart";

/// One action of a chat's or message's menu, which a hold shows over the
/// lifted item and a mouse gets from [showContextMenu].
@immutable
class MenuEntry<T extends Object> {
  const new(this.icon, this.label, this.value, {this.danger = false});
  final IconData icon;
  final String label;

  /// What the menu returns; null shows the action disabled.
  final T? value;
  final bool danger;
}

/// A desktop context menu: a plain menu beside [at], in global coordinates,
/// with no scrim, holding [more] in a submenu. [at] is empty for a
/// right-click, and the button's bounds for a button. It opens instantly, as
/// M3 allows on desktop.
Future<T?> showContextMenu<T extends Object>(
  BuildContext context, {
  required String label,
  required Rect at,
  required List<MenuEntry<T>> entries,
  List<MenuEntry<T>> more = const [],
}) => Navigator.of(context, rootNavigator: true).push(
  _ContextMenuRoute<T>(
    (_) => _ContextMenu<T>(label: label, at: at, entries: entries, more: more),
  ),
);

class _ContextMenuRoute<T> extends PopupRoute<T> {
  new(this.builder);
  final WidgetBuilder builder;

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => false;
  @override
  String? get barrierLabel => null;
  @override
  Duration get transitionDuration => Duration.zero;

  // The menu closes itself on a press outside it. This keeps that press from
  // the page, except that a right-click also opens the menu for what it is on.
  @override
  Widget buildModalBarrier() => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: (p) {
      if (p.buttons != kSecondaryMouseButton) return;
      skipBrowserMenu();
      _rightClickAfterClose(p);
    },
  );

  /// Repeats the right-click [p] on the page, once this menu is off it.
  void _rightClickAfterClose(PointerDownEvent p) {
    final WidgetsBinding binding = WidgetsBinding.instance;
    binding
      ..addPostFrameCallback((_) {
        if (isActive) return;
        // Its own pointer: the real one is still down.
        final int pointer = -1 - p.pointer;
        binding
          ..handlePointerEvent(
            PointerDownEvent(
              viewId: p.viewId,
              pointer: pointer,
              device: p.device,
              kind: p.kind,
              position: p.position,
              buttons: p.buttons,
            ),
          )
          ..handlePointerEvent(
            PointerUpEvent(
              viewId: p.viewId,
              pointer: pointer,
              device: p.device,
              kind: p.kind,
              position: p.position,
            ),
          );
      })
      ..scheduleFrame();
  }

  @override
  Widget buildPage(BuildContext context, _, _) => builder(context);
}

class _ContextMenu<T extends Object> extends StatefulWidget {
  const new({
    required this.label,
    required this.at,
    required this.entries,
    required this.more,
  });
  final String label;
  final Rect at;
  final List<MenuEntry<T>> entries;
  final List<MenuEntry<T>> more;

  @override
  State<_ContextMenu<T>> createState() => _ContextMenuState<T>();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("label", label))
      ..add(DiagnosticsProperty<Rect>("at", at))
      ..add(IterableProperty<MenuEntry<T>>("entries", entries))
      ..add(IterableProperty<MenuEntry<T>>("more", more));
  }
}

class _ContextMenuState<T extends Object> extends State<_ContextMenu<T>> {
  final menu = MenuController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) menu.open();
    });
  }

  /// Leaves with the menu, which can close mid-build when the window resizes.
  void closed() => scheduleMicrotask(() {
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.pop(context);
    }
  });

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    final surface = MenuStyle(
      backgroundColor: WidgetStatePropertyAll(s.surfaceContainerHigh),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      elevation: const WidgetStatePropertyAll(3),
      padding: const WidgetStatePropertyAll(menuPadding),
      shape: const WidgetStatePropertyAll(menuShape),
    );
    ButtonStyle item({
      bool danger = false,
      bool first = false,
      bool last = false,
    }) => MenuItemButton.styleFrom(
      foregroundColor: danger ? s.error : s.onSurface,
      iconColor: danger ? s.error : s.onSurfaceVariant,
      iconSize: 20,
      textStyle: type(14).copyWith(fontFamily: textFamily),
      minimumSize: const Size(200, 44),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      visualDensity: VisualDensity.standard,
      // Pads the 44 dp highlight to a 48 dp row.
      tapTargetSize: MaterialTapTargetSize.padded,
      shape: RoundedRectangleBorder(
        borderRadius: menuItemRadius(first: first, last: last),
      ),
    );
    List<Widget> items(List<MenuEntry<T>> entries, {bool end = true}) => [
      for (final (i, e) in entries.indexed)
        MenuItemButton(
          style: item(
            danger: e.danger,
            first: i == 0,
            last: end && i == entries.length - 1,
          ),
          leadingIcon: Icon(e.icon),
          // Popping the route closes the menu, and returns the choice.
          closeOnActivate: false,
          onPressed: e.value == null ? null : () => Navigator.pop(c, e.value),
          child: Text(e.label),
        ),
    ];
    return Stack(
      children: [
        Positioned.fromRect(
          rect: widget.at,
          child: MenuAnchor(
            controller: menu,
            semanticLabel: widget.label,
            style: surface,
            onClose: closed,
            menuChildren: [
              ...items(widget.entries, end: widget.more.isEmpty),
              if (widget.more.isNotEmpty)
                SubmenuButton(
                  style: item(last: true),
                  menuStyle: surface,
                  leadingIcon: const Icon(Symbols.more_horiz_rounded),
                  menuChildren: items(widget.more),
                  child: const Text("More"),
                ),
            ],
            // Takes the keys, so Escape and the arrows work before the mouse
            // is on an item.
            child: const Focus(autofocus: true, child: SizedBox.expand()),
          ),
        ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<MenuController>("menu", menu));
  }
}

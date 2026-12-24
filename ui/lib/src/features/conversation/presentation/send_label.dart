import "dart:async";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../components/identity.dart";
import "../../session/domain/session.dart";
import "network_swipe.dart";

/// Inline network choice. Press, hold and slide up picks from a list that grows out of the
/// label (hold3, locked 22:14, "YES THAT"), with the current network under
/// the thumb; releasing off the list cancels. A tap opens the same list and
/// leaves it open to click, which is the Send via sheet on desktop and web;
/// a horizontal swipe steps through the chips, on the label always and on
/// the strip beside it while [wide].
class SendLabel extends HookWidget {
  const new({
    super.key,
    required this.swipe,
    required this.locked,
    required this.wide,
    required this.names,
    required this.routes,
    required this.current,
    required this.last,
    required this.onPick,
  });
  final NetworkSwipe swipe;

  /// No switching right now (an edit, an upload): the swipe does nothing.
  final bool locked;

  /// The whole strip swipes, not only the label, while the box is empty.
  final bool wide;
  final Map<String, String> names;
  final List<Endpoint> routes;
  final Endpoint current;

  /// Newest message time per room, for each row's second line.
  final Map<String, DateTime> last;
  final ValueChanged<Endpoint> onPick;

  static const _row = 52.0;
  static const _width = 230.0;

  @override
  Widget build(BuildContext c) {
    final OverlayPortalController portal = useMemoized(
      OverlayPortalController.new,
    );
    final LayerLink link = useMemoized(LayerLink.new);
    final ValueNotifier<int?> hover = useState<int?>(null);
    // Opened by a tap: stays until a row is picked or a tap outside.
    final ValueNotifier<bool> sticky = useState(false);
    // The picker must not move under a held finger on live delivery.
    final ObjectRef<List<Endpoint>?> frozen = useRef<List<Endpoint>?>(null);
    void close() {
      frozen.value = null;
      portal.hide();
      hover.value = null;
      sticky.value = false;
    }

    final ColorScheme s = Theme.of(c).colorScheme;
    // Most recent nearest the thumb: the list reads upward from the label.
    final List<Endpoint> stack = frozen.value ?? routes;
    void select(Endpoint target) {
      final Endpoint? route = routes
          .where((r) => r.roomId == target.roomId)
          .firstOrNull;
      if (route != null && route.roomId != current.roomId) onPick(route);
    }

    Widget labelOf(Endpoint r) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        routeMark(c, r, 16),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            names[r.roomId] ?? routeName(c, r),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: type(13, FontWeight.w600, ink(r.network)),
          ),
        ),
        if (routes.length > 1)
          Icon(Symbols.unfold_more_rounded, size: 16, color: c.muted),
      ],
    );
    final Widget label = labelOf(current);
    final anchored = CompositedTransformTarget(
      link: link,
      child: OverlayPortal(
        controller: portal,
        overlayChildBuilder: (_) => Stack(
          children: [
            if (sticky.value)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: close,
                ),
              ),
            CompositedTransformFollower(
              link: link,
              targetAnchor: Alignment.bottomLeft,
              followerAnchor: Alignment.bottomLeft,
              offset: const Offset(-12, 4),
              child: Align(
                alignment: Alignment.bottomLeft,
                child: Material(
                  color: s.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(20),
                  elevation: 3,
                  shadowColor: Colors.black,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: SizedBox(
                      width: _width,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final (i, r) in stack.indexed.toList().reversed)
                            _SendRow(
                              name: names[r.roomId] ?? routeName(c, r),
                              route: r,
                              last: last[r.roomId],
                              current: r.roomId == current.roomId,
                              lit: hover.value == i,
                              onTap: sticky.value
                                  ? () {
                                      close();
                                      select(r);
                                    }
                                  : null,
                              onHover: sticky.value
                                  ? (on) => hover.value = on ? i : null
                                  : null,
                            ),
                          // The label stays visible under the list.
                          SizedBox(
                            height: 28,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: label,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        child: Tooltip(
          message: "Send via ${names[current.roomId] ?? routeName(c, current)}",
          child: MouseRegion(
            cursor: routes.length < 2
                ? MouseCursor.defer
                : SystemMouseCursors.click,
            // A finger slides or holds to switch; a mouse clicks for the
            // list, so a stray drag never changes where a message goes.
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              supportedDevices: const {
                PointerDeviceKind.touch,
                PointerDeviceKind.stylus,
                PointerDeviceKind.invertedStylus,
              },
              // The label swipes whatever is in the box (#389).
              onHorizontalDragStart: (_) => swipe.start(),
              onHorizontalDragUpdate: (d) => swipe.update(d.delta.dx),
              onHorizontalDragEnd: (d) => swipe.end(d.primaryVelocity ?? 0),
              onHorizontalDragCancel: swipe.cancel,
              onLongPressStart: (_) {
                if (routes.length < 2) return;
                frozen.value = stack;
                sticky.value = false;
                hover.value = null;
                portal.show();
                unawaited(HapticFeedback.selectionClick());
              },
              onLongPressMoveUpdate: (d) {
                if (!portal.isShowing) return;
                // The label row sits under the list, so rows start above it.
                final double up = -d.localOffsetFromOrigin.dy - 14;
                final int i = (up / _row).floor();
                final int? next =
                    d.localOffsetFromOrigin.dx.abs() > _width ||
                        i < 0 ||
                        i >= stack.length
                    ? null
                    : i;
                if (next != hover.value) {
                  hover.value = next;
                  if (next != null) {
                    unawaited(HapticFeedback.selectionClick());
                  }
                }
              },
              onLongPressCancel: close,
              onLongPressEnd: (_) {
                if (!portal.isShowing) return;
                final int? chosen = hover.value;
                close();
                if (chosen != null) select(stack[chosen]);
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: routes.length < 2
                    ? null
                    : () {
                        frozen.value = stack;
                        sticky.value = true;
                        hover.value = null;
                        portal.show();
                      },
                child: NetworkSwipeLabel(
                  swipe: swipe,
                  routes: routes,
                  current: current,
                  onPick: onPick,
                  locked: locked,
                  builder: labelOf,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // The strip is as wide as the bar, so a swipe can start beside the label
    // as well as on it.
    return NetworkSwipeArea(
      swipe: swipe,
      enabled: wide,
      child: SizedBox(
        width: double.infinity,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          heightFactor: 1,
          child: anchored,
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<NetworkSwipe>("swipe", swipe))
      ..add(DiagnosticsProperty<bool>("locked", locked))
      ..add(DiagnosticsProperty<bool>("wide", wide))
      ..add(DiagnosticsProperty<Map<String, String>>("names", names))
      ..add(IterableProperty<Endpoint>("routes", routes))
      ..add(DiagnosticsProperty<Endpoint>("current", current))
      ..add(DiagnosticsProperty<Map<String, DateTime>>("last", last))
      ..add(ObjectFlagProperty<ValueChanged<Endpoint>>.has("onPick", onPick));
  }
}

/// One network in the Send via list (hold3): the mark, the network name and
/// when its last message was, lit under the thumb or pointer.
class _SendRow extends StatelessWidget {
  const new({
    required this.name,
    required this.route,
    required this.last,
    required this.current,
    required this.lit,
    required this.onTap,
    required this.onHover,
  });
  final String name;
  final Endpoint route;
  final DateTime? last;
  final bool current;
  final bool lit;
  final VoidCallback? onTap;
  final ValueChanged<bool>? onHover;

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    return Material(
      color: lit ? s.secondaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onHover: onHover,
        child: SizedBox(
          height: SendLabel._row,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              spacing: 12,
              children: [
                routeMark(c, route, 26),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type(
                          15,
                          lit ? FontWeight.w600 : FontWeight.w500,
                          lit ? s.onSecondaryContainer : s.onSurface,
                        ),
                      ),
                      if (last case final t?)
                        DefaultTextStyle.merge(
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          child: Ago(
                            t,
                            prefix: "Last message ",
                            style: type(12, FontWeight.w400, c.muted),
                          ),
                        ),
                    ],
                  ),
                ),
                if (current)
                  Icon(Symbols.check_rounded, size: 18, color: s.primary),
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
      ..add(StringProperty("name", name))
      ..add(DiagnosticsProperty<Endpoint>("route", route))
      ..add(DiagnosticsProperty<DateTime?>("last", last))
      ..add(DiagnosticsProperty<bool>("current", current))
      ..add(DiagnosticsProperty<bool>("lit", lit))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onTap", onTap))
      ..add(ObjectFlagProperty<ValueChanged<bool>?>.has("onHover", onHover));
  }
}

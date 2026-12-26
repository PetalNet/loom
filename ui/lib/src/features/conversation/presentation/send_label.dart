import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        IterableProperty,
        ObjectFlagProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../components/hold_picker.dart";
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

  /// The whole strip swipes, from edge to edge and not only on the label,
  /// while the box is empty.
  final bool wide;
  final Map<String, String> names;
  final List<Endpoint> routes;
  final Endpoint current;

  /// Newest message time per room, for each row's second line.
  final Map<String, DateTime> last;
  final ValueChanged<Endpoint> onPick;

  @override
  Widget build(BuildContext c) {
    // The open list keeps the rows it opened with, so a pick is checked
    // against the networks the chat has by then.
    final ({Endpoint current, List<Endpoint> routes}) now = (
      routes: routes,
      current: current,
    );
    final ObjectRef<({Endpoint current, List<Endpoint> routes})> live = useRef(
      now,
    )..value = now;
    void select(Endpoint target) {
      final (:List<Endpoint> routes, :Endpoint current) = live.value;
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
    // The one picker the inbox's view switcher also uses. Most recent
    // nearest the thumb: the list reads upward from the label.
    final anchored = HoldPicker(
      items: [
        for (final r in routes)
          (
            onPick: () => select(r),
            row: (state) => HoldPickerTile(
              leading: routeMark(c, r, 26),
              title: names[r.roomId] ?? routeName(c, r),
              current: r.roomId == current.roomId,
              state: state,
              detail: switch (last[r.roomId]) {
                final DateTime t? => DefaultTextStyle.merge(
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  child: Ago(
                    t,
                    prefix: "Last message ",
                    style: type(12, FontWeight.w400, c.muted),
                  ),
                ),
                null => null,
              },
            ),
          ),
      ],
      above: true,
      tooltip: "Send via ${names[current.roomId] ?? routeName(c, current)}",
      label: labelOf(current),
      // The label swipes whatever is in the box (#389).
      onSwipeStart: swipe.start,
      onSwipeUpdate: swipe.update,
      onSwipeEnd: swipe.end,
      onSwipeCancel: swipe.cancel,
      child: NetworkSwipeLabel(
        swipe: swipe,
        routes: routes,
        current: current,
        onPick: onPick,
        locked: locked,
        builder: labelOf,
      ),
    );
    // The strip is as wide as the bar, so a swipe can start beside the label
    // as well as on it.
    return NetworkSwipeArea(
      swipe: swipe,
      enabled: wide,
      padding: const EdgeInsets.symmetric(horizontal: 20),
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

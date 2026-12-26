import "package:flutter/widgets.dart";

import "../../session/domain/session.dart";
import "../domain/photo_stack.dart";
import "message_arrival.dart";
import "photo_stack.dart";

/// What outlives a rebuild of a chat's rows: the keys other parts find them
/// by, and the messages easing in.
class RowAnchors {
  Map<(String, String), GlobalKey> rows = {};

  /// The original's face beside each reply's pill, where its thread
  /// line starts. Pruned with [rows], so rows that left (another room
  /// picked, a message hidden or removed) don't keep their keys.
  final faces = <(String, String), GlobalKey>{};

  /// The thread summary under each message, to tell whether it is on screen.
  final summaries = <(String, String), GlobalKey>{};

  /// Which photo of a stack the pointer means, by the stack's row.
  final aims = <(String, String), StackAim>{};

  /// Messages that came in on this frame, which their rows ease in (#25).
  final arrivals = <(String, String), Arrival>{};

  /// Photos that came in on this frame and join a stack already on screen
  /// (#399), by the stack's row: the stack plays those itself.
  final joins = <(String, String), Arrival>{};

  /// Keys each message row of [list], and drops what belonged to rows no
  /// longer shown.
  void index(Iterable<Event> list) {
    rows = {
      for (final e in list)
        if (e.delivery != Delivery.system)
          (e.roomId, e.id): rows[(e.roomId, e.id)] ?? GlobalKey(),
    };
    final Set<(String, String)> all = {for (final e in list) (e.roomId, e.id)};
    summaries.removeWhere((key, _) => !all.contains(key));
    faces.removeWhere((key, _) => !rows.containsKey(key));
    aims.removeWhere((key, _) => !rows.containsKey(key));
  }

  /// Notes which rows of [list] came in since [prev], and returns them.
  Set<(String, String)> arrive(List<Event> prev, List<Event> list) {
    (String, String) key(Event e) => (e.roomId, e.id);
    final Set<(String, String)> keys = arrivedKeys(
      prev.map(key).toList(),
      list.map(key).toList(),
    );
    if (keys.isEmpty) return keys;
    // Worked out from the new list itself: the rows derived from it are not
    // yet rebuilt when this hears of it.
    final Set<int> at = {
      for (final (i, e) in list.indexed)
        if (keys.contains(key(e))) i,
    };
    // An earlier photo of a stack takes no room: the stack's row, which
    // came in with it, shows it.
    final folded = <int>{};
    // New photos joining ones already on screen, by the stack's row. That
    // row is not new, so the stack moves them in itself (#399).
    final joining = <int, int>{};
    for (final MapEntry(key: first, value: count) in photoStacks(
      list,
    ).entries) {
      final int last = first + count - 1;
      if (!at.contains(last)) continue;
      final List<int> joined = [
        for (var i = first; i <= last; i++)
          if (at.contains(i)) i,
      ];
      folded.addAll(joined.where((i) => i != last));
      if (joined.length < count) joining[last] = joined.length;
    }
    final List<Arrival> arrived = [
      for (final i in at)
        if (!folded.contains(i))
          if (joining[i] case final joined?)
            joins[key(list[i])] = Arrival(joined: joined)
          else
            arrivals[key(list[i])] = Arrival(),
    ];
    // A row not built on the frame its message came in on is below the
    // fold: scrolled to later, it is already history.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final a in arrived) {
        a.expire();
      }
      arrivals.removeWhere((_, a) => arrived.contains(a));
      joins.removeWhere((_, a) => arrived.contains(a));
    });
    return keys;
  }
}

/// How far back a merged chat shows (#518). Its rooms page at very different
/// rates, so their union has holes: a month of one network with only the last
/// day of another. Only the part every room has is shown.
library;

/// What one room of a merged chat has, as far as the window needs.
typedef RoomReach = ({
  String room,

  /// Its oldest loaded event; null with none loaded.
  DateTime? oldest,

  /// Its newest message, as the room list has it.
  DateTime? latest,

  /// Nothing older is left to load.
  bool atStart,

  /// Its last page did not come: it holds nobody else back.
  bool failed,
});

/// The edge that shows everything.
final DateTime allHistory = DateTime.fromMillisecondsSinceEpoch(0);

bool _bounds(RoomReach r) => !r.atStart && !r.failed;

DateTime? _later(DateTime? a, DateTime? b) =>
    a == null || (b != null && b.isAfter(a)) ? b : a;

/// The time the chat shows back to: nothing older than it is shown.
///
/// It is the newest of the oldest loaded events among the rooms that have
/// more. A room with nothing loaded has all that is newer than its newest
/// message, which is nothing: so it stops history being shown past that
/// message, but never takes back what [shown] already reached. One whose
/// newest message is recent is missing, not quiet, and is shown when it comes.
///
/// [newest] is the newest loaded event of any room. While the reader is
/// [reading] older messages, the edge does not move forward either.
DateTime historyEdge(
  Iterable<RoomReach> rooms, {
  DateTime? shown,
  DateTime? newest,
  bool reading = false,
}) {
  DateTime? loaded;
  DateTime? quiet;
  for (final RoomReach r in rooms.where(_bounds)) {
    r.oldest == null
        ? quiet = _later(quiet, r.latest)
        : loaded = _later(loaded, r.oldest);
  }
  DateTime edge = loaded ?? allHistory;
  final DateTime? reached = shown ?? loaded ?? newest;
  if (quiet != null && reached != null && !quiet.isAfter(reached)) {
    edge = _later(edge, quiet)!;
  }
  return reading && shown != null && edge.isAfter(shown) ? shown : edge;
}

/// Whether [room] has to load more before history can be shown past [edge].
bool holdsEdge(RoomReach room, DateTime edge) {
  if (room.atStart) return false;
  final DateTime? reach = room.oldest ?? room.latest;
  return reach == null || !reach.isBefore(edge);
}

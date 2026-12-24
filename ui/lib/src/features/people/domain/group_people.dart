import "../../session/domain/session.dart";

/// People met only in group chats, for linking to a contact by account.

/// From this many members on, a room says little about who you know: its
/// people stay out of the list until asked for.
const bigRoom = 50;

/// Rooms above this are never searched: their member lists are slow to load
/// and hold hardly anyone you'd look for.
const hugeRoom = 5000;

/// Someone as the smallest room you share knows them, and that room's size.
typedef GroupPerson = ({Typer person, RoomSummary room, int size});

/// The group rooms to look for people in, smallest first. A room whose size
/// isn't known yet counts as big.
List<RoomSummary> groupRooms(Iterable<RoomSummary> rooms, {required bool big}) {
  int size(RoomSummary r) => r.memberCount ?? hugeRoom;
  return [
    for (final r in rooms)
      if (!r.isDirect &&
          !r.isSpace &&
          !r.isBridgeBot &&
          !r.invite &&
          size(r) <= hugeRoom &&
          (big || size(r) < bigRoom))
        r,
  ]..sort((a, b) => size(a).compareTo(size(b)));
}

/// Everyone in [rosters] (by room ID) once, each with the smallest room you
/// share, the likeliest to be someone you know first. [known] are accounts
/// that already belong to someone.
List<GroupPerson> groupPeople(
  Iterable<RoomSummary> rooms,
  Map<String, List<Typer>> rosters, {
  Set<String> known = const {},
}) {
  final best = <String, GroupPerson>{};
  for (final room in rooms) {
    final List<Typer>? roster = rosters[room.id];
    if (roster == null) continue;
    // You are in the room too, but not in the roster.
    final int size = room.memberCount ?? roster.length + 1;
    for (final Typer p in roster) {
      if (known.contains(p.userId)) continue;
      final GroupPerson? had = best[p.userId];
      if (had == null || size < had.size) {
        best[p.userId] = (person: p, room: room, size: size);
      }
    }
  }
  final Map<String, String> names = {
    for (final MapEntry(:key, :value) in best.entries)
      key: value.person.name.toLowerCase(),
  };
  return best.values.toList()..sort((a, b) {
    final int bySize = a.size.compareTo(b.size);
    if (bySize != 0) return bySize;
    final int byName = names[a.person.userId]!.compareTo(
      names[b.person.userId]!,
    );
    return byName != 0 ? byName : a.person.userId.compareTo(b.person.userId);
  });
}

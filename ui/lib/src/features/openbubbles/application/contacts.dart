import "../../../../control.dart" show localApple;
import "../../../../loom.dart";
import "network.dart";

/// Match only unambiguous direct conversations. No contact identifiers or
/// links are written to the Matrix account's synced people directory.
Map<Direct, Contact> localMatches(
  Iterable<Direct> routes,
  Iterable<Contact> contacts,
  Map<String, RoomSummary> rooms,
) {
  final owners = <String, Set<Contact>>{};
  for (final contact in contacts) {
    for (final route in contact.routes) {
      final room = rooms[route.roomId];
      if (room == null || !room.isDirect) continue;
      for (final key in room.dmIdentifiers.map(mergeKey).nonNulls) {
        (owners[key] ??= {}).add(contact);
      }
    }
  }
  final matches = <Direct, Contact>{};
  final counts = <String, int>{};
  for (final route in routes) {
    final people = owners[mergeKey(route.peer)];
    if (people == null || people.length != 1) continue;
    final person = people.single;
    matches[route] = person;
    counts.update(person.id, (n) => n + 1, ifAbsent: () => 1);
  }
  // Two sending identities for the same person require an explicit choice.
  matches.removeWhere((_, person) => counts[person.id] != 1);
  return matches;
}

/// Presentation only. Never forward this local badge to a session API.
Contact localContact(String name) => (
  id: localApple,
  name: name,
  kind: Kind.chats,
  routes: [(roomId: localApple, network: Network.imessage, handle: "")],
);

import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show StreamProviderFamily;

import "../../session/domain/session.dart";

/// Whose presence a chat with [contact] shows (#251), and the room that
/// makes it so: the other person in their direct chat on Matrix itself.
/// Null for a group, for a bridged chat (a bridge's stand-in account is
/// not the person), for a bridge's own bot, and for an invite.
({String roomId, String userId})? presenceOf(
  Contact contact,
  Map<String, RoomSummary> rooms,
) {
  for (final Endpoint route in contact.routes) {
    if (route.network != Network.matrix) continue;
    final RoomSummary? room = rooms[route.roomId];
    if (room == null ||
        !room.isDirect ||
        room.invite ||
        room.isBridgeBot ||
        room.network != "matrix") {
      continue;
    }
    if (room.dmUser case final userId?) {
      return (roomId: room.id, userId: userId);
    }
  }
  return null;
}

/// What the Matrix account `userId`'s server says of them (#251), kept
/// current while something watches. Null until the server has answered,
/// and when there is nothing to show: it keeps no presence or would not
/// say, this account ignores them, or the session has no presence to give.
final StreamProviderFamily<PersonPresence?, (LoomSession, String)>
presenceProvider = StreamProvider.autoDispose
    .family<PersonPresence?, (LoomSession, String)>((ref, key) async* {
      final (session, userId) = key;
      final Object source = session;
      if (source is! PresenceSource) {
        yield null;
        return;
      }
      yield* source.presence(userId: userId);
    });

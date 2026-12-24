import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show StreamProviderFamily;

import "../../networks/registry.dart";
import "../../session/domain/session.dart";

/// A room's pinned messages and whether this account may pin (#247), kept
/// current while something watches. Null for a room that has none to give:
/// one that is not on the Matrix account, a session without room controls,
/// or an invite. The chat then shows no banner and offers no Pin.
final StreamProviderFamily<RoomPins?, (LoomSession, String)> roomPinsProvider =
    StreamProvider.autoDispose.family<RoomPins?, (LoomSession, String)>((
      ref,
      key,
    ) async* {
      final (session, roomId) = key;
      final Object control = session;
      final NetworkRegistry registry = ref.watch(
        networkRegistryProvider(session),
      );
      // Only whether the room is there: its row changes with every message.
      final bool joined = ref.watch(
        roomMapProvider(session).select((rooms) {
          final RoomSummary? row = rooms.value?[roomId];
          return row != null && !row.invite;
        }),
      );
      if (control is! RoomControl ||
          !joined ||
          !registry.adapters.any((a) => a is MatrixAdapter && a.owns(roomId))) {
        yield null;
        return;
      }
      yield* control.pins(roomId: roomId);
    });

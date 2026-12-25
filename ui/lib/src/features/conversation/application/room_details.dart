import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show FutureProviderFamily;

import "../../networks/registry.dart";
import "../../people/application/room_admin.dart";
import "../../session/domain/session.dart";

/// What a room's details page shows beyond its row (#244): the topic and
/// which changes this account may make. Null for a room that has no such
/// details (one that is not on the Matrix account, or a session without
/// room controls) and when they could not be read, so the page then offers
/// nothing that would be refused.
///
/// Read again whenever the room's row changes, as a new name or photo does,
/// or the room itself: its topic, power levels or encryption.
final FutureProviderFamily<RoomDetails?, (LoomSession, String)>
roomDetailsProvider = FutureProvider.autoDispose
    .family<RoomDetails?, (LoomSession, String)>((ref, key) async {
      final (session, roomId) = key;
      final Object control = session;
      if (control is! RoomControl) return null;
      final NetworkRegistry registry = ref.watch(
        networkRegistryProvider(session),
      );
      if (!registry.adapters.any((a) => a is MatrixAdapter && a.owns(roomId))) {
        return null;
      }
      final RoomSummary? row = ref.watch(
        roomMapProvider(session).select((rooms) => rooms.value?[roomId]),
      );
      if (row == null || row.invite) return null;
      ref.listen(roomChangesProvider(key), (_, _) => ref.invalidateSelf());
      try {
        return await control.roomDetails(roomId: roomId);
      } on Object {
        return null;
      }
    });

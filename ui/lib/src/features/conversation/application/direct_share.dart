import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show ProviderFamily;
import "package:loom_conversations/loom_conversations.dart";

import "../../ghost/ghost_store.dart";
import "../../inbox/application/room_flags.dart";
import "../../inbox/domain/room_flags.dart";
import "../../networks/registry.dart";
import "../../people/application/people.dart";
import "../../push/application/notice_policy.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";

typedef ShareChat = ({String id, String name, bool group});

/// Publish names only for recent writable chats. A merged person's routes
/// stay distinct, just as they do in the picker.
IList<ShareChat> recentShareChats(
  Iterable<Contact> contacts,
  Map<String, RoomSummary> rooms,
  Map<String, RoomFlags> flags,
  bool Function(String) visible,
) {
  final candidates = <ShareChat>[];
  for (final contact in contacts) {
    if (contact.kind != Kind.chats || contact.name.trim().isEmpty) continue;
    for (final Endpoint route in contact.routes) {
      final String id = route.roomId;
      final RoomSummary? room = rooms[id];
      if (room == null ||
          room.lastTs == null ||
          room.invite ||
          room.isSpace ||
          room.readOnly ||
          room.localBridge ||
          room.isBridgeBot ||
          (flags[id]?.archived ?? room.archived) ||
          (flags[id]?.low ?? room.lowPriority) ||
          (flags[id]?.muted ?? room.muted)) {
        continue;
      }
      candidates.add((
        id: id,
        name: contact.routes.length > 1
            ? "${contact.name} · ${route.network.label}"
            : contact.name,
        group: !room.isDirect,
      ));
    }
  }
  candidates.sort(
    (a, b) => rooms[b.id]!.lastTs!.compareTo(rooms[a.id]!.lastTs!),
  );
  return candidates.where((chat) => visible(chat.id)).take(4).toIList();
}

final ProviderFamily<IList<ShareChat>?, LoomSession> directShareProvider =
    Provider.autoDispose.family<IList<ShareChat>?, LoomSession>((ref, session) {
      final Map<String, RoomSummary>? rooms = ref
          .watch(roomMapProvider(session))
          .value;
      final IList<Contact>? contacts = ref
          .watch(contactsProvider(session))
          .value;
      final Control prefs = ref.watch(controlProvider(session));
      final GhostController ghost = ref.watch(ghostProvider(session));
      final Map<String, RoomFlags> flags = ref.watch(
        roomFlagsProvider(session),
      );
      if (rooms == null || contacts == null) return null;
      return recentShareChats(
        contacts,
        rooms,
        flags,
        (id) =>
            !ghost.isRoomProtected(id) &&
            noticeVisibility(prefs, id).$2 != NoticePreview.private,
      );
    });

Future<void> publishShareChats(IList<ShareChat> chats) => shareConversations([
  for (final chat in chats)
    {"id": chat.id, "name": chat.name, "group": chat.group.toString()},
]);

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart"
    show ProviderListenableSelect;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../networks/registry.dart";
import "../../people/application/people.dart";
import "../../people/domain/people_book.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "room_reads.dart";

part "inbox_rows.g.dart";

/// The conversation open in the detail pane on wide windows. Narrow windows
/// push routes instead and leave this empty.
typedef Selection = ({String personId, String? roomId});

@Riverpod(keepAlive: true)
class SelectedChat extends _$SelectedChat {
  @override
  Selection? build() {
    ref.watch(accountProvider);
    return null;
  }

  // A command, not a property: callers read the provider, not the notifier.
  // ignore: use_setters_to_change_properties
  void open(Selection? s) => state = s;
}

/// Whether a channel that isn't muted has something unread: what the dot on
/// the Channels tab says. Rows are made for the channels alone, and only a
/// change of the answer reaches the dot.
@riverpod
bool channelsUnread(Ref ref, LoomSession session) {
  final IList<RoomSummary>? rooms = ref
      .watch(unifiedRoomsProvider(session))
      .value;
  final PeopleBook book = ref.peopleBookOf(session);
  final Map<String, PendingRead> reads = ref.watch(roomReadsProvider(session));
  if (rooms == null) return false;
  return book
      .inbox(
        session.userId(),
        rooms.unlockView,
        readRooms: reads.keys.toSet(),
        people: book.contacts.where((p) => p.kind == Kind.channels),
      )
      .any((r) => r.folder == Folder.inbox && !r.muted && r.unread > 0);
}

@riverpod
AsyncValue<IList<ThreadRow>> inboxRows(
  Ref ref,
  LoomSession session, {
  bool all = false,
  String? account,
}) {
  final AsyncValue<IList<RoomSummary>> rooms = ref.watch(
    unifiedRoomsProvider(session),
  );
  final Control control = ref
      .watch(controlProvider(session).select((p) => (p, p.inboxRevision)))
      .$1;
  final PeopleBook book = ref.peopleBookOf(session);
  final Map<String, PendingRead> reads = ref.watch(roomReadsProvider(session));
  IList<ThreadRow> rows(IList<RoomSummary> rs) {
    List<RoomSummary> list = rs.unlock;
    // Filter before aggregating. A merged person's most recent message,
    // unread badge, folder and actions must all belong to the chosen login.
    if (account != null) {
      list = list.where((r) => control.account(r.id) == account).toList();
    } else if (all) {
      list = list
          .where(
            (room) => control.value("inAll", true, scope: roomScope(room.id)),
          )
          .toList();
    }
    return book
        .inbox(
          session.userId(),
          list,
          readRooms: reads.keys.toSet(),
          // Only a narrowed list needs a directory of its own.
          people: list.length == rs.length
              ? ref.watch(contactsProvider(session)).value
              : null,
        )
        .lock;
  }

  return rooms.derive(rows);
}

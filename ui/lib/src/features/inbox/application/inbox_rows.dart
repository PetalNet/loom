import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart"
    show ProviderListenableSelect;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../networks/registry.dart";
import "../../people/application/people.dart";
import "../../people/domain/people_book.dart";
import "../../session/application/account.dart";
import "../../session/application/sync.dart";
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
  if (!rooms.hasValue) {
    final AsyncValue<String> status = ref.watch(syncStatusProvider(session));
    if (status.hasError ||
        status.value == "terminated" ||
        (status.value?.startsWith("error:") ?? false)) {
      return AsyncError(
        status.error ?? StateError(status.requireValue),
        status.stackTrace ?? StackTrace.current,
      );
    }
  }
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
              ? ref.watch(contactsProvider(session))
              : null,
        )
        .lock;
  }

  // Riverpod restores a persisted stream as AsyncLoading with a cached value.
  // whenData alone drops that value until the first live snapshot arrives.
  if (rooms.value case final cached?) return AsyncData(rows(cached));
  return rooms.whenData(rows);
}

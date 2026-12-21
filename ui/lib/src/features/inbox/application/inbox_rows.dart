import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../../control.dart";
import "../../../../providers.dart";
import "../../../../style.dart";
import "../../session/domain/session.dart";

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
}) {
  final rooms = ref.watch(roomListProvider(session));
  if (!rooms.hasValue) {
    final status = ref.watch(syncStatusProvider(session));
    if (status.hasError ||
        status.value == "terminated" ||
        (status.value?.startsWith("error:") ?? false)) {
      return AsyncError(
        status.error ?? StateError(status.requireValue),
        status.stackTrace ?? StackTrace.current,
      );
    }
  }
  final control = ref.watch(controlProvider(session));
  final hidden = {
    if (all)
      for (final n in Network.values)
        if (!ref.watch(networkOptionsProvider(n)).contains(NetworkOption.inAll))
          n,
  };
  final book = ref.peopleBookOf(session);
  final reads = ref.watch(roomReadsProvider(session));
  IList<ThreadRow> rows(IList<RoomSummary> rs) {
    var list = rs.unlock;
    if (all) {
      final excluded = {
        for (final p in book.directory(list))
          for (final r in p.routes)
            if (!control.value(
              "inAll",
              !hidden.contains(r.network),
              scope: roomScope(r.roomId),
            ))
              r.roomId,
      };
      list = list.where((r) => !excluded.contains(r.id)).toList();
    }
    return book.inbox(session.userId(), list, readRooms: reads).lock;
  }

  // Riverpod restores a persisted stream as AsyncLoading with a cached value.
  // whenData alone drops that value until the first live snapshot arrives.
  if (rooms.value case final cached?) return AsyncData(rows(cached));
  return rooms.whenData(rows);
}

import "package:collection/collection.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart"
    show ProviderListenableSelect;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../shared/clock.dart";
import "../../conversation/domain/agent_run.dart";
import "../../conversation/domain/verification_code.dart";
import "../../networks/registry.dart";
import "../../people/application/address_book.dart";
import "../../people/application/people.dart";
import "../../people/domain/agents.dart";
import "../../people/domain/people_book.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/application/network_merges.dart";
import "../domain/room_flags.dart";
import "room_flags.dart";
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
bool channelsUnread(Ref ref, LoomSession session) =>
    _unreadAmong(ref, session, Kind.channels);

/// Whether an agent's chat that isn't muted has something unread: what the
/// dot on the Agents tab says. Chats' Unread leaves those out.
@riverpod
bool agentsUnread(Ref ref, LoomSession session) =>
    _unreadAmong(ref, session, Kind.agents);

bool _unreadAmong(Ref ref, LoomSession session, Kind kind) {
  final Map<String, RoomSummary>? byId = ref
      .watch(roomMapProvider(session))
      .value;
  final List<Contact> cards = ref.watch(
    addressBookProvider(session).select((b) => b.cards),
  );
  final Map<String, PendingRead> reads = ref.watch(roomReadsProvider(session));
  final Map<String, RoomFlags> asked = ref.watch(roomFlagsProvider(session));
  if (byId == null) return false;
  for (final p in cards) {
    if (p.kind != kind) continue;
    var anyRoom = false;
    var hasNonInvite = false;
    var hasNonBridgeBot = false;
    var hasNonArchived = false;
    var hasNonLow = false;
    var hasUnmuted = false;
    var hasUnread = false;
    for (final Endpoint route in p.routes) {
      final RoomSummary? r = byId[route.roomId];
      if (r == null) continue;
      anyRoom = true;
      final RoomFlags? flag = asked[r.id];
      if (!r.invite) hasNonInvite = true;
      if (!r.isBridgeBot) hasNonBridgeBot = true;
      if (!(flag?.archived ?? r.archived)) hasNonArchived = true;
      if (!(flag?.low ?? r.lowPriority)) hasNonLow = true;
      if (!(flag?.muted ?? r.muted)) hasUnmuted = true;
      if (!hasUnread &&
          !reads.containsKey(r.id) &&
          (r.unread > BigInt.zero || (flag?.marked ?? r.markedUnread))) {
        hasUnread = true;
      }
    }
    if (anyRoom &&
        hasNonInvite &&
        hasNonBridgeBot &&
        hasNonArchived &&
        hasNonLow &&
        hasUnmuted &&
        hasUnread) {
      return true;
    }
  }
  return false;
}

/// A code that arrived before this has left Recent and Unread for Codes
/// (#443). It moves on the hour, so the list is not sorted again every minute.
@riverpod
DateTime codesTuckedBefore(Ref ref) => DateTime.fromMillisecondsSinceEpoch(
  ref.watch(
        nowProvider(Tick.hour).select(
          (now) => now.millisecondsSinceEpoch ~/ Duration.millisecondsPerHour,
        ),
      ) *
      Duration.millisecondsPerHour,
).subtract(codeShelfLife);

/// An agent's chat last heard from before this has been quiet for 72 hours.
/// It moves on the hour, as [codesTuckedBefore] does.
@riverpod
DateTime agentsQuietBefore(Ref ref) => DateTime.fromMillisecondsSinceEpoch(
  ref.watch(
        nowProvider(Tick.hour).select(
          (now) => now.millisecondsSinceEpoch ~/ Duration.millisecondsPerHour,
        ),
      ) *
      Duration.millisecondsPerHour,
).subtract(agentQuiet);

/// Whether anything waits to be read, which the web tab's icon says: a chat
/// that Chats' Unread lists, or one that lights the dot on Channels or on
/// Agents. A muted one doesn't count.
@riverpod
bool anyUnread(Ref ref, LoomSession session) {
  if (ref.watch(channelsUnreadProvider(session)) ||
      ref.watch(agentsUnreadProvider(session))) {
    return true;
  }
  final List<ThreadRow> unread = [
    for (final ThreadRow r
        in ref.watch(inboxRowsProvider(session, all: true)).value ??
            const IListConst<ThreadRow>([]))
      if (r.contact.kind == Kind.chats &&
          r.folder == Folder.inbox &&
          !r.muted &&
          r.unread > 0)
        r,
  ];
  if (unread.isEmpty) return false;
  final Map<String, RoomSummary> rooms =
      ref.watch(roomMapProvider(session)).value ?? const {};
  final DateTime tuckedBefore = ref.watch(codesTuckedBeforeProvider);
  return unread.any((r) {
    final RoomSummary? room = rooms[r.latest.roomId];
    return !staleCode(
      r,
      tuckedBefore,
      CodeSource.of(
        direct: room != null && room.isDirect && !room.invite,
        name: r.contact.name,
      ),
    );
  });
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
  final Map<String, RoomFlags> asked = ref.watch(roomFlagsProvider(session));
  final DateTime quietBefore = ref.watch(agentsQuietBeforeProvider);
  final IMap<String, int> kept = ref.watch(
    addressBookProvider(session).select((b) => b.agentKept),
  );
  final ISet<String> agentChats = ref.watch(
    addressBookProvider(session).select((b) => b.agentChats),
  );
  final ISet<String> busy = ref.watch(
    addressBookProvider(session).select(
      (contacts) => ISet({
        for (final room in rooms.value ?? const <RoomSummary>[])
          if (roomRun(room, contacts.isAgentUser)?.state
              case RunState.working || RunState.waiting)
            room.id,
      }),
    ),
  );
  // A finished agent's chat archives itself: nobody there but agents, read,
  // not pinned and quiet. It is only listed so, with nothing written to the
  // room, and a new message brings it back.
  ThreadRow tucked(ThreadRow r) =>
      r.contact.kind == Kind.agents &&
          r.folder == Folder.inbox &&
          !r.pinned &&
          r.unread == 0 &&
          r.contact.routes.every(
            (e) => agentChats.contains(e.roomId) && !busy.contains(e.roomId),
          ) &&
          quietSince(
            r.latest.time,
            before: quietBefore,
            kept: r.contact.routes
                .map((e) => kept[e.roomId])
                .nonNulls
                .maxOrNull,
          )
      ? r.copyWith(folder: Folder.archive)
      : r;
  IList<ThreadRow> rows(IList<RoomSummary> rs) {
    List<RoomSummary> list = rs.unlock;
    // Filter before aggregating. A merged person's most recent message,
    // unread badge, folder and actions must all belong to the chosen login.
    if (account != null) {
      final int? merge = filteredMerge(account);
      // A merge taken apart since it was picked narrows nothing.
      final ISet<Network>? networks = merge == null
          ? null
          : networkMerges(control)[merge];
      list = list
          .where(
            (r) => merge == null
                ? control.account(r.id) == account
                : networks?.contains(
                        control.scopeNetwork(control.account(r.id)) ??
                            networkOf(r.network),
                      ) ??
                      true,
          )
          .toList();
    } else if (all) {
      list = list
          .where(
            (room) => control.value("inAll", true, scope: roomScope(room.id)),
          )
          .toList();
    }
    // The thread and Search already use the full directory. When every
    // chat is included in All, reuse that projection including its ordering.
    if (all && account == null && list.length == rs.length) {
      return ref.watch(inboxRowsProvider(session)).requireValue;
    }
    return book
        .inbox(
          session.userId(),
          list,
          readRooms: reads.keys.toSet(),
          asked: asked,
          // Only a narrowed list needs a directory of its own.
          people: list.length == rs.length
              ? ref.watch(contactsProvider(session)).value
              : null,
        )
        .map(tucked)
        .toIList();
  }

  return rooms.derive(rows);
}

/// The thread header moves with every tab. Its palette only needs a new
/// traversal when rooms or their network marks change.
@riverpod
ISet<(Network, String)>? threadMarks(Ref ref, LoomSession session) {
  final IList<ThreadRow>? rows = ref.watch(inboxRowsProvider(session)).value;
  if (rows == null) return null;
  return ref.watch(
    controlProvider(session).select(
      (controls) => {
        for (final row in rows)
          for (final r in row.contact.routes)
            (
              r.network,
              switch (controls.mark(r.roomId)) {
                final String app when app.startsWith(appMark) => "",
                final String mark => mark,
              },
            ),
      }.lock,
    ),
  );
}

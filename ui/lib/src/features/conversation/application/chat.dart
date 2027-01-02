import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart"
    show ProviderListenableSelect;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../networks/chat_adapter.dart";
import "../../networks/registry.dart";
import "../../people/application/address_book.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/application/sender_labels.dart";
import "derived.dart";
import "history.dart";
import "offline.dart";

part "chat.g.dart";

/// What an open chat was opened with. A thread is a chat of one `thread`
/// (#236): the person with only the route it is on, so everything below shows
/// and sends within it.
typedef ChatEntry = ({Contact person, String? room, ThreadRef? thread});

/// The open chat (#291). Each `Conversation` overrides it in a `ProviderScope`
/// of its own, so everything below that depends on it lives as long as that
/// page does.
@Riverpod(dependencies: [])
ChatEntry currentChat(Ref ref) => throw UnimplementedError();

/// The search hits the chat was opened at, newest first, identified within
/// their original room.
@Riverpod(dependencies: [])
IList<(String, String)> searchMatches(Ref ref) => const IListConst([]);

/// The network picked to send on.
@Riverpod(dependencies: [currentChat])
class PickedRoute extends _$PickedRoute {
  @override
  Endpoint build() {
    // Only what the chat opened with: a later change of routes or room goes
    // through the composer, which may be busy with the old one.
    final ChatEntry chat = ref.read(currentChatProvider);
    return chat.person.routes.firstWhere(
      (r) => r.roomId == chat.room,
      orElse: () => chat.person.routes.first,
    );
  }

  // A command, not a property: callers read the provider, not the notifier.
  // ignore: use_setters_to_change_properties
  void pick(Endpoint route) => state = route;
}

/// The route the chat sends on, as the person's routes have it.
@Riverpod(dependencies: [currentChat, PickedRoute])
Endpoint chatRoute(Ref ref) {
  final Endpoint picked = ref.watch(pickedRouteProvider);
  return ref
          .watch(currentChatProvider)
          .person
          .routes
          .where((r) => r.roomId == picked.roomId)
          .firstOrNull ??
      picked;
}

/// The network [room] is on: [person]'s, or [route]'s for a room they left.
Network networkIn(Contact person, Endpoint route, String room) => person.routes
    .firstWhere((r) => r.roomId == room, orElse: () => route)
    .network;

/// The rooms the chat shows, or null when it shows all of the person's: those in
/// the group of the one picked, or that one alone when it is in none.
@Riverpod(dependencies: [currentChat, chatRoute])
ISet<String>? shownRooms(Ref ref) {
  final LoomSession session = ref.watch(currentSessionProvider);
  final (:Contact person, room: _, thread: _) = ref.watch(currentChatProvider);
  final List<Endpoint> routes = person.routes;
  if (routes.length < 2) return null;
  final String picked = ref.watch(chatRouteProvider.select((r) => r.roomId));
  final IMap<String, String> history = ref.watch(
    previousLoginsProvider(session, person.id),
  );
  // Apply network preferences once per sender. Old per-room settings may
  // predate the new login and must not pull in unrelated networks.
  final Iterable<Endpoint> senders = routes.where(
    (r) => !history.containsKey(r.roomId),
  );
  final ISet<String> selected = ref.watch(
    controlProvider(session).select(
      (prefs) => combinedWith(prefs, senders, history[picked] ?? picked),
    ),
  );
  final ISet<String> combined = selected.addAll(
    history.entries.where((e) => selected.contains(e.value)).map((e) => e.key),
  );
  return routes.every((r) => combined.contains(r.roomId)) ? null : combined;
}

/// What the chat shows, oldest first: the messages of `rooms`, or those of all
/// of the person's. A merged chat shows back only so far (#518); `loaded` has
/// what waits further up too, for what counts messages rather than draws them.
typedef ShownTimeline = ({
  ISet<String>? rooms,
  IList<Event> events,
  IList<Event> loaded,
});

/// Everything that depends on which messages are on screen (the rows, unread
/// boundaries, paging and automatic receipts) follows this one list.
@Riverpod(dependencies: [currentChat, shownRooms])
ShownTimeline shownTimeline(Ref ref) {
  final LoomSession session = ref.watch(currentSessionProvider);
  final (String id, ThreadRef? thread) = ref.watch(
    currentChatProvider.select((c) => (c.person.id, c.thread)),
  );
  final ISet<String>? rooms = ref.watch(shownRoomsProvider);
  return (
    rooms: rooms,
    events: ref.watch(
      historyListProvider(session, id, rooms: rooms, thread: thread),
    ),
    loaded: ref.watch(
      timelineListProvider(session, id, rooms: rooms, thread: thread),
    ),
  );
}

/// The connection of the network the chat sends on.
@Riverpod(dependencies: [chatRoute])
NetworkConnection chatConnection(Ref ref) {
  final LoomSession session = ref.watch(currentSessionProvider);
  final String room = ref.watch(chatRouteProvider.select((r) => r.roomId));
  final NetworkAdapter adapter = ref
      .watch(networkRegistryProvider(session))
      .forRoom(room);
  return ref.watch(connectionProvider(session, adapter));
}

/// Whether that network has lost its connection.
@Riverpod(dependencies: [chatConnection])
bool chatOffline(Ref ref) =>
    ref.watch(chatConnectionProvider.select((c) => c.offline));

/// Whether that network's last status was a failure, lasting or not.
@Riverpod(dependencies: [chatConnection])
bool chatFailing(Ref ref) =>
    ref.watch(chatConnectionProvider.select((c) => c.failing));

/// What the chat reads from its own rooms.
typedef ChatRooms = ({
  /// This route's network, when an on-device bridge keeps its messages
  /// elsewhere (#146).
  String? local,

  /// Saved history, which nothing can be sent in.
  bool readOnly,

  /// More than one other reader is possible.
  bool group,
  bool direct,

  /// The route sent on is a group.
  bool inGroup,

  /// The route's network carries threads (#236).
  bool threads,
  ISet<String> unread,
});

/// Another room's update (a message elsewhere, its unread count) leaves this
/// as it was.
@Riverpod(dependencies: [currentChat, chatRoute])
ChatRooms chatRooms(Ref ref) {
  final LoomSession session = ref.watch(currentSessionProvider);
  final (:Contact person, room: _, thread: _) = ref.watch(currentChatProvider);
  final String room = ref.watch(chatRouteProvider.select((r) => r.roomId));
  final List<Endpoint> routes = person.routes;
  final Set<String> mine = {
    for (final r in [
      ...routes,
      ...ref.watch(chipOrderProvider(session, person.id)),
    ])
      r.roomId,
  };
  final ISet<String> groups = ref.watch(
    addressBookProvider(session).select((book) => book.groupRooms),
  );
  return ref.watch(
    roomMapProvider(session).select(
      (all) => (
        local: switch (all.value?[room]) {
          final RoomSummary r when r.onOtherDevice => r.network,
          _ => null,
        },
        readOnly: all.value?[room]?.readOnly ?? false,
        group: routes.any((r) => groups.contains(r.roomId)),
        direct: routes.every(
          (r) =>
              (all.value?.containsKey(r.roomId) ?? false) &&
              !groups.contains(r.roomId),
        ),
        inGroup: groups.contains(room),
        threads: all.value?[room]?.threads ?? true,
        unread: ISet({
          for (final id in mine)
            if (all.value?[id] case final room?
                when room.markedUnread || room.unread > BigInt.zero)
              id,
        }),
      ),
    ),
  );
}

/// Each of the chat's networks by the name to show, by room.
@Riverpod(dependencies: [currentChat])
IMap<String, String> networkNames(Ref ref) {
  final LoomSession session = ref.watch(currentSessionProvider);
  final (:Contact person, room: _, thread: _) = ref.watch(currentChatProvider);
  final NetworkRegistry registry = ref.watch(networkRegistryProvider(session));
  final List<Endpoint> chips = ref
      .watch(chipOrderProvider(session, person.id))
      .unlockView;
  final IMap<String, String> history = ref.watch(
    previousLoginsProvider(session, person.id),
  );
  return ref.watch(
    controlProvider(session).select((policy) {
      final Map<String, String> names = senderLabels(
        policy,
        chips,
        senderLabel: (room) => registry.forRoom(room).senderLabel(room),
      );
      return IMap({
        ...names,
        for (final e in history.entries) e.key: ?names[e.value],
      });
    }),
  );
}

/// Their latest message here.
@Riverpod(dependencies: [currentChat, shownRooms])
Event? heard(Ref ref) {
  final LoomSession session = ref.watch(currentSessionProvider);
  final (:Contact person, room: _, :ThreadRef? thread) = ref.watch(
    currentChatProvider,
  );
  final ISet<String>? rooms = ref.watch(shownRoomsProvider);
  return ref
      .watch(
        timelineListProvider(session, person.id, rooms: rooms, thread: thread),
      )
      .where((e) => e.delivery == Delivery.received)
      .lastOrNull;
}

/// How the network the chat sends on talks to it.
@Riverpod(dependencies: [currentChat, chatRoute])
ChatAdapter chatAdapter(Ref ref) {
  final LoomSession session = ref.watch(currentSessionProvider);
  final String room = ref.watch(chatRouteProvider.select((r) => r.roomId));
  final String? thread = ref.watch(
    currentChatProvider.select((c) => c.thread?.root),
  );
  return ref.watch(networkRegistryProvider(session)).chatIn(room, thread);
}

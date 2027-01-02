import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart"
    show ProviderListenableSelect;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../networks/registry.dart" show roomMapProvider;
import "../../people/application/address_book.dart";
import "../../people/application/people.dart";
import "../../people/domain/app_profile.dart";
import "../../session/domain/session.dart";
import "../domain/photo_stack.dart";
import "../domain/piece_history.dart";
import "../domain/room_events.dart";
import "../domain/sender_label.dart";
import "../presentation/message_parts.dart" show LineSide, ReplyLine;
import "history.dart";
import "members.dart";
import "timeline.dart";
import "timeline_view.dart";

part "derived.g.dart";

/// What a chat derives from its snapshot once, for every row to select
/// from (#291 PR 2): a jump's flash reuses them.

/// The person's merged timeline, oldest first, without what was hidden
/// here. Like everything below, of one [thread] when given.
@riverpod
IList<Event> timelineList(
  Ref ref,
  LoomSession session,
  String personId, {
  ISet<String>? rooms,
  ThreadRef? thread,
}) {
  if (rooms != null) {
    return ref
        .watch(timelineListProvider(session, personId, thread: thread))
        .where((e) => rooms.contains(e.roomId))
        .toIList();
  }
  final ISet<RowKey> hidden = ref.watch(
    timelineViewProvider(
      session,
      personId,
      thread: thread,
    ).select((v) => v.hidden),
  );
  final IList<Event> all =
      ref
          .watch(mergedConversationProvider(session, personId, thread: thread))
          .value ??
      const IListConst<Event>([]);
  bool shown(Event e) => !hidden.contains((e.roomId, e.id)) && !_blank(e);
  return all.every(shown) ? all : all.where(shown).toIList();
}

/// A notice with no text draws nothing, so it gets no row: every row in the
/// list has to keep the dividers on either side of it apart.
bool _blank(Event e) =>
    e.delivery == Delivery.system && e.kind != "utd" && e.body.trim().isEmpty;

/// A previous local login contributes history but is no longer a sender.
/// Resolve only within this contact, even when it was linked by hand.
@riverpod
IMap<String, String> previousLogins(
  Ref ref,
  LoomSession session,
  String personId,
) {
  final IList<Endpoint> routes = ref.watch(
    contactByIdProvider((session, personId)).select(
      (person) => person?.routes.toIList() ?? const IListConst<Endpoint>([]),
    ),
  );
  if (routes.where((r) => r.network == Network.imessage).length < 2) {
    return const IMapConst({});
  }
  return ref.watch(
    roomMapProvider(session).select(
      (rooms) => IMap({
        for (final r in routes)
          r.roomId: ?currentAppleRoute(r.roomId, routes, rooms.value),
      }),
    ),
  );
}

/// Keep the contact's recency order, including news from prior logins.
/// Partially loaded timelines and typing must never reorder the chips.
@riverpod
IList<Endpoint> chipOrder(Ref ref, LoomSession session, String personId) {
  final IList<Endpoint> routes = ref.watch(
    contactByIdProvider((session, personId)).select(
      (person) => person?.routes.toIList() ?? const IListConst<Endpoint>([]),
    ),
  );
  final IMap<String, String> history = ref.watch(
    previousLoginsProvider(session, personId),
  );
  if (history.isEmpty) return routes;
  final Map<String, Endpoint> byId = {for (final r in routes) r.roomId: r};
  return IList({for (final r in routes) byId[history[r.roomId]] ?? r});
}

/// A reader under a bubble, with the name and photo to show for them.
typedef RowReader = ({ReadReceipt receipt, String name, String? avatar});

/// Who has read up to each of your messages, with names and photos, and
/// the newest message anyone has read.
typedef TimelineReaders = ({IMap<RowKey, IList<RowReader>> at, RowKey? last});

@riverpod
TimelineReaders timelineReaders(
  Ref ref,
  LoomSession session,
  String personId, {
  ISet<String>? rooms,
  ThreadRef? thread,
}) {
  final Contact? person = ref.watch(contactByIdProvider((session, personId)));
  final List<Event> list = ref
      .watch(
        historyListProvider(session, personId, rooms: rooms, thread: thread),
      )
      .unlockView;
  final ISet<String> groups = ref.watch(
    addressBookProvider(session).select((book) => book.groupRooms),
  );
  final groupRooms = ISet<String>({
    for (final r in person?.routes ?? const <Endpoint>[])
      if ((thread == null || r.roomId == thread.room) &&
          groups.contains(r.roomId))
        r.roomId,
  });
  final bool direct = person != null && groupRooms.isEmpty;
  // Readers' names and photos come from the room's members (#34), in DMs
  // too: bridge bots and service accounts send receipts, and a DM would
  // otherwise name each of them after the person ("Seen by Petra and
  // Petra", Eli 12-08). Once the members are known, only they count.
  final Map<(String, String), List<ReadReceipt>> facesAt = seenAt(
    list,
    groupRooms: groupRooms.unlockView,
    self: session.userId(),
  );
  final Map<String, IList<Typer>?> members = {
    for (final (roomId, _) in facesAt.keys)
      roomId: ref.watch(shownMembersProvider((session, roomId))),
  };
  for (final (String, String) key in facesAt.keys.toList()) {
    final IList<Typer>? people = members[key.$1];
    if (people == null) continue;
    final List<ReadReceipt> readers = facesAt[key]!
      ..retainWhere((r) => people.any((p) => p.userId == r.userId));
    if (readers.isEmpty) facesAt.remove(key);
  }
  // A reader's name: their room member name, else the name on their
  // messages here, else in a DM the person's, else the ID's localpart. A
  // group's own name is never a reader's (#34).
  final Profiles profiles = ref.watch(profilesProvider(session));
  RowReader reader(String roomId, ReadReceipt r) {
    final Typer? member = members[roomId]
        ?.where((p) => p.userId == r.userId)
        .firstOrNull;
    return (
      receipt: r,
      name:
          member?.name ??
          profiles[r.userId]?.name ??
          list.reversed
              .where((e) => e.sender == r.userId && e.senderName != null)
              .firstOrNull
              ?.senderName ??
          (direct ? person.name : formatSenderId(r.userId)),
      avatar: member?.avatar ?? profiles[r.userId]?.avatar,
    );
  }

  final Event? last = list
      .where((e) => facesAt.containsKey((e.roomId, e.id)))
      .lastOrNull;
  return (
    at: IMap({
      for (final MapEntry(:key, :value) in facesAt.entries)
        key: IList([for (final r in value) reader(key.$1, r)]),
    }),
    last: last == null ? null : (last.roomId, last.id),
  );
}

/// A row's place in its reply thread: the line beside it, and the message
/// it replies to when loaded, further up or down. A stack of photos is one
/// row, its newest photo's, and answers what its first does.
typedef RowReply = ({ReplyLine line, Event? original, bool originalOlder});

@riverpod
IMap<RowKey, RowReply> replyLines(
  Ref ref,
  LoomSession session,
  String personId, {
  ISet<String>? rooms,
  ThreadRef? thread,
}) {
  final List<Event> list = ref
      .watch(
        historyListProvider(session, personId, rooms: rooms, thread: thread),
      )
      .unlockView;
  final ISet<String> groups = ref.watch(
    addressBookProvider(session).select((book) => book.groupRooms),
  );
  final Map<(String, String?), int> originals = {
    for (final (i, e) in list.indexed)
      if (e.eventId != null && e.delivery != Delivery.system)
        (e.roomId, e.eventId): i,
  };
  // The rows as drawn: each stack is one, from its first photo to its last.
  final Map<int, int> stacks = photoStacks(list);
  final List<({int first, int last})> spans = [];
  for (var i = 0; i < list.length; i = spans.last.last + 1) {
    spans.add((first: i, last: i + (stacks[i] ?? 1) - 1));
  }
  int? originalOf(int first) =>
      originals[(list[first].roomId, list[first].reply?.eventId)];
  // Whether the rows starting at [a] and [b] answer the same message.
  bool answerSame(int a, int b) {
    final String? to = list[b].reply?.eventId;
    return to != null &&
        list[a].reply?.eventId == to &&
        list[a].roomId == list[b].roomId &&
        list[a].delivery != Delivery.system;
  }

  // A line joins a reply right under its original, and carries on through
  // the replies to that same original right under it.
  bool carriesOn(int i) =>
      i > 0 &&
      i < spans.length &&
      answerSame(spans[i - 1].first, spans[i].first);
  bool joins(int i) =>
      i > 0 &&
      list[spans[i].first].delivery != Delivery.system &&
      (carriesOn(i) || originalOf(spans[i].first) == spans[i].first - 1);
  // Whose messages the line into a row runs between: both yours, both
  // theirs, or null for one of each.
  bool? bothOwn(int i) {
    final own = list[spans[i].first].delivery != Delivery.received;
    final above = list[spans[i].first - 1].delivery != Delivery.received;
    return own == above ? own : null;
  }

  // In a group the line runs in the face column, at the start. A 1:1 chat has
  // none, so it runs at the end, or beside two of your bubbles, which leave
  // room only at the start. Replies to one message keep to one side, unless
  // two of yours and two of theirs meet in them.
  final List<LineSide?> joined = List.filled(spans.length, null);
  for (var i = 0; i < spans.length; i++) {
    if (!joins(i)) continue;
    var last = i;
    while (carriesOn(last + 1)) {
      last++;
    }
    final Set<bool?> pairs = {for (var j = i; j <= last; j++) bothOwn(j)};
    for (var j = i; j <= last; j++) {
      joined[j] =
          groups.contains(list[spans[j].first].roomId) ||
              (bothOwn(j) ?? (pairs.contains(true) && !pairs.contains(false)))
          ? LineSide.start
          : LineSide.end;
    }
    i = last;
  }
  return IMap({
    for (final (i, (:first, :last)) in spans.indexed)
      (list[last].roomId, list[last].id): () {
        final int? original = originalOf(first);
        final LineSide? onward = i + 1 < joined.length ? joined[i + 1] : null;
        final own = list[first].delivery != Delivery.received;
        return (
          line: (
            into: joined[i],
            onward: onward,
            // The last before the other side's, across from the line.
            loop:
                onward != null &&
                bothOwn(i + 1) == null &&
                own == (onward == LineSide.start),
          ),
          original: original == null ? null : list[original],
          originalOlder: original != null && original < first,
        );
      }(),
  });
}

/// Share one revision fold among all visible rows of this conversation.
@riverpod
PieceIndex conversationPieces(
  Ref ref,
  LoomSession session,
  String personId, {
  ThreadRef? thread,
}) {
  final AddressBook book = ref.watch(addressBookProvider(session));
  final enabled = <String>{
    for (final room in book.rooms)
      if (room.encrypted && book.piecesEnabled(room.id)) room.id,
  };
  return PieceIndex(
    ref.watch(timelineListProvider(session, personId, thread: thread)),
    enabled: enabled.contains,
    trusted: book.isAgentUser,
  );
}

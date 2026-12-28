import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:hooks_riverpod/hooks_riverpod.dart"
    show ProviderListenableSelect;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../networks/registry.dart" show roomMapProvider;
import "../../people/application/address_book.dart";
import "../../people/application/people.dart";
import "../../session/domain/session.dart";
import "../domain/photo_stack.dart";
import "../presentation/message_parts.dart" show ReplyLine;
import "../presentation/tapback.dart";
import "derived.dart";
import "history.dart";
import "timeline.dart";
import "timeline_view.dart";

export "timeline_view.dart";

part "timeline_row.g.dart";

/// The row a `ProviderScope` around one timeline row stands for (#291), so
/// the row itself is const and rebuilds only when its own data changes.
@Riverpod(dependencies: [])
RowKey currentRowKey(Ref ref) => throw UnimplementedError();

/// What sits under a bubble: its delivery line, or a failed tapback's retry.
typedef RowFooter = ({bool delivery, FailedReaction? retry});

/// A reaction of yours that failed, and the message it is on.
typedef FailedReaction = ({Event on, TapbackEntry reaction});

/// Everything one timeline row draws from. Rows compare by value, so a new
/// snapshot or page rebuilds only the rows whose data changed (#100).
typedef TimelineRow = ({
  Event event,
  Event? prev,
  Event? next,
  RowFooter below,
  RowFooter? above,
  ReplyLine line,

  /// The message this one replies to, when loaded, and whether it is
  /// further up.
  Event? original,
  bool originalOlder,
  IList<RowReader> readers,
  DateTime? read,
  bool flash,

  /// The "New" line, when it belongs above this row (#250).
  NewLine? newLine,

  /// The person has more than one other reader possible, or none.
  bool group,
  bool groupRoom,
  bool? reactions,
  bool merged,
  Network network,

  /// The photos this row draws as one stack, oldest first (#399). Only the
  /// stack's newest photo has it, so what sits under the stack (delivery,
  /// readers, the face) is that of the last message, as for any run.
  IList<Event>? stack,

  /// How many replies the thread has, on the row that starts them: the one
  /// under the thread's root (#236).
  int? startsReplies,

  /// An earlier photo of a stack: the newest photo's row draws it, and
  /// this row takes no room.
  bool folded,
});

/// Every row of a person's merged timeline, by key (#291). It combines the
/// snapshot's derived maps with the view state, so a jump's flash
/// reuses the maps and changes only the rows it touches.
@riverpod
IMap<RowKey, TimelineRow> timelineRows(
  Ref ref,
  LoomSession session,
  String personId, {
  ISet<String>? rooms,
  ThreadRef? thread,
}) {
  final Contact? person = ref
      .watch(contactsProvider(session))
      .value
      ?.where((p) => p.id == personId)
      .firstOrNull;
  if (person == null) return const IMapConst({});
  // A thread is on one of them.
  final IList<Endpoint> routes = person.routes
      .where((r) => thread == null || r.roomId == thread.room)
      .toIList();
  final RowKey? flash = ref.watch(
    timelineViewProvider(
      session,
      personId,
      thread: thread,
    ).select((v) => v.flash),
  );
  final NewLine? newLine = ref.watch(
    timelineViewProvider(
      session,
      personId,
      thread: thread,
    ).select((v) => v.newLine),
  );
  final List<Event> list = ref
      .watch(
        historyListProvider(session, personId, rooms: rooms, thread: thread),
      )
      .unlockView;
  final TimelineReaders readers = ref.watch(
    timelineReadersProvider(session, personId, rooms: rooms, thread: thread),
  );
  final IMap<RowKey, RowReply> replies = ref.watch(
    replyLinesProvider(session, personId, rooms: rooms, thread: thread),
  );
  // Only the person's rooms' reaction support, so another room's
  // update (a message elsewhere, its unread count) keeps every row.
  final Set<String> ids = {
    for (final r in routes) r.roomId,
    for (final e in list) e.roomId,
  };
  final IMap<String, bool> reactions = ref.watch(
    roomMapProvider(session).select(
      (all) => IMap({
        for (final id in ids)
          if (all.value?[id] case final room?) id: room.reactions,
      }),
    ),
  );
  final ISet<String> groups = ref.watch(
    addressBookProvider(session).select((book) => book.groupRooms),
  );
  final bool group = routes.any((r) => groups.contains(r.roomId));
  final EventAnnotations? annotations = session is EventAnnotations
      ? session as EventAnnotations
      : null;
  RowFooter footer(Event e) {
    final (String, String) key = (e.roomId, e.id);
    final bool read = readers.at[key]?.isNotEmpty ?? false;
    final bool isGroupRoom = groups.contains(e.roomId);
    final bool delivery =
        (e.delivery != Delivery.received &&
            (e.delivery == Delivery.queued ||
                e.delivery == Delivery.failed ||
                (read && (group || key == readers.last)))) ||
        (e.delivery == Delivery.received && isGroupRoom && read);
    final TapbackEntry? retry = tapbacksOf(e)
        .where(
          (t) =>
              t.mine && (t.step?.step == "failed" || (t.step?.retry ?? false)),
        )
        .firstOrNull;
    return (
      delivery: delivery,
      retry: retry == null ? null : (on: e, reaction: retry),
    );
  }

  // What sits under a stack of photos is what would sit under any of them:
  // the earlier ones take no room, so a "Sending…" or a read face of theirs
  // shows under the stack.
  RowFooter stackFooter(Iterable<Event> photos) {
    final List<RowFooter> each = photos.map(footer).toList();
    return (
      delivery: each.any((f) => f.delivery),
      // The newest photo's first, and then what is left.
      retry: each.reversed.map((f) => f.retry).nonNulls.firstOrNull,
    );
  }

  // The chat's own count has the replies still to be loaded.
  final int replyCount = thread == null
      ? 0
      : ref.watch(
              timelineProvider(session, thread.room).select(
                (chat) => chat.value
                    ?.where((e) => e.eventId == thread.root)
                    .firstOrNull
                    ?.thread
                    ?.count,
              ),
            ) ??
            list
                .where((e) => e.eventId != thread.root && e.delivery != .system)
                .length;
  // Each stacked photo's index to where its stack starts and how many
  // photos it holds.
  final Map<int, (int, int)> stacks = {
    for (final MapEntry(key: first, value: count) in photoStacks(list).entries)
      for (var at = first; at < first + count; at++) at: (first, count),
  };
  return IMap({
    for (final (i, e) in list.indexed)
      (e.roomId, e.id): () {
        final (String, String) key = (e.roomId, e.id);
        final (int, int)? stack = stacks[i];
        final bool leads = stack != null && i == stack.$1 + stack.$2 - 1;
        final IList<Event>? members = leads
            ? list.sublist(stack.$1, i + 1).toIList()
            : null;
        // A stack stands where its first photo does: what is above it is
        // what is above that photo.
        final int from = leads ? stack.$1 : i;
        final Event? prev = from > 0 ? list[from - 1] : null;
        // The message above may itself be a stack.
        final (int, int)? prevStack = stacks[from - 1];
        // An earlier photo of a stack draws nothing, so it has none.
        final RowReply? reply = replies[key];
        return (
          event: e,
          prev: prev,
          next: i + 1 < list.length ? list[i + 1] : null,
          below: members == null ? footer(e) : stackFooter(members),
          above: prev == null
              ? null
              : prevStack == null
              ? footer(prev)
              : stackFooter(list.sublist(prevStack.$1, from)),
          line: reply?.line ?? (into: null, onward: null, loop: false),
          original: reply?.original,
          originalOlder: reply?.originalOlder ?? false,
          // A stack shows the faces of whoever stopped reading at any of
          // its photos, since the earlier photos have no row of their own.
          readers: members == null
              ? readers.at[key] ?? const IListConst<RowReader>([])
              : [for (final m in members) ...?readers.at[(m.roomId, m.id)]]
                    .toIList(),
          read: annotations?.readTime(e.roomId, e.id) ?? e.readAt,
          flash:
              flash == key ||
              (members?.any((m) => flash == (m.roomId, m.id)) ?? false),
          // A stack takes the line of any of its photos: the earlier ones
          // have no row to draw it above.
          newLine:
              newLine != null &&
                  (newLine.above == key ||
                      (members?.any((m) => newLine.above == (m.roomId, m.id)) ??
                          false))
              ? newLine
              : null,
          group: group,
          groupRoom: groups.contains(e.roomId),
          reactions: reactions[e.roomId],
          merged: (rooms?.length ?? routes.length) > 1,
          network: routes
              .firstWhere(
                (r) => r.roomId == e.roomId,
                orElse: () => person.routes.first,
              )
              .network,
          startsReplies: thread != null && prev?.eventId == thread.root
              ? replyCount
              : null,
          stack: members,
          folded: stack != null && !leads,
        );
      }(),
  });
}

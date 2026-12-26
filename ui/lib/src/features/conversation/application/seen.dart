import "dart:math" as math;

import "../../session/domain/session.dart";

/// The latest reply of a thread, when somebody else sent it.
typedef ThreadNews = ({ThreadRef thread, int ts});

/// The latest replies by others in the threads under [events].
Iterable<ThreadNews> threadNews(Iterable<Event> events, String me) sync* {
  for (final e in events) {
    final ThreadReply? reply = e.thread?.latest;
    final String? root = e.eventId;
    if (reply == null || root == null || reply.sender == me) continue;
    yield (thread: (room: e.roomId, root: root), ts: reply.ts.toInt());
  }
}

/// How far each chat and thread of a session has been seen here (#236), which
/// an open chat and the threads opened from it share.
///
/// The rule, as docs/threads.md has it: a chat counts as read once everything
/// in it was seen, its own messages and the latest reply of each of its
/// threads. Opening a thread sees that thread and nothing else.
class SeenUpTo {
  factory of(LoomSession session) => _of[session] ??= SeenUpTo._();
  new _();
  static final _of = Expando<SeenUpTo>();

  final _chats = <String, ({int to, String? last})>{};
  final _threads = <ThreadRef, int>{};

  /// [room] was read up to the time [to]. [last] is its newest message from
  /// somebody else then.
  void readChat(String room, int to, String? last) =>
      _chats[room] = (to: math.max(to, _chats[room]?.to ?? 0), last: last);

  void seeThread(ThreadRef thread, int ts) =>
      _threads[thread] = math.max(ts, _threads[thread] ?? 0);

  /// Whether the reply itself was, and not only the chat marked read.
  bool sawReply(ThreadNews news) => news.ts <= (_threads[news.thread] ?? 0);

  bool saw(ThreadNews news) =>
      sawReply(news) || news.ts <= (_chats[news.thread.room]?.to ?? 0);

  /// The time to mark [room] read up to now that all of it was seen. Null
  /// while something was not, or nothing came in since it was last read.
  int? unmarked(String room, Iterable<Event> events, String me) {
    final ({int to, String? last})? read = _chats[room];
    if (read == null) return null;
    final List<Event> here = events.where((e) => e.roomId == room).toList();
    final int at = read.last == null
        ? -1
        : here.lastIndexWhere((e) => (e.eventId ?? e.id) == read.last);
    for (final Event e in here.skip(at + 1)) {
      // By place where the last one read is still here, else by time.
      if (e.delivery == Delivery.received &&
          (at >= 0 || e.time.millisecondsSinceEpoch > read.to)) {
        return null;
      }
    }
    final List<ThreadNews> news = threadNews(here, me).toList();
    if (!news.every(saw)) return null;
    final int newest = news.fold(0, (ts, n) => math.max(ts, n.ts));
    return newest > read.to ? newest : null;
  }
}

/// The newest message of [room] in [events] from somebody else.
String? lastReceived(List<Event> events, String room) {
  final int at = events.lastIndexWhere(
    (e) => e.roomId == room && e.delivery == Delivery.received,
  );
  return at < 0 ? null : events[at].eventId ?? events[at].id;
}

/// When the newest thing in [room] was sent, replies in threads included.
int newestIn(Iterable<Event> events, String room, String me) => [
  for (final e in events)
    if (e.roomId == room) e.time.millisecondsSinceEpoch,
  for (final n in threadNews(events, me))
    if (n.thread.room == room) n.ts,
].fold(0, math.max);

/// Up to when [room] was read as its chat opened with [unread] new messages:
/// by the account's [marker] when that says, or else by counting back over
/// messages and threads alike.
int readAtOpening(
  List<Event> events,
  String room,
  String me, {
  required int unread,
  ReadMarker? marker,
}) {
  if (unread <= 0) return newestIn(events, room, me);
  if (marker != null) {
    for (final e in events) {
      if (e.roomId != room) continue;
      if (e.eventId == marker.eventId) return e.time.millisecondsSinceEpoch;
      if (e.thread?.latest case final reply?
          when reply.eventId == marker.eventId) {
        return reply.ts.toInt();
      }
    }
    if (marker.time case final time?) return time.millisecondsSinceEpoch;
  }
  final List<int> times = [
    for (final e in events)
      if (e.roomId == room && e.delivery == Delivery.received)
        e.time.millisecondsSinceEpoch,
    for (final n in threadNews(events, me))
      if (n.thread.room == room) n.ts,
  ]..sort((a, b) => b.compareTo(a));
  return times.length > unread ? times[unread] : (times.lastOrNull ?? 1) - 1;
}

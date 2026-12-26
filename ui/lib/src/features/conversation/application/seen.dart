import "dart:math" as math;

import "../../session/domain/session.dart";

/// The latest reply of a thread, when somebody else sent it: its event ID and
/// time, and how many replies the thread has with it.
typedef ThreadNews = ({ThreadRef thread, String id, int ts, int count});

/// The latest replies by others in the threads under [events].
Iterable<ThreadNews> threadNews(Iterable<Event> events, String me) sync* {
  for (final e in events) {
    final ThreadNews? news = _latest(e);
    if (news != null && e.thread!.latest!.sender != me) yield news;
  }
}

/// The latest reply in the thread under [e], whoever sent it.
ThreadNews? _latest(Event e) {
  final ThreadSummary? thread = e.thread;
  final ThreadReply? reply = thread?.latest;
  final String? root = e.eventId;
  if (thread == null || reply == null || root == null) return null;
  final int ts = reply.ts.toInt();
  return (
    thread: (room: e.roomId, root: root),
    id: reply.eventId ?? "$ts",
    ts: ts,
    count: thread.count,
  );
}

/// What was looked at of one thread: the replies by ID, the newest of their
/// times, and how many the thread had.
class _Look {
  final ids = <String>{};
  int ts = 0;
  int count = 0;

  void add(ThreadNews news) {
    ids.add(news.id);
    ts = math.max(ts, news.ts);
    count = news.count;
  }

  /// A reply can come late with an earlier time than one that was seen, so
  /// its ID tells. An older one is the latest again after the one behind it
  /// was deleted, and then the thread has no more replies than before.
  bool has(ThreadNews news) =>
      ids.contains(news.id) || news.ts <= ts && news.count <= count;

  _Look copy() => _Look()
    ..ids.addAll(ids)
    ..ts = ts
    ..count = count;
}

/// Where a chat was at one time: [last] is its newest message from somebody
/// else, [to] when its newest message or reply was sent.
class _Mark {
  new(this.to, this.last);
  int to;
  String? last;
  final threads = <String, _Look>{};

  _Mark copy() => _Mark(to, last)
    ..threads.addAll(threads.map((root, look) => MapEntry(root, look.copy())));

  /// Notes the threads under [events] as they are.
  void note(Iterable<Event> events) {
    for (final e in events) {
      final String? root = e.eventId;
      if (root == null) continue;
      if (_latest(e) case final news?) {
        (threads[root] ??= _Look()).add(news);
      } else if (e.thread == null) {
        // The first reply here is new, whatever its time. A thread whose
        // latest reply isn't known yet says nothing.
        (threads[root] ??= _Look()).count = 0;
      }
    }
  }

  /// By time only for a thread whose message was not loaded then.
  bool has(ThreadNews news) =>
      threads[news.thread.root]?.has(news) ?? news.ts <= to;
}

/// How far each chat and thread of a session has been seen here (#236), which
/// an open chat and the threads opened from it share.
///
/// The rule, as docs/threads.md has it: a chat counts as read once everything
/// in it was seen, its own messages and the latest reply of each of its
/// threads. Opening a thread sees that thread and nothing else. What was seen
/// under Ghost Mode is kept apart: it is not told of again, and it never
/// counts as seen because something else was read.
class SeenUpTo {
  factory of(LoomSession session) => _of[session] ??= SeenUpTo._();
  new _();
  static final _of = Expando<SeenUpTo>();

  final _read = <String, _Mark>{};
  final _threads = <ThreadRef, _Look>{};

  /// The chats looked at under Ghost Mode, as they were then, and the
  /// threads. A chat is null when only a thread of it was looked at and it
  /// isn't known how far the chat had been read.
  final _peeked = <String, _Mark?>{};
  final _peekedThreads = <ThreadRef, _Look>{};

  static List<Event> _in(String room, Iterable<Event> events) =>
      events.where((e) => e.roomId == room).toList();

  /// [room] was found read up to the time [to] as its chat opened: [all] of
  /// it, or what is no later.
  void openChat(
    String room,
    int to,
    Iterable<Event> events, {
    required bool all,
  }) {
    final List<Event> here = _in(room, events);
    final bool read = here
        .where((e) => e.delivery == Delivery.received)
        .every((e) => e.time.millisecondsSinceEpoch <= to);
    final _Mark mark = _read[room] ??= _Mark(to, null);
    mark
      ..to = math.max(to, mark.to)
      ..last = read ? lastReceived(here, room) : null
      ..note(
        here.where((e) {
          if (all) return true;
          final ThreadNews? news = _latest(e);
          if (news == null) return !mark.threads.containsKey(e.eventId);
          final _Look? look = mark.threads[e.eventId];
          return news.ts <= to && (look == null || news.ts > look.ts);
        }),
      );
  }

  /// [room] was marked read with [events] in it.
  void readChat(String room, List<Event> events, String me) {
    final int to = newestIn(events, room, me);
    final _Mark mark = _read[room] ??= _Mark(to, null);
    mark
      ..to = math.max(to, mark.to)
      ..last = lastReceived(events, room)
      ..note(_in(room, events));
  }

  /// Keeps up with threads that lose replies: a late one can bring the count
  /// back to what it was.
  void follow(Iterable<Event> events) {
    for (final e in events) {
      final String? root = e.eventId;
      if (root == null) continue;
      final ThreadRef thread = (room: e.roomId, root: root);
      final ThreadNews? news = _latest(e);
      for (final _Look look in [
        ?_threads[thread],
        ?_peekedThreads[thread],
        ?_read[e.roomId]?.threads[root],
        ?_peeked[e.roomId]?.threads[root],
      ]) {
        if (e.thread == null) {
          look.count = 0;
        } else if (news != null && look.has(news)) {
          look.add(news);
        }
      }
    }
  }

  void seeThread(ThreadNews news) =>
      (_threads[news.thread] ??= _Look()).add(news);

  /// [thread]'s own page showed its [replies], and the chat's summary of it is
  /// [news]. With [peek] that was under Ghost Mode.
  void seeReplies(
    ThreadRef thread,
    Iterable<Event> replies,
    ThreadNews? news, {
    required bool peek,
  }) {
    final Map<ThreadRef, _Look> looks = peek ? _peekedThreads : _threads;
    final _Look look = looks[thread] ??= _Look();
    for (final e in replies) {
      look
        ..ids.add(e.eventId ?? e.id)
        ..ts = math.max(look.ts, e.time.millisecondsSinceEpoch);
    }
    if (news != null && look.ids.contains(news.id)) look.count = news.count;
    peek ? _peekIn(thread.room) : _peekedThreads.remove(thread);
  }

  /// Whether the reply itself was seen, and not only the chat marked read.
  bool sawReply(ThreadNews news) => _threads[news.thread]?.has(news) ?? false;

  /// Whether [news] was there when its chat was last read.
  bool readWithChat(ThreadNews news) =>
      _read[news.thread.room]?.has(news) ?? false;

  bool saw(ThreadNews news) => sawReply(news) || readWithChat(news);

  // Ghost Mode.

  /// The chat [room] was looked at under Ghost Mode.
  void peekChat(String room, List<Event> events, String me) =>
      _peeked[room] = _Mark(
        newestIn(events, room, me),
        lastReceived(events, room),
      )..note(_in(room, events));

  void peekThread(ThreadNews news) {
    (_peekedThreads[news.thread] ??= _Look()).add(news);
    _peekIn(news.thread.room);
  }

  /// Only a thread of [room] was looked at: the chat is as it was last read.
  void _peekIn(String room) => _peeked.putIfAbsent(room, () {
    final _Mark? read = _read[room];
    return read?.last == null ? null : read!.copy();
  });

  bool peekedReply(ThreadNews news) =>
      _peekedThreads[news.thread]?.has(news) ?? false;

  bool peeked(String room) => _peeked.containsKey(room);

  /// Whether something came in since [room] was looked at under Ghost Mode
  /// that wasn't seen in a thread of its own.
  bool fresh(String room, List<Event> events, String me) {
    if (!_peeked.containsKey(room)) return false;
    final _Mark? mark = _peeked[room];
    if (mark == null) {
      // All that is there now was there: only what comes later is new.
      peekChat(room, events, me);
      return false;
    }
    final String? last = lastReceived(events, room);
    return last != null && last != mark.last ||
        threadNews(
          _in(room, events),
          me,
        ).any((n) => !mark.has(n) && !sawReply(n) && !peekedReply(n));
  }

  /// [room] may be read as if Ghost Mode had never covered it.
  void release(String room) {
    _peeked.remove(room);
    _peekedThreads.removeWhere((thread, _) => thread.room == room);
  }

  /// Whether [room] can be marked read now that all of it was seen. False
  /// while something was not, or nothing came in since it was last read.
  bool unmarked(String room, Iterable<Event> events, String me) {
    final _Mark? read = _read[room];
    if (read == null) return false;
    final List<Event> here = _in(room, events);
    final int at = read.last == null
        ? -1
        : here.lastIndexWhere((e) => (e.eventId ?? e.id) == read.last);
    for (final Event e in here.skip(at + 1)) {
      // By place where the last one read is still here, else by time.
      if (e.delivery == Delivery.received &&
          (at >= 0 || e.time.millisecondsSinceEpoch > read.to)) {
        return false;
      }
    }
    final List<ThreadNews> news = threadNews(here, me).toList();
    return news.every(saw) && !news.every(readWithChat);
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

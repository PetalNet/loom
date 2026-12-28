import "dart:async";

import "package:clock/clock.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart" show mapEquals;
import "package:flutter/widgets.dart";
import "package:hooks_riverpod/hooks_riverpod.dart"
    show ProviderListenableSelect;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../ghost/ghost_store.dart";
import "../../inbox/application/room_reads.dart";
import "../../networks/chat_adapter.dart";
import "../../networks/registry.dart";
import "../../push/data/web_notify.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "chat.dart";
import "history.dart";
import "new_messages.dart";
import "seen.dart";
import "timeline.dart";

part "receipts.g.dart";

/// What an open chat tells of what is new in it: the threads with a reply
/// that came in where nobody saw it, the latest last, and up to when each room
/// had been read as the chat opened, once that is known.
typedef Unseen = ({IList<ThreadRef> threads, IMap<String, int> opened});

/// Marks what the open chat shows as read, once someone can see it: the chat
/// is in front, at its newest message, in an app that is too.
///
/// A thread sends receipts of its own (#236), and the chat counts its replies
/// as unread too. [SeenUpTo] has the one rule for when each is read.
@Riverpod(dependencies: [currentChat, shownTimeline, chatFailing, NewMessages])
class Receipts extends _$Receipts {
  bool _current = false;
  bool _newest = true;
  late SeenUpTo _seen;

  /// The unread count of each room as the chat opened, until how far it was
  /// read then is worked out.
  final _unread = <String, int>{};
  final _counted = <String>{};

  /// Rooms of a merged chat whose unread messages have not all been in it: how
  /// many there were as it opened, and when the newest of them was sent. The
  /// chat holds older history back (#518), and a receipt for a room's newest
  /// message would read what is held back with it.
  final _owed = <String, ({int unread, int upTo})>{};

  /// Those of them that have been in the chat.
  final _listed = <String, Set<String>>{};

  /// The account's read markers from then. Null until they are here.
  Map<String, ReadMarker>? _markers;

  /// The threads told of, and the ID of the reply that did it.
  Map<ThreadRef, String> _cue = {};

  /// Those that were on screen before this frame.
  Map<ThreadRef, String> _told = {};

  bool Function(ThreadRef thread)? _summaryShows;

  /// Takes how to tell whether a thread's summary is on screen.
  // ignore: use_setters_to_change_properties
  void watchSummaries(bool Function(ThreadRef thread) shows) =>
      _summaryShows = shows;

  @override
  Unseen build() {
    final LoomSession session = ref.read(currentSessionProvider);
    final (:Contact person, room: _, :ThreadRef? thread) = ref.read(
      currentChatProvider,
    );
    _seen = SeenUpTo.of(session);
    ref
      ..listen(newMessagesProvider, (_, _) {})
      ..listen(shownTimelineProvider, (_, shown) {
        if (thread == null) {
          _seen.follow(shown.loaded);
          _list(shown.events);
        }
        _schedule();
      })
      // Receipts that failed or waited go out once the connection is back.
      ..listen(chatFailingProvider, (was, failing) {
        if ((was ?? false) && !failing) _schedule();
      });
    if (thread != null) {
      // What the chat has of this thread can come after the thread has it.
      ref.listen(timelineProvider(session, thread.room), (_, chat) {
        _seen.follow(chat.value ?? const IListConst([]));
        _schedule();
      }, onError: (_, _) {});
    } else {
      // A notification can open a chat before the rooms are here.
      ref
        ..listen(roomMapProvider(session), (_, _) => _count())
        // A room can be added to the person while the chat is open.
        ..listen(currentChatProvider, (_, _) => _count());
      for (final Endpoint r in person.routes) {
        // Opened again, the chat is read as any other.
        _seen.release(r.roomId);
      }
      _count();
      // A merged chat can reach a room's start with fewer messages there
      // than were counted unread.
      ref.listen(
        historyReachProvider(session, person.id).select((r) => r.atStart),
        (_, _) => _schedule(),
      );
      unawaited(_loadMarkers());
    }
    final lifecycle = AppLifecycleListener(onResume: _schedule);
    ref.onDispose(() {
      lifecycle.dispose();
      _retry?.cancel();
    });
    _schedule();
    return (threads: const IListConst([]), opened: const IMapConst({}));
  }

  /// Takes down how much is unread in the rooms not counted yet.
  void _count() {
    final LoomSession session = ref.read(currentSessionProvider);
    final AsyncValue<Map<String, RoomSummary>> rooms = ref.read(
      roomMapProvider(session),
    );
    if (!rooms.hasValue && !rooms.hasError) return;
    final Map<String, PendingRead> pending = ref.read(
      roomReadsProvider(session),
    );
    var added = false;
    for (final Endpoint r in ref.read(currentChatProvider).person.routes) {
      if (!_counted.add(r.roomId)) continue;
      added = true;
      final RoomSummary? room = rooms.value?[r.roomId];
      final int unread = pending.containsKey(r.roomId)
          ? 0
          : room?.unread.toInt() ?? 0;
      _unread[r.roomId] = unread;
      if (unread > 0) {
        _owed[r.roomId] = (
          unread: unread,
          upTo: room?.lastTs?.toInt() ?? clock.now().millisecondsSinceEpoch,
        );
      }
    }
    if (added) _schedule();
  }

  /// Notes which of the unread are among [shown]. A room owes nothing once
  /// they have all been there, or what was read before them has.
  void _list(IList<Event> shown) {
    if (_owed.isEmpty) return;
    for (final e in shown) {
      final ({int unread, int upTo})? owed = _owed[e.roomId];
      if (owed == null) continue;
      final int time = e.time.millisecondsSinceEpoch;
      final int? read = state.opened[e.roomId];
      if (read != null && time <= read) {
        _owed.remove(e.roomId);
      } else if (e.delivery == Delivery.received && time <= owed.upTo) {
        final Set<String> here = _listed.putIfAbsent(e.roomId, () => {})
          ..add(e.eventId ?? e.id);
        if (here.length >= owed.unread) _owed.remove(e.roomId);
      }
    }
  }

  /// Whether [room] still has unread messages that may be held back. At its
  /// start, with all it has [listed], there are none.
  bool _owes(String room, IList<Event> listed, List<Event> loaded) {
    if (!_owed.containsKey(room)) return false;
    final LoomSession session = ref.read(currentSessionProvider);
    final String person = ref.read(currentChatProvider).person.id;
    int of(Iterable<Event> events) =>
        events.where((e) => e.roomId == room).length;
    if (!ref
            .read(historyReachProvider(session, person))
            .atStart
            .contains(room) ||
        of(listed) != of(loaded)) {
      return true;
    }
    _owed.remove(room);
    return false;
  }

  Future<void> _loadMarkers() async {
    var markers = const <String, ReadMarker>{};
    try {
      markers = await ref.read(newMessagesProvider.future);
    } on Object {
      // Counted back instead.
    }
    if (!ref.mounted) return;
    _markers = markers;
    _schedule();
  }

  /// The chat came to the front ([current]) or went behind another page, or
  /// scrolled to its [newest] message or away. Coming back sends the
  /// receipts held meanwhile.
  void look({bool? current, bool? newest}) {
    final bool back =
        (current ?? false) && !_current || (newest ?? false) && !_newest;
    _current = current ?? _current;
    _newest = newest ?? _newest;
    // Scrolling can bring a thread that was told of into view.
    if (back || _cue.isNotEmpty) _schedule();
  }

  /// Newest event per room this device sent a read receipt for.
  final _readUpTo = <String, String>{};
  final _reading = <String>{};
  final _tries = <String, int>{};
  Timer? _retry;
  bool _scheduled = false;

  /// Set in a thread looked at while Ghost Mode covered it, to the newest
  /// incoming reply then. Turning Ghost Mode off never reads it
  /// retroactively; a new incoming reply, or opening it again, does.
  /// [SeenUpTo] has the same of the chat, for its threads to know.
  ({String? id})? _peeked;

  // The initial snapshot can be a disk cache. Wait for the frame so that
  // background tabs, covered routes and history readers never send a receipt.
  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!ref.mounted || !_current || tabInBackground) return;
      final AppLifecycleState? state = WidgetsBinding.instance.lifecycleState;
      if (state != null && state != AppLifecycleState.resumed) return;
      _look();
      if (_newest) _send();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Notes what is on screen, and which threads have to be told of.
  void _look() {
    final LoomSession session = ref.read(currentSessionProvider);
    final String me = session.userId();
    final List<Event> events = ref
        .read(shownTimelineProvider)
        .loaded
        .unlockView;
    final GhostController ghost = ref.read(ghostProvider(session));
    if (ref.read(currentChatProvider).thread case final thread?) {
      if (!_newest || events.isEmpty) return;
      final String? id = lastReceived(events, thread.room);
      final ({String? id})? before = _peeked;
      if (ghost.isRoomProtected(thread.room)) {
        _peeked = (id: id);
      } else if (id != null && id != before?.id) {
        _peeked = null;
      }
      _seen.seeReplies(
        thread,
        events,
        threadNews(
          _chatOf(session, thread.room),
          me,
        ).where((n) => n.thread == thread).firstOrNull,
        peek: _peeked != null,
      );
      return;
    }
    _open(events, me);
    for (final String room in state.opened.keys) {
      if (!ghost.isRoomProtected(room) && _seen.fresh(room, events, me)) {
        _seen.release(room);
      }
    }
    _told = _cue;
    final cue = <ThreadRef, ThreadNews>{};
    for (final ThreadNews n in threadNews(events, me)) {
      if (!state.opened.containsKey(n.thread.room)) continue;
      // Told of, it stays until it is seen itself.
      final bool seen = _cue.containsKey(n.thread)
          ? _seen.sawReply(n)
          : _seen.saw(n);
      if (seen || _seen.peekedReply(n)) continue;
      if (_summaryShows?.call(n.thread) ?? false) {
        ghost.isRoomProtected(n.thread.room)
            ? _seen.peekThread(n)
            : _seen.seeThread(n);
      } else {
        cue[n.thread] = n;
      }
    }
    final Map<ThreadRef, String> told = cue.map((k, n) => MapEntry(k, n.id));
    if (mapEquals(told, _cue)) return;
    _cue = told;
    final List<ThreadRef> latest = cue.keys.toList()
      ..sort((a, b) => cue[a]!.ts.compareTo(cue[b]!.ts));
    state = (threads: latest.lockUnsafe, opened: state.opened);
    // It is on screen from the next frame.
    _schedule();
  }

  /// Works out how far each room had been read as the chat opened, once its
  /// messages and the account's markers are here.
  void _open(List<Event> events, String me) {
    final Map<String, ReadMarker>? markers = _markers;
    if (markers == null) return;
    for (final MapEntry(key: room, value: unread) in {..._unread}.entries) {
      if (!events.any((e) => e.roomId == room)) continue;
      _unread.remove(room);
      final int to = readAtOpening(
        events,
        room,
        me,
        unread: unread,
        marker: markers[room],
      );
      state = (threads: state.threads, opened: state.opened.add(room, to));
      _seen.openChat(room, to, events, all: unread <= 0);
    }
  }

  /// What the chat [room] holds, for a thread of it.
  List<Event> _chatOf(LoomSession session, String room) =>
      ref.read(timelineProvider(session, room)).value?.unlockView ?? const [];

  void _send() {
    final LoomSession session = ref.read(currentSessionProvider);
    final (:Contact person, room: _, :ThreadRef? thread) = ref.read(
      currentChatProvider,
    );
    final (
      rooms: ISet<String>? shown,
      events: IList<Event> listed,
      loaded: IList<Event> events,
    ) = ref.read(shownTimelineProvider);
    // With one network's room showing, nothing of it is held back.
    final bool merged =
        thread == null &&
        person.routes.length > 1 &&
        (shown == null || shown.length > 1);
    if (thread == null) _list(listed);
    final Control policy = ref.read(controlProvider(session));
    final GhostController ghost = ref.read(ghostProvider(session));
    final String me = session.userId();
    final List<Event> all = events.unlockView;
    // The newest message of each room. A chat's threads are told apart by
    // SeenUpTo: a reply can come late, and then isn't the newest.
    final newest = <String, String>{};
    for (final Event e in all.reversed) {
      newest.putIfAbsent(e.roomId, () => e.eventId ?? e.id);
      if (newest.length == person.routes.length) break;
    }
    // Rooms with a reply in a thread that nobody can have seen yet, and those
    // with one that came in since they were read.
    final unseen = <String>{};
    final behind = <String>{};
    if (thread == null) {
      for (final ThreadNews n in threadNews(all, me)) {
        if (!state.opened.containsKey(n.thread.room) ||
            !_seen.saw(n) && _told[n.thread] != n.id) {
          unseen.add(n.thread.room);
        }
        if (!_seen.readWithChat(n)) behind.add(n.thread.room);
      }
    }
    for (final Endpoint route in person.routes) {
      final String room = route.roomId;
      if (shown != null && !shown.contains(room)) continue;
      if (ghost.isRoomProtected(room)) {
        if (thread == null) _seen.peekChat(room, all, me);
        policy.record(room, "Skipped · Ghost Mode");
        continue;
      }
      if (thread != null ? _peeked != null : _seen.peeked(room)) {
        // Read all the same once nothing in it was seen under Ghost Mode
        // alone.
        if (thread != null || !_seen.unmarked(room, all, me)) {
          policy.record(room, "Waiting for a new incoming message");
          continue;
        }
        _seen.release(room);
      }
      if (unseen.contains(room)) continue;
      // Not counted yet, it may have unread messages that are held back.
      if (merged && (!_counted.contains(room) || _owes(room, listed, all))) {
        continue;
      }
      final String? id = newest[room];
      if (id == null) continue;
      if (id != _readUpTo[room] || behind.contains(room)) {
        if (!_reading.add(room)) continue;
        unawaited(
          _acknowledge(room, () async {
            if (thread == null) {
              await _markChat(session, room, all, me);
            } else {
              final ChatAdapter chat = ref
                  .read(networkRegistryProvider(session))
                  .chatIn(room, thread.root);
              await (chat as ThreadAdapter).markRead(
                room,
                private: policy.value(
                  "privateReceipts",
                  false,
                  scope: roomScope(room),
                ),
              );
            }
            if (ref.mounted) _readUpTo[room] = id;
          }),
        );
      } else if (thread != null) {
        // With the thread read, the chat may be too.
        final List<Event> chat = _chatOf(session, room);
        if (!_seen.unmarked(room, chat, me) || !_reading.add(room)) continue;
        unawaited(_acknowledge(room, () => _markChat(session, room, chat, me)));
      }
    }
  }

  Future<void> _markChat(
    LoomSession session,
    String room,
    List<Event> events,
    String me,
  ) async {
    await ref.read(roomReadsProvider(session).notifier).mark(room);
    _seen.readChat(room, events, me);
  }

  Future<void> _acknowledge(String room, Future<void> Function() mark) async {
    try {
      // The "New" line is drawn from where the marker was before this moves
      // it.
      await ref.read(newMessagesProvider.future);
      if (!ref.mounted) return;
      await mark();
      if (!ref.mounted) return;
      _tries.remove(room);
      // A second message may have arrived while the first was in flight.
      _schedule();
    } on Object {
      if (!ref.mounted) return;
      final int tries = _tries.update(room, (n) => n + 1, ifAbsent: () => 1);
      if (tries <= 3 && !(_retry?.isActive ?? false)) {
        _retry = Timer(Duration(seconds: 1 << (tries - 1)), _schedule);
      }
    } finally {
      _reading.remove(room);
    }
  }
}

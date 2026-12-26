import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart" show mapEquals;
import "package:flutter/widgets.dart";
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
import "new_messages.dart";
import "seen.dart";
import "timeline.dart";

part "receipts.g.dart";

/// An event, and when it was sent.
typedef _Mark = ({String id, int ts});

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
  bool _counted = false;

  /// The account's read markers from then. Null until they are here.
  Map<String, ReadMarker>? _markers;

  /// The threads told of, and the time of the reply that did it.
  Map<ThreadRef, int> _cue = {};

  /// Those that were on screen before this frame.
  Map<ThreadRef, int> _told = {};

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
      ..listen(shownTimelineProvider, (_, _) => _schedule())
      // Receipts that failed or waited go out once the connection is back.
      ..listen(chatFailingProvider, (was, failing) {
        if ((was ?? false) && !failing) _schedule();
      });
    if (thread != null) {
      // What the chat has of this thread can come after the thread has it.
      ref.listen(
        timelineProvider(session, thread.room),
        (_, _) => _schedule(),
        onError: (_, _) {},
      );
    } else {
      // A notification can open a chat before the rooms are here.
      ref.listen(roomMapProvider(session), (_, rooms) {
        if (_counted || !rooms.hasValue && !rooms.hasError) return;
        _counted = true;
        final Map<String, PendingRead> pending = ref.read(
          roomReadsProvider(session),
        );
        for (final Endpoint r in person.routes) {
          _unread[r.roomId] = pending.containsKey(r.roomId)
              ? 0
              : rooms.value?[r.roomId]?.unread.toInt() ?? 0;
        }
        _schedule();
      }, fireImmediately: true);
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

  /// Rooms looked at while Ghost Mode covered them, with the newest incoming
  /// message then. Turning Ghost Mode off never reads them retroactively;
  /// a new incoming message, or opening the chat again, does.
  final _peeked = <String, String?>{};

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
        .events
        .unlockView;
    if (ref.read(currentChatProvider).thread case final thread?) {
      if (_newest && events.isNotEmpty) {
        _seen.seeThread(thread, newestIn(events, thread.room, me));
      }
      return;
    }
    _open(events, me);
    _told = _cue;
    final cue = <ThreadRef, int>{};
    for (final ThreadNews n in threadNews(events, me)) {
      if (!state.opened.containsKey(n.thread.room)) continue;
      // Told of, it stays until it is seen itself.
      final bool seen = _cue.containsKey(n.thread)
          ? _seen.sawReply(n)
          : _seen.saw(n);
      if (seen) continue;
      if (_summaryShows?.call(n.thread) ?? false) {
        _seen.seeThread(n.thread, n.ts);
      } else {
        cue[n.thread] = n.ts;
      }
    }
    if (mapEquals(cue, _cue)) return;
    _cue = cue;
    final List<ThreadRef> latest = cue.keys.toList()
      ..sort((a, b) => cue[a]!.compareTo(cue[b]!));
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
      final String? last = lastReceived(events, room);
      final bool read = events
          .where((e) => e.roomId == room && e.delivery == Delivery.received)
          .every((e) => e.time.millisecondsSinceEpoch <= to);
      _seen.readChat(room, to, read ? last : null);
    }
  }

  void _send() {
    final LoomSession session = ref.read(currentSessionProvider);
    final (:Contact person, room: _, :ThreadRef? thread) = ref.read(
      currentChatProvider,
    );
    final (room: String? shown, :IList<Event> events) = ref.read(
      shownTimelineProvider,
    );
    final Control policy = ref.read(controlProvider(session));
    final GhostController ghost = ref.read(ghostProvider(session));
    final incoming = <String, _Mark>{};
    final newest = <String, _Mark>{};
    final List<Endpoint> routes = person.routes;
    final bool watch =
        _peeked.isNotEmpty ||
        routes.any((r) => ghost.isRoomProtected(r.roomId));
    for (final Event e in events.unlockView.reversed) {
      final _Mark mark = (
        id: e.eventId ?? e.id,
        ts: e.time.millisecondsSinceEpoch,
      );
      newest.putIfAbsent(e.roomId, () => mark);
      if (e.delivery == Delivery.received) {
        incoming.putIfAbsent(e.roomId, () => mark);
      }
      if (newest.length == routes.length &&
          (!watch || incoming.length == routes.length)) {
        break;
      }
    }
    // A reply in a thread shows here as its summary, and is read with the
    // chat, which counts it. By time, so it is the same one whether the chat
    // still shows it by itself or its original has loaded since.
    final String me = session.userId();
    // Rooms with a reply in a thread that nobody can have seen yet.
    final unseen = <String>{};
    for (final e in events) {
      final ThreadReply? reply = e.thread?.latest;
      if (reply == null) continue;
      if (reply.eventId case final id?) {
        final _Mark mark = (id: id, ts: reply.ts.toInt());
        _Mark later(_Mark was) => mark.ts > was.ts ? mark : was;
        newest.update(e.roomId, later, ifAbsent: () => mark);
        if (reply.sender != me) {
          incoming.update(e.roomId, later, ifAbsent: () => mark);
        }
      }
    }
    if (thread == null) {
      for (final ThreadNews n in threadNews(events, me)) {
        if (!state.opened.containsKey(n.thread.room) ||
            !_seen.saw(n) && _told[n.thread] != n.ts) {
          unseen.add(n.thread.room);
        }
      }
    }
    for (final route in routes) {
      final String room = route.roomId;
      if (shown != null && room != shown) continue;
      if (ghost.isRoomProtected(room)) {
        _peeked[room] = incoming[room]?.id;
        policy.record(room, "Skipped · Ghost Mode");
        continue;
      }
      if (_peeked.containsKey(room)) {
        final String? fresh = incoming[room]?.id;
        if (fresh == null || fresh == _peeked[room]) {
          policy.record(room, "Waiting for a new incoming message");
          continue;
        }
        _peeked.remove(room);
      }
      if (unseen.contains(room)) continue;
      final String? id = newest[room]?.id;
      if (id == null) continue;
      if (id != _readUpTo[room]) {
        if (!_reading.add(room)) continue;
        final int to = newestIn(events, room, me);
        final String? last = lastReceived(events.unlockView, room);
        unawaited(
          _acknowledge(room, () async {
            if (thread == null) {
              await _markChat(session, room, to, last);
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
        final List<Event> chat =
            ref.read(timelineProvider(session, room)).value?.unlockView ??
            const [];
        final int? to = _seen.unmarked(room, chat, me);
        if (to == null || !_reading.add(room)) continue;
        final String? last = lastReceived(chat, room);
        unawaited(_acknowledge(room, () => _markChat(session, room, to, last)));
      }
    }
  }

  Future<void> _markChat(
    LoomSession session,
    String room,
    int to,
    String? last,
  ) async {
    await ref.read(roomReadsProvider(session).notifier).mark(room);
    _seen.readChat(room, to, last);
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

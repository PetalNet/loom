import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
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
import "timeline.dart";

part "receipts.g.dart";

/// An event, and when it was sent.
typedef _Mark = ({String id, int ts});

/// Marks what the open chat shows as read, once someone can see it: the chat
/// is in front, at its newest message, in an app that is too.
///
/// A thread sends receipts of its own (#236). The chat counts a thread's
/// replies as unread, so one that arrives in an open thread is read there too,
/// if nothing else was.
@Riverpod(dependencies: [currentChat, shownTimeline, chatFailing, NewMessages])
class Receipts extends _$Receipts {
  bool _current = false;
  bool _newest = true;

  /// The chat's newest message as a thread was opened over it, if the chat was
  /// read then.
  String? _chatRead;

  String? _newestInChat(LoomSession session, String room) =>
      switch (ref.read(timelineProvider(session, room)).value?.lastOrNull) {
        final Event e? => e.eventId ?? e.id,
        null => null,
      };

  @override
  void build() {
    if (ref.read(currentChatProvider).thread?.room case final room?) {
      final LoomSession session = ref.read(currentSessionProvider);
      final RoomSummary? chat = ref.read(roomMapProvider(session)).value?[room];
      if (chat != null && !chat.markedUnread && chat.unread == BigInt.zero ||
          ref.read(roomReadsProvider(session)).containsKey(room)) {
        _chatRead = _newestInChat(session, room);
      }
    }
    ref
      ..listen(newMessagesProvider, (_, _) {})
      ..listen(shownTimelineProvider, (_, _) => _schedule())
      // Receipts that failed or waited go out once the connection is back.
      ..listen(chatFailingProvider, (was, failing) {
        if ((was ?? false) && !failing) _schedule();
      });
    final lifecycle = AppLifecycleListener(onResume: _schedule);
    ref.onDispose(() {
      lifecycle.dispose();
      _retry?.cancel();
    });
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
    if (back) _schedule();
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
      if (!ref.mounted || !_current || !_newest || tabInBackground) return;
      final AppLifecycleState? state = WidgetsBinding.instance.lifecycleState;
      if (state != null && state != AppLifecycleState.resumed) return;
      _send();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _send() {
    final LoomSession session = ref.read(currentSessionProvider);
    final (:Contact person, room: _, thread: _) = ref.read(currentChatProvider);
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
      final String? id = newest[room]?.id;
      if (id == null || id == _readUpTo[room] || !_reading.add(room)) {
        continue;
      }
      unawaited(_acknowledge(session, room, id));
    }
  }

  Future<void> _acknowledge(LoomSession session, String room, String id) async {
    try {
      // The "New" line is drawn from where the marker was before this moves
      // it.
      await ref.read(newMessagesProvider.future);
      if (!ref.mounted) return;
      final RoomReads reads = ref.read(roomReadsProvider(session).notifier);
      if (ref.read(currentChatProvider).thread case final thread?) {
        final ChatAdapter chat = ref
            .read(networkRegistryProvider(session))
            .chatIn(room, thread.root);
        await (chat as ThreadAdapter).markRead(
          room,
          private: ref
              .read(controlProvider(session))
              .value("privateReceipts", false, scope: roomScope(room)),
        );
        if (!ref.mounted) return;
        final bool arrived = _readUpTo.containsKey(room);
        _readUpTo[room] = id;
        if (arrived &&
            _chatRead != null &&
            _chatRead == _newestInChat(session, room)) {
          await reads.mark(room);
        }
      } else {
        await reads.mark(room);
      }
      if (!ref.mounted) return;
      _readUpTo[room] = id;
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

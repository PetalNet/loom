import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/widgets.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../ghost/ghost_store.dart";
import "../../inbox/application/room_reads.dart";
import "../../push/data/web_notify.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "chat.dart";
import "new_messages.dart";

part "receipts.g.dart";

/// Marks what the open chat shows as read, once someone can see it: the chat
/// is in front, at its newest message, in an app that is too.
@Riverpod(dependencies: [currentChat, shownTimeline, chatFailing, NewMessages])
class Receipts extends _$Receipts {
  bool _current = false;
  bool _newest = true;

  @override
  void build() {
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
    final (:Contact person, room: _) = ref.read(currentChatProvider);
    final (room: String? shown, :IList<Event> events) = ref.read(
      shownTimelineProvider,
    );
    final Control policy = ref.read(controlProvider(session));
    final GhostController ghost = ref.read(ghostProvider(session));
    final incoming = <String, String>{};
    final newest = <String, String>{};
    final List<Endpoint> routes = person.routes;
    final bool watch =
        _peeked.isNotEmpty ||
        routes.any((r) => ghost.isRoomProtected(r.roomId));
    for (final Event e in events.unlockView.reversed) {
      newest.putIfAbsent(e.roomId, () => e.eventId ?? e.id);
      if (e.delivery == Delivery.received) {
        incoming.putIfAbsent(e.roomId, () => e.eventId ?? e.id);
      }
      if (newest.length == routes.length &&
          (!watch || incoming.length == routes.length)) {
        break;
      }
    }
    for (final route in routes) {
      final String room = route.roomId;
      if (shown != null && room != shown) continue;
      if (ghost.isRoomProtected(room)) {
        _peeked[room] = incoming[room];
        policy.record(room, "Skipped · Ghost Mode");
        continue;
      }
      if (_peeked.containsKey(room)) {
        final String? fresh = incoming[room];
        if (fresh == null || fresh == _peeked[room]) {
          policy.record(room, "Waiting for a new incoming message");
          continue;
        }
        _peeked.remove(room);
      }
      final String? id = newest[room];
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
      await ref.read(roomReadsProvider(session).notifier).mark(room);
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

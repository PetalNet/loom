import "dart:async";

import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show NotifierProviderFamily;

import "../../../../push.dart";
import "../../session/domain/session.dart";
import "../data/room_list.dart";

final NotifierProviderFamily<RoomReads, Set<String>, LoomSession>
roomReadsProvider = NotifierProvider.autoDispose
    .family<RoomReads, Set<String>, LoomSession>(RoomReads.new);

Future<void> markRoomRead(WidgetRef ref, LoomSession session, String id) =>
    ref.read(roomReadsProvider(session).notifier).mark(id);

void forgetRoomRead(WidgetRef ref, LoomSession session, String id) =>
    ref.read(roomReadsProvider(session).notifier).forget(id);

/// An in-memory override for the exact inbox snapshot being acknowledged.
/// A new message, another device marking unread, a failure or expiry restores
/// the SDK's badge. Never write this speculative state to the offline cache.
class RoomReads extends Notifier<Set<String>> {
  new(this._session);
  final LoomSession _session;
  final _pending = <String, RoomSummary>{};
  final _deadlines = <String, Timer>{};

  @override
  Set<String> build() {
    ref.onDispose(() {
      for (final timer in _deadlines.values) {
        timer.cancel();
      }
    });
    ref.listen(roomListProvider(_session), (_, next) {
      if (_pending.isEmpty || next.value == null) return;
      final rooms = {for (final room in next.requireValue) room.id: room};
      final count = _pending.length;
      _pending.removeWhere((id, before) {
        final room = rooms[id];
        final done =
            room == null ||
            (room.unread == BigInt.zero && !room.markedUnread) ||
            room.lastTs != before.lastTs ||
            room.lastSender != before.lastSender ||
            room.lastMessage != before.lastMessage ||
            room.unread > before.unread ||
            (room.markedUnread && !before.markedUnread);
        if (done) _deadlines.remove(id)?.cancel();
        return done;
      });
      if (_pending.length != count) state = _pending.keys.toSet();
    });
    return const {};
  }

  void forget(String id) {
    _deadlines.remove(id)?.cancel();
    if (_pending.remove(id) != null) state = _pending.keys.toSet();
  }

  Future<void> mark(String id) async {
    final started = DateTime.now().millisecondsSinceEpoch;
    final room = ref
        .read(roomListProvider(_session))
        .value
        ?.where((r) => r.id == id)
        .firstOrNull;
    Timer? deadline;
    if (room != null && (room.unread > BigInt.zero || room.markedUnread)) {
      _deadlines.remove(id)?.cancel();
      _pending[id] = room;
      deadline = _deadlines[id] = Timer(
        const Duration(seconds: 20),
        () => forget(id),
      );
      state = _pending.keys.toSet();
    }
    try {
      await _session.markRead(roomId: id);
    } on Object {
      if (ref.mounted && deadline != null && _deadlines[id] == deadline) {
        forget(id);
      }
      rethrow;
    }
    // A notification cleanup failure must never cause a second receipt.
    unawaited(dismissRoom(id, startedAtMs: started).catchError((Object _) {}));
  }
}

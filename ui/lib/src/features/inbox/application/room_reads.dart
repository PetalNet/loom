import "dart:async";

import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show NotifierProviderFamily;

import "../../../../control.dart";
import "../../../../push.dart";
import "../../networks/registry.dart";
import "../../session/domain/session.dart";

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
    ref.listen(unifiedRoomsProvider(_session), (_, next) {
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
    final prefs = ref.read(controlProvider(_session));
    if (prefs.protected(id)) {
      prefs.record(id, "Skipped · Ghost Mode");
      return;
    }
    prefs.record(id, "Pending");
    final adapter = ref.read(networkRegistryProvider(_session)).forRoom(id);
    final started = DateTime.now().millisecondsSinceEpoch;
    final room = ref
        .read(unifiedRoomsProvider(_session))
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
      await adapter.markRead(id, room);
      prefs.record(
        id,
        adapter.deviceOnly ? "Read on this device" : "Accepted · awaiting sync",
      );
      if (prefs.hasBoundary(id) && !prefs.protected(id)) {
        await prefs.set(
          "cleared",
          DateTime.now().millisecondsSinceEpoch,
          scope: roomScope(id),
        );
      }
    } on Object {
      prefs.record(id, "Failed");
      if (ref.mounted && deadline != null && _deadlines[id] == deadline) {
        forget(id);
      }
      rethrow;
    }
    // A notification cleanup failure must never cause a second receipt.
    if (adapter.deviceOnly) return;
    unawaited(dismissRoom(id, startedAtMs: started).catchError((Object _) {}));
  }
}

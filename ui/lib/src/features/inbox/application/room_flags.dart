import "dart:async";

import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart"
    show KeepAliveLink, NotifierProviderFamily;

import "../../../shared/serial_queue.dart";
import "../../networks/registry.dart";
import "../../session/domain/session.dart";
import "../domain/room_flags.dart";

enum RoomFlag { muted, low, archived, marked }

/// Mute, low priority, archive and the unread flag as last asked for, so that
/// the inbox shows them before the server has answered. A refusal takes the
/// change back. An accepted one is shown until the room list says the same,
/// or for a while.
///
/// Nothing is kept on the device: a change the server has not answered when
/// the app closes is lost, and the list shows what the server has.
final NotifierProviderFamily<
  RoomFlagChanges,
  Map<String, RoomFlags>,
  LoomSession
>
roomFlagsProvider = NotifierProvider.autoDispose
    .family<RoomFlagChanges, Map<String, RoomFlags>, LoomSession>(
      RoomFlagChanges.new,
    );

class _Change {
  new(this.server);

  /// What the room list last said.
  bool server;
  late bool want;

  /// What the server has last taken of this, if anything.
  bool? accepted;

  /// The room list has come to say [want] since it was asked for.
  bool arrived = false;
  int waiting = 0;
  Future<void> last = Future.value();
  Timer? expiry;
}

class RoomFlagChanges extends Notifier<Map<String, RoomFlags>> {
  new(this._session);
  final LoomSession _session;
  final _changes = <(String, RoomFlag), _Change>{};

  /// A few requests at a time, and those for one room's flag in the order
  /// they were asked for.
  final List<SerialQueue> _lanes = [for (var i = 0; i < 4; i++) SerialQueue()];

  @override
  Map<String, RoomFlags> build() {
    ref
      ..onDispose(() {
        for (final _Change change in _changes.values) {
          change.expiry?.cancel();
        }
      })
      ..listen(unifiedRoomsProvider(_session), (_, next) {
        if (next.value case final rooms?) _settle(rooms);
      });
    return const {};
  }

  static bool _of(RoomSummary room, RoomFlag flag) => switch (flag) {
    RoomFlag.muted => room.muted,
    RoomFlag.low => room.lowPriority,
    RoomFlag.archived => room.archived,
    RoomFlag.marked => room.markedUnread,
  };

  /// Shows [flag] of [room] as [want] at once, then runs [send]. Throws what
  /// [send] throws, with the change taken back.
  Future<void> change(
    String room,
    RoomFlag flag, {
    required bool want,
    required Future<void> Function() send,
  }) async {
    final key = (room, flag);
    final bool server = switch (ref
        .read(unifiedRoomsProvider(_session))
        .value
        ?.where((r) => r.id == room)
        .firstOrNull) {
      final RoomSummary r? => _of(r, flag),
      null => !want,
    };
    final _Change change = (_changes[key] ??= _Change(server))
      ..want = want
      ..arrived = false
      ..waiting += 1
      ..expiry?.cancel();
    _publish();
    // The answer is wanted also once nobody watches the inbox.
    final KeepAliveLink alive = ref.keepAlive();
    var accepted = false;
    try {
      final Future<void> sent = _lanes[key.hashCode % _lanes.length].run(send);
      change.last = sent.then<void>((_) {}, onError: (Object _) {});
      await sent;
      accepted = true;
      change.accepted = want;
    } finally {
      change.waiting -= 1;
      // Unless a later change is still to be answered, or this one was
      // taken back.
      if (ref.mounted && change.waiting == 0 && _changes[key] == change) {
        _answered(key, change, accepted: accepted);
      }
      alive.close();
    }
  }

  void _answered(
    (String, RoomFlag) key,
    _Change change, {
    required bool accepted,
  }) {
    bool done = change.arrived;
    if (!accepted) {
      // Back to what the server has: the last change it took, if the list
      // doesn't show that yet, or else the list's own word.
      final bool? taken = change.accepted;
      done = taken == null || taken == change.server;
      if (taken != null) change.want = taken;
    }
    if (done) {
      _changes.remove(key);
    } else {
      change.expiry = Timer(const Duration(seconds: 20), () {
        _changes.remove(key);
        _publish();
      });
    }
    _publish();
  }

  /// Forgets a room's unread flag that was asked for and not yet listed, as
  /// reading it does. Completes once the server has answered for it; null if
  /// there was none.
  Future<void>? takeBackUnread(String room) {
    final _Change? change = _changes.remove((room, RoomFlag.marked));
    if (change == null) return null;
    change.expiry?.cancel();
    _publish();
    return change.last;
  }

  void _settle(Iterable<RoomSummary> list) {
    if (_changes.isEmpty) return;
    final Map<String, RoomSummary> rooms = {for (final r in list) r.id: r};
    final int before = _changes.length;
    _changes.removeWhere((key, change) {
      final RoomSummary? room = rooms[key.$1];
      if (room != null) {
        final bool now = _of(room, key.$2);
        // Only a list that has come round to it says the change is in: one
        // that agreed all along may be from before an earlier change.
        if (now == change.want && change.server != now) change.arrived = true;
        change.server = now;
      }
      final bool done = room == null || change.arrived && change.waiting == 0;
      if (done) change.expiry?.cancel();
      return done;
    });
    if (_changes.length != before) _publish();
  }

  void _publish() {
    if (!ref.mounted) return;
    final Set<String> rooms = {for (final (room, _) in _changes.keys) room};
    state = {
      for (final String room in rooms)
        room: (
          muted: _changes[(room, RoomFlag.muted)]?.want,
          low: _changes[(room, RoomFlag.low)]?.want,
          archived: _changes[(room, RoomFlag.archived)]?.want,
          marked: _changes[(room, RoomFlag.marked)]?.want,
        ),
    };
  }
}

import "dart:async";

import "package:collection/collection.dart";

import "../../session/domain/session.dart";
import "address_book.dart";

/// Joins the invites the user's agent rules are about, one at a time, while
/// the app is running and syncing. Whom to join is [AddressBook.joinable];
/// the core checks the invite again as it joins it.
///
/// Silent: a join raises no notification, and a message there later does.
class AutoJoiner {
  new(this.book, this.invites) {
    book.addListener(_poke);
    _left = invites.leftRooms().listen(
      (rooms) => unawaited(book.block(rooms)),
      // A session that ends takes its stream with it.
      onError: (Object _) {},
    );
    _poke();
  }
  final AddressBook book;
  final RoomInvites invites;

  /// How often a join that fails is tried, and the waits between.
  static const waits = [Duration(seconds: 10), Duration(minutes: 1)];

  /// The most invites one run of the app joins, however many arrive.
  static const most = 200;

  late final StreamSubscription<List<String>> _left;

  /// What is finished with: joined, refused or given up on. An invite is a
  /// room and who sent it.
  final _done = <({String roomId, String inviter})>{};
  final _failed = <({String roomId, String inviter}), int>{};
  final _waiting = <({String roomId, String inviter}), Timer>{};
  int _joined = 0;
  bool _running = false;
  bool _again = false;
  bool _closed = false;

  void dispose() {
    _closed = true;
    book.removeListener(_poke);
    unawaited(_left.cancel());
    for (final Timer timer in _waiting.values) {
      timer.cancel();
    }
  }

  ({String roomId, String inviter})? get _next => _closed || _joined >= most
      ? null
      : book.joinable.firstWhereOrNull(
          (i) => !_done.contains(i) && !_waiting.containsKey(i),
        );

  void _poke() {
    if (_running) {
      _again = true;
      return;
    }
    unawaited(_run());
  }

  Future<void> _run() async {
    _running = true;
    try {
      do {
        _again = false;
        if (_next == null) continue;
        // Another device may have just declined one. Without the book there
        // is no telling, and the next change tries again.
        if (!await book.refresh()) return;
        for (
          ({String roomId, String inviter})? next = _next;
          next != null;
          next = _next
        ) {
          await _join(next);
        }
      } while (_again && !_closed);
    } finally {
      _running = false;
    }
  }

  Future<void> _join(({String roomId, String inviter}) invite) async {
    try {
      if (await invites.autoJoin(
        roomId: invite.roomId,
        inviter: invite.inviter,
      )) {
        _joined++;
        if (!_closed) book.joinedFrom(invite.roomId, invite.inviter);
      }
      _done.add(invite);
    } on Object {
      final int failures = _failed.update(
        invite,
        (n) => n + 1,
        ifAbsent: () => 1,
      );
      if (failures > waits.length) {
        _done.add(invite);
      } else if (!_closed) {
        _waiting[invite] = Timer(waits[failures - 1], () {
          _waiting.remove(invite);
          _poke();
        });
      }
    }
  }
}

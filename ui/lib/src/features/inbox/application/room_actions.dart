import "../../session/domain/session.dart";

/// Apply a chat action once per route. A failed route should not strand
/// unread badges on unrelated networks. Report failure after all attempts.
Future<bool> applyRoomAction(
  ThreadRow row,
  Future<void> Function(String roomId) apply, {
  required bool markUnread,
}) async {
  final rooms = markUnread
      ? {row.latest.roomId}
      : {for (final route in row.contact.routes) route.roomId};
  final pending = rooms.iterator;
  var succeeded = true;
  Future<void> worker() async {
    while (pending.moveNext()) {
      final id = pending.current;
      try {
        await apply(id);
      } on Object {
        succeeded = false;
      }
    }
  }

  await Future.wait([
    for (var i = 0; i < rooms.length && i < 4; i++) worker(),
  ]);
  return succeeded;
}

import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/inbox/application/room_actions.dart";
import "package:loom_ui_shell/src/features/people/domain/people_book.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

RoomSummary room(String id, {int unread = 0, bool marked = false}) =>
    RoomSummary(
      faces: const [],
      reactions: true,
      id: id,
      name: id,
      lastSender: "@peer:x",
      lastMessage: "hello",
      lastTs: BigInt.one,
      lastRead: false,
      unread: BigInt.from(unread),
      previewSettled: true,
      encrypted: true,
      network: "matrix",
      dmIdentifiers: const ["tel:+15555550111"],
      isDirect: true,
      markedUnread: marked,
      invite: false,
      isSpace: false,
      isChannel: false,
      isBridgeBot: false,
      favourite: false,
      lowPriority: false,
      muted: false,
      archived: false,
    );

ThreadRow merged(List<RoomSummary> rooms) =>
    PeopleBook([], {}, {}, fromRooms: true).inbox("@me:x", rooms).single;

void main() {
  test("optimistic reads hide only the requested routes and flags", () {
    final book = PeopleBook([], {}, {}, fromRooms: true);
    final List<RoomSummary> rooms = [
      room("!a:x", marked: true),
      room("!b:x", unread: 2),
    ];
    int unread(Set<String> read) =>
        book.inbox("@me:x", rooms, readRooms: read).single.unread;
    check(unread({"!a:x"})).equals(2);
    check(unread({"!b:x"})).equals(1);
    check(unread({"!a:x", "!b:x"})).equals(0);
  });

  test("manual flags only add a badge if no messages are unread", () {
    final RoomSummary flagged = room("!a:x", marked: true);
    check(merged([flagged, room("!b:x", marked: true)]).unread).equals(1);
    check(merged([flagged, room("!b:x", unread: 3)]).unread).equals(3);
    check(merged([room("!a:x"), room("!b:x")]).unread).equals(0);
  });

  test(
    "mark unread selects latest even when contact routes are reversed",
    () async {
      final List<RoomSummary> rooms = [room("!a:x"), room("!b:x")];
      final book = PeopleBook(
        [merged(rooms.reversed.toList()).contact],
        {},
        {},
      );
      final ThreadRow row = book.inbox("@me:x", rooms).single;
      check(row.contact.routes.first.roomId).equals("!b:x");
      final called = <String>[];
      final bool ok = await applyRoomAction(
        row,
        (id) async => called.add(id),
        markUnread: true,
      );
      check(ok).isTrue();
      check(called.single).equals("!a:x");
    },
  );

  test(
    "one failed action does not block remaining rooms or exceed four in flight",
    () async {
      final List<RoomSummary> rooms = [
        for (var i = 0; i < 9; i++) room("!$i:x", unread: 1),
      ];
      final gate = Completer<void>();
      final called = <String>[];
      var active = 0;
      var peak = 0;
      final Future<bool> result = applyRoomAction(merged(rooms), (id) async {
        called.add(id);
        active++;
        if (active > peak) peak = active;
        await gate.future;
        active--;
        if (id == "!0:x") throw StateError("offline");
      }, markUnread: false);
      check(active).equals(4);
      gate.complete();
      check(await result).isFalse();
      check(peak).equals(4);
      check(called.length).equals(rooms.length);
      check(called.toSet().length).equals(rooms.length);
    },
  );
}

import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/backup.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:shared_preferences/shared_preferences.dart";

import "people_book.dart";

void main() {
  test("a room says which chat it is, and only of which kind", () {
    const Direct route = (
      sender: "mailto:me@example.org",
      peer: "tel:+14155550123",
    );
    final String id = localRoomId(route, "account");
    check(isLocalRoom(id)).isTrue();
    check(localRoomHash(id)!).length.equals(64);
    check(id).equals("!${localRoomHash(id)}:imessage.loom.localhost");
    for (final other in [
      "!${"a" * 64}:example.org",
      "!${"a" * 63}:imessage.loom.localhost",
      "!${"a" * 64}:imessage.loom.localhost.example.org",
      "local:imessage:${"a" * 64}",
    ]) {
      check(localRoomHash(other)).isNull();
    }
    check(isLocalRoom("!imessage.loom.localhost:example.org")).isFalse();
  });

  test("a backup says what its replies answer, whatever the case", () {
    BackupMessage message(String id, [String? replyTo]) => BackupMessage(
      id: id,
      sender: "Robin",
      text: "",
      mine: false,
      time: DateTime(2026),
      hasAttachments: false,
      replyTo: replyTo,
    );
    final backup = Backup(
      skipped: 0,
      chats: [
        BackupChat(
          id: "1",
          title: "Robin",
          messages: [message("ONE"), message("Two", "ONE")],
        ),
      ],
    );
    check(backupReplies(backup)).deepEquals({"two": "one"});
    check(identical(backupReplies(backup), backupReplies(backup))).isTrue();
    check(backupReplies(null)).isEmpty();
  });

  group("what was saved for a chat before it was a Matrix room", () {
    final String hash = "a" * 64;
    const backup = BackupChat(id: "1", title: "Weekend", messages: []);
    final old = "local:imessage:archive:${archiveId(backup)}";

    test("names the room it is now, wherever it is named", () {
      check(movedRooms("room:local:imessage:$hash"))
          .equals("room:!$hash:imessage.loom.localhost");
      check(movedRooms(old)).equals(archiveRoomId(backup));
      check(
        movedRooms(jsonEncode(["!a:example.org", "local:imessage:$hash", old])),
      ).equals(
        jsonEncode([
          "!a:example.org",
          "!$hash:imessage.loom.localhost",
          archiveRoomId(backup),
        ]),
      );
    });

    test("leaves all else as it was", () {
      for (final text in [
        "",
        "local:imessage",
        "local:imessage:text",
        "local:imessage:${"a" * 63}",
        "!a:example.org",
        "!$hash:imessage.loom.localhost",
      ]) {
        check(movedRooms(text)).equals(text);
      }
    });

    test("is moved in the settings, once", () async {
      SharedPreferences.setMockInitialValues({
        "control.me.room:local:imessage:$hash": '{"muted":true}',
        "control.me.room:$old": '{"wallpaper":"dunes"}',
        "control.me.local:imessage": '{"name":"Phone"}',
        "control.me.room:!a:example.org": '{"muted":true}',
        "pins.me": jsonEncode(["local:imessage:$hash", "!a:example.org"]),
        "count": 3,
        "on": true,
        "list": ["one"],
        "codes.used": ["local:imessage:$hash", "!a:example.org"],
      });
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      Map<String, Object?> all() => {
        for (final key in prefs.getKeys()) key: prefs.get(key),
      };
      final now = <String, Object?>{
        "control.me.room:!$hash:imessage.loom.localhost": '{"muted":true}',
        "control.me.room:${archiveRoomId(backup)}": '{"wallpaper":"dunes"}',
        "control.me.local:imessage": '{"name":"Phone"}',
        "control.me.room:!a:example.org": '{"muted":true}',
        "pins.me": jsonEncode([
          "!$hash:imessage.loom.localhost",
          "!a:example.org",
        ]),
        "count": 3,
        "on": true,
        "list": ["one"],
        "codes.used": ["!$hash:imessage.loom.localhost", "!a:example.org"],
      };
      await moveRoomSettings(prefs);
      check(all()).deepEquals(now);
      await moveRoomSettings(prefs);
      check(all()).deepEquals(now);
    });
  });

  test(
    "exact direct matches keep distinct sending identities and exclude groups",
    () {
      const key = "tel:+14155550123";
      const ({String peer, String sender}) local = (
        sender: "mailto:me@example.test",
        peer: key,
      );
      const ({String peer, String sender}) second = (
        sender: "mailto:second@example.test",
        peer: key,
      );
      RoomSummary room(String id, {bool direct = true}) => RoomSummary(
        id: id,
        name: "Sam",
        faces: const [],
        reactions: true,
        lastRead: false,
        unread: BigInt.zero,
        previewSettled: true,
        encrypted: true,
        network: "signal",
        isDirect: direct,
        dmIdentifiers: const ["tel:+1 (415) 555-0123"],
        markedUnread: false,
        invite: false,
        isSpace: false,
        isChannel: false,
        isBridgeBot: false,
        favourite: false,
        lowPriority: false,
        muted: false,
        archived: false,
      );
      final String first = localRoomId(local, "account");
      final String other = localRoomId(second, "account");
      final List<Contact> people = peopleOf([
        room("a"),
        room(first),
        room(other),
        room("group", direct: false),
      ]).contacts;
      // A phone number alone no longer combines unrelated sending accounts.
      check(people.map((p) => p.routes.single.roomId))
          .deepEquals(["a", first, other, "group"]);
      check(people.last.routes.single.roomId).equals("group");
    },
  );
}

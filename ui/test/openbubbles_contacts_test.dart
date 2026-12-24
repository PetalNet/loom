import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/people/domain/people_book.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

void main() {
  test(
    "direct index drops deleted chats and resolves changed destinations",
    () {
      final network = OpenBubblesNetwork();
      addTearDown(network.dispose);
      const ({String peer, String sender}) first = (
        sender: "tel:+14155550111",
        peer: "tel:+14155550123",
      );
      const ({String peer, String sender}) second = (
        sender: "tel:+14155550222",
        peer: "tel:+14155550123",
      );
      network.chats[first] = {};
      final String id = localRoomId(first, null);
      check(localDirect(id, network)).equals(first);
      network.chats
        ..clear()
        ..[second] = {};
      check(localDirect(id, network)).isNull();
      check(localDirect(localRoomId(second, null), network)).equals(second);
      check(localDirect(localRoomId(second, "different"), network)).isNull();
    },
  );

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
      final book = PeopleBook([], {}, {}, fromRooms: true);
      final List<Contact> people = book.directory([
        room("a"),
        room(first),
        room(other),
        room("group", direct: false),
      ]);
      check(people).length.equals(2);
      check(people.first.routes.map((e) => e.roomId))
          .deepEquals(["a", first, other]);
      check(people.last.routes.single.roomId).equals("group");
    },
  );
}

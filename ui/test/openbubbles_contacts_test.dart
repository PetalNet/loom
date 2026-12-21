import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/loom.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";

void main() {
  test("local iMessage requires a unique direct contact and sender", () {
    const key = "tel:+14155550123";
    const local = (sender: "mailto:me@example.test", peer: key);
    const second = (sender: "mailto:second@example.test", peer: key);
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
    Contact person(String id) => (
      id: id,
      name: "Sam",
      kind: Kind.chats,
      routes: [(roomId: id, network: Network.signal, handle: key)],
    );
    final a = person("a");
    final rooms = {"a": room("a"), "b": room("b")};
    check(localMatches([local], [a], rooms)[local]).equals(a);
    check(localMatches([local], [a, person("b")], rooms)).isEmpty();
    check(localMatches([local, second], [a], rooms)).isEmpty();
    check(localMatches([local], [a], {"a": room("a", direct: false)}))
        .isEmpty();
    check(localMatches([local], [a], {})).isEmpty();
  });
}

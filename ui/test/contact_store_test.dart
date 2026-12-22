import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_contacts/loom_contacts.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/people/domain/people_book.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

RoomSummary _room(
  String id,
  String name,
  String handle, {
  bool favourite = false,
}) => RoomSummary(
  faces: const [],
  reactions: true,
  id: id,
  name: name,
  unread: BigInt.zero,
  previewSettled: true,
  lastRead: false,
  encrypted: true,
  network: "matrix",
  dmIdentifiers: [handle],
  isDirect: true,
  markedUnread: false,
  invite: false,
  isSpace: false,
  isChannel: false,
  isBridgeBot: false,
  favourite: favourite,
  lowPriority: false,
  muted: false,
  archived: false,
);

void main() {
  test("one import, including when a previously populated list is cleared", () {
    final first = ContactStore()..importPins(["a", "b", "a"]);
    check(first.pins).deepEquals(["a", "b"]);
    first
      ..pin("a", false)
      ..pin("b", false);
    final newDevice = ContactStore()
      ..merge(first.encode())
      ..importPins(["a", "b", "c"]);
    check(newDevice.pins).isEmpty();
  });
  test("an offline move never resurrects an unpinned contact", () {
    final a = ContactStore()..importPins(["a", "b", "c"]);
    final b = ContactStore()..merge(a.encode());
    a
      ..pin("b", false)
      ..save("d");
    b
      ..move("b", 0)
      ..save("e");
    final previous = a.encode();
    a.merge(b.encode());
    b.merge(previous);
    check(a.encode()).equals(b.encode());
    check(a.pins).deepEquals(["a", "c"]);
    check(b.saved("d") && b.saved("e")).isTrue();
  });
  test(
    "linked pins collapse to the earlier slot and stay on the main contact",
    () {
      final store = ContactStore()
        ..importPins(["child", "middle", "main"])
        ..link("main", "child");
      check(store.pins).deepEquals(["main", "middle"]);
      store.unlink("child");
      check(store.pins).deepEquals(["main", "middle"]);
      check(store.root("child")).equals("child");
    },
  );
  test(
    "shared numbers and matching display names do not merge phone contacts",
    () {
      final book = AddressBook(MockLoom(), null, noLinks, preview: true);
      addTearDown(book.dispose);
      book.store
        ..phone("a", "Lola", ["tel:+15550001"])
        ..phone("b", "Lola", ["tel:+15550001"]);
      book.update([_room("!dm", "Lola", "tel:+15550001")]);
      check(book.cards).length.equals(3);
    },
  );
  test(
    "a phone-only route stays private and explicit separation survives refresh",
    () async {
      final book = AddressBook(MockLoom(), null, noLinks, preview: true);
      addTearDown(book.dispose);
      book.store.phone("primary", "Lola", ["tel:+15550001"]);
      final chat = _room("local:imessage:private", "Lola", "tel:+15550001");
      book.update([chat]);
      check(book.cards.single.id).equals("primary");
      await book.pin("primary", true);
      check(book.store.encode().contains("local:imessage:")).isFalse();
      book.detach("primary", book.sources[chat.id]!);
      book.update([chat]);
      check(book.cards).length.equals(2);
      check(book.pinIds).deepEquals(["primary"]);
      book.update([]);
      check(book.cards.single.id).equals("primary");
    },
  );
  test(
    "newer chat does not replace a pinned contact or override the chosen name",
    () async {
      final book = AddressBook(MockLoom(), null, noLinks, preview: true);
      addTearDown(book.dispose);
      final first = _room("!old", "Lola", "mailto:lola@example.org");
      book.update([first]);
      final id = book.cards.single.id;
      await book.pin(id, true);
      book.store.put("name/$id", "Lola H");
      book.update([_room("!new", "Other", "mailto:LOLA@example.org"), first]);
      check(book.cards.single.id).equals(id);
      check(book.cards.single.name).equals("Lola H");
      check(book.pinIds.single).equals(id);
    },
  );
}

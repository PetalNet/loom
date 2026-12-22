import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_contacts/loom_contacts.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/people/domain/people_book.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

class _FakeCloud {
  String? data;
  String? readError;
  int writes = 0;
  int reads = 0;
  final List<String> unlockedKeys = [];
  final _controllers = <StreamController<Object?>>[];

  ContactSyncPort connect({Completer<void>? gateFirstRead}) {
    final controller = StreamController<Object?>.broadcast();
    _controllers.add(controller);
    return _FakePort(this, controller, gateFirstRead: gateFirstRead);
  }

  void notifyRemote() {
    for (final c in _controllers) {
      if (!c.isClosed) c.add(1);
    }
  }

  void close() {
    for (final c in _controllers) {
      unawaited(c.close());
    }
  }
}

class _FakePort implements ContactSyncPort {
  new(this.cloud, this.controller, {this.gateFirstRead});
  final _FakeCloud cloud;
  final StreamController<Object?> controller;
  Completer<void>? gateFirstRead;

  @override
  Future<void> unlockContacts({required String key}) async {
    cloud.unlockedKeys.add(key);
    cloud.readError = null;
  }

  @override
  Future<String?> readContacts() async {
    cloud.reads++;
    final gate = gateFirstRead;
    if (gate != null) {
      gateFirstRead = null;
      await gate.future;
    }
    if (cloud.readError case final err?) throw StateError(err);
    return cloud.data;
  }

  @override
  Future<void> writeContacts({required String data}) async {
    if (cloud.readError case final err?) throw StateError(err);
    cloud.writes++;
    cloud.data = data;
    cloud.notifyRemote();
  }

  @override
  Stream<Object?> updates() => controller.stream;
}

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
  test("a device importing before it sees the book never undoes a choice", () {
    final synced = ContactStore()
      ..importPins(["a", "b"])
      ..pin("a", false)
      ..pin("c", true);
    final offline = ContactStore()..importPins(["a", "b"]);
    check(offline.pins).deepEquals(["a", "b"]);
    final before = offline.encode();
    offline.merge(synced.encode());
    synced.merge(before);
    check(offline.pins).deepEquals(["b", "c"]);
    check(synced.encode()).equals(offline.encode());
  });
  test("an earlier import that pinned nothing runs once more, then never", () {
    final empty = ContactStore()
      ..put("imported", true)
      ..pin("manual", true)
      ..pin("manual", false);
    check(
      (ContactStore()
            ..merge(empty.encode())
            ..importPins(["a"]))
          .pins,
    ).isEmpty();
    final store = ContactStore()
      ..put("imported", true)
      ..importPins(["a", "b"]);
    check(store.pins).deepEquals(["a", "b"]);
    store
      ..pin("a", false)
      ..importPins(["a", "b", "c"]);
    check(store.pins).deepEquals(["b"]);
  });
  test("pins set before the import keep their places ahead of it", () {
    final store = ContactStore()
      ..pin("m", true)
      ..pin("n", true)
      ..importPins(["a", "m"]);
    check(store.pins).deepEquals(["m", "n", "a"]);
  });
  test(
    "Beeper's pins import after the first sync while contacts are locked",
    () {
      final book = AddressBook(MockLoom(), null, noLinks, preview: false);
      addTearDown(book.dispose);
      final local = _room("local:imessage:x", "Ana", "tel:+15550002");
      final pinned = _room(
        "!fav:example.org",
        "Lola",
        "mailto:lola@example.org",
        favourite: true,
      );
      book.update([pinned]);
      check(book.pinIds).isEmpty();
      // Synced, but the Matrix rooms have not arrived yet.
      book
        ..ready = true
        ..update([local]);
      check(book.pinIds).isEmpty();
      book.update([local, pinned]);
      check(book.pinIds).deepEquals([book.sources[pinned.id]]);
    },
  );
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
  test(
    "concurrent pin on child and link to main preserves pin and unpinning clears both",
    () {
      var now = 100;
      final deviceA = ContactStore(clock: () => ++now);
      final deviceB = ContactStore(clock: () => ++now);

      // Device A pins child offline while Device B links child under main.
      deviceA.pin("child", true);
      deviceB.link("main", "child");

      final snapA = deviceA.encode();
      final snapB = deviceB.encode();
      deviceA.merge(snapB);
      deviceB.merge(snapA);

      check(deviceA.pins).deepEquals(["main"]);
      check(deviceB.pins).deepEquals(["main"]);

      // Unpinning main must clear both main and child so child cannot resurrect it.
      deviceA.pin("main", false);
      deviceB.merge(deviceA.encode());
      check(deviceA.pins).isEmpty();
      check(deviceB.pins).isEmpty();
    },
  );
  test(
    "pins sync immediately across devices via reactive remote updates",
    () async {
      final cloud = _FakeCloud();
      addTearDown(cloud.close);
      final alice = _room("!alice:beeper.com", "Alice", "tel:+15550001");
      final bob = _room("!bob:beeper.com", "Bob", "tel:+15550002");

      final deviceA = AddressBook(
        MockLoom(),
        null,
        noLinks,
        preview: false,
        remote: cloud.connect(),
      );
      final deviceB = AddressBook(
        MockLoom(),
        null,
        noLinks,
        preview: false,
        remote: cloud.connect(),
      );
      addTearDown(() {
        deviceA.dispose();
        deviceB.dispose();
      });

      deviceA
        ..ready = true
        ..legacy = noLinks
        ..update([alice, bob])
        ..start();
      deviceB
        ..ready = true
        ..legacy = noLinks
        ..update([alice, bob])
        ..start();

      await deviceA.sync();
      await deviceB.sync();
      check(deviceA.status).equals("Synced");
      check(deviceB.status).equals("Synced");
      check(deviceB.pinIds).isEmpty();

      // Pin Alice on Device A and flush; Device B receives the remote update
      // stream event and refreshes immediately without waiting for the 2-min poll.
      final aliceId = deviceA.sources[alice.id]!;
      await deviceA.pin(aliceId, true);
      await deviceA.sync();
      // Let Device B's stream-triggered sync run to completion.
      await Future<void>.delayed(const Duration(milliseconds: 50));

      check(deviceA.pinIds).deepEquals([aliceId]);
      check(deviceB.pinIds).deepEquals([aliceId]);
    },
  );
  test(
    "concurrent sync calls coalesce instead of dropping recovery key",
    () async {
      final cloud = _FakeCloud()
        ..readError = "Unlock contact sync with recovery";
      addTearDown(cloud.close);
      final gate = Completer<void>();
      final room = _room("!chat:beeper.com", "Chat", "tel:+15551111");
      final book = AddressBook(
        MockLoom(),
        null,
        noLinks,
        preview: false,
        remote: cloud.connect(gateFirstRead: gate),
      );
      addTearDown(book.dispose);
      book
        ..ready = true
        ..legacy = noLinks
        ..update([room]);

      final first = book.sync();
      // Second call arrives while first is still awaiting readContacts().
      final second = book.sync(recoveryKey: "TEST-RECOVERY-KEY");
      gate.complete();
      await Future.wait([first, second]);

      check(cloud.unlockedKeys).deepEquals(["TEST-RECOVERY-KEY"]);
      check(book.locked).isFalse();
      check(book.status).equals("Synced");
    },
  );
  test(
    "surfaces distinct status for unverified device vs locked key",
    () async {
      final cloud = _FakeCloud()..readError = "Device verification required";
      addTearDown(cloud.close);
      final book = AddressBook(
        MockLoom(),
        null,
        noLinks,
        preview: false,
        remote: cloud.connect(),
      );
      addTearDown(book.dispose);

      await book.sync();
      check(book.locked).isFalse();
      check(book.status).equals("Verify device to sync");

      cloud.readError = "Contact store key changed";
      await book.sync();
      check(book.locked).isTrue();
      check(book.status).equals("Unlock with recovery key");
    },
  );
}

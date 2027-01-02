import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_contacts/loom_contacts.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/people/domain/people_book.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

import "imessage_fake.dart" show appleRoom, lena, robin;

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
    for (final StreamController<Object?> c in _controllers) {
      if (!c.isClosed) c.add(1);
    }
  }

  void close() {
    for (final StreamController<Object?> c in _controllers) {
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
    final Completer<void>? gate = gateFirstRead;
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
  bool channel = false,
  bool onDevice = false,
  String network = "matrix",
  String? account,
  String? peer,
}) => RoomSummary(
  faces: const [],
  reactions: true,
  id: id,
  name: name,
  unread: BigInt.zero,
  previewSettled: true,
  lastRead: false,
  encrypted: true,
  network: onDevice ? "gvoice" : network,
  bridgeAccount: account,
  dmUser: peer,
  localBridge: onDevice,
  dmIdentifiers: [if (!onDevice && handle.isNotEmpty) handle],
  isDirect: !channel,
  markedUnread: false,
  invite: false,
  isSpace: false,
  isChannel: channel,
  isBridgeBot: false,
  favourite: favourite,
  lowPriority: false,
  muted: false,
  archived: false,
);

void main() {
  testWidgets("hidden contacts pause safety reads but still receive changes", (
    t,
  ) async {
    final cloud = _FakeCloud();
    addTearDown(cloud.close);
    final book = AddressBook(
      MockLoom(),
      null,
      noLinks,
      remote: cloud.connect(),
    );
    addTearDown(book.dispose);
    book.start();
    await t.pump();
    check(cloud.reads).equals(1);
    book.pauseRefresh();
    await t.pump(const Duration(minutes: 10));
    check(cloud.reads).equals(1);
    cloud.notifyRemote();
    await t.pump();
    check(cloud.reads).equals(2);
    book.resumeRefresh();
    await t.pump(const Duration(minutes: 2));
    check(cloud.reads).equals(3);
    book.pauseRefresh();
  });

  test("iMessage re-registration groups only the same pair and prefers the writable route", () {
    final book = AddressBook(MockLoom(), null, noLinks);
    addTearDown(book.dispose);
    final RoomSummary old = appleRoom(robin, scope: "b" * 32, readOnly: true);
    final RoomSummary live = appleRoom(robin);
    final RoomSummary work = appleRoom((
      sender: "tel:+14155550198",
      peer: robin.peer,
    ));
    final RoomSummary other = appleRoom(lena);
    book.update([old, work, other, live]);
    check(
      book.cards.map((p) => p.routes.map((r) => r.roomId).toList()).toList(),
    ).deepEquals([
      [live.id, old.id],
      [work.id],
      [other.id],
    ]);
  });

  test("a renewed Apple ID matches its previous spelling without crossing senders", () {
    final book = AddressBook(MockLoom(), null, noLinks);
    addTearDown(book.dispose);
    final RoomSummary old = appleRoom(
      (sender: "mailto:Me@Example.org", peer: robin.peer),
      scope: "b" * 32,
      readOnly: true,
    );
    final RoomSummary live = appleRoom(robin);
    final RoomSummary work = appleRoom((sender: "mailto:work@example.org", peer: robin.peer));
    book
      ..update([old])
      ..update([live, work, old]);
    check(book.cards).length.equals(2);
    final Map<String, RoomSummary> rooms = {for (final r in [old, work, live]) r.id: r};
    final Iterable<Endpoint> routes = book.cards.expand((p) => p.routes);
    check(currentAppleRoute(old.id, routes, rooms)).equals(live.id);
    rooms.remove(live.id);
    check(currentAppleRoute(old.id, routes, rooms)).isNull();
  });

  test(
    "a bridge login and exact peer are both required for automatic chat links",
    () {
      final book = AddressBook(MockLoom(), null, noLinks);
      addTearDown(book.dispose);
      RoomSummary chat(
        String id, {
        String? account = '["sh-gmessages","home"]',
        String network = "gmessages",
        String handle = "tel:+14155550123",
        String? peer,
      }) => _room(
        id,
        "Same",
        handle,
        network: network,
        account: account,
        peer: peer,
      );
      book.update([
        chat("home"),
        chat("work", account: '["sh-gmessages","work"]'),
        chat("again"),
        chat("other", handle: "tel:+14155550125"),
        chat("unknown", account: null),
        chat("matrix1", network: "matrix", account: null),
        chat("matrix2", network: "matrix", account: null),
        chat("ghost1", handle: "", peer: "@peer:beeper.local"),
        chat("ghost2", handle: "", peer: "@peer:beeper.local"),
      ]);
      check(
        book.cards.map((p) => p.routes.map((r) => r.roomId).toList()).toList(),
      ).deepEquals([
        ["home", "again"],
        ["work"],
        ["other"],
        ["unknown"],
        ["matrix1"],
        ["matrix2"],
        ["ghost1", "ghost2"],
      ]);
    },
  );

  test("an automatic pairing follows a corrected login while a manual link survives", () async {
    final book = AddressBook(MockLoom(), null, noLinks);
    addTearDown(book.dispose);
    RoomSummary chat(String id, String login) => _room(
      id,
      "Sam",
      "mailto:sam@example.org",
      network: "googlechat",
      account: '["googlechat","$login"]',
    );
    final RoomSummary first = chat("one", "work");
    final RoomSummary other = chat("two", "home");
    book.update([first, chat("two", "work")]);
    check(book.cards).length.equals(1);
    book.update([first, other]);
    check(book.cards).length.equals(2);
    await book.link(book.cards.first, book.cards.last);
    book.update([other, first]);
    check(book.cards).length.equals(1);
  });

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
    final String before = offline.encode();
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
  test("a contact is in Channels only when all its rooms are channels", () {
    final book = AddressBook(MockLoom(), null, noLinks);
    addTearDown(book.dispose);
    final RoomSummary walks = _room(
      "!walks:example.org",
      "Walks",
      "!walks:example.org",
      channel: true,
    );
    final RoomSummary ana = _room(
      "!ana:example.org",
      "Ana",
      "mailto:ana@example.org",
    );
    book.update([walks, ana]);
    Kind kind(RoomSummary r) => book.cards
        .firstWhere((c) => c.routes.any((e) => e.roomId == r.id))
        .kind;
    check(kind(walks)).equals(Kind.channels);
    check(kind(ana)).equals(Kind.chats);

    // One card with a person's chat in it is not moved for them (#42).
    book.store.link(book.sources[ana.id]!, book.sources[walks.id]!);
    book.update([walks, ana]);
    check(book.cards).length.equals(1);
    check(kind(walks)).equals(Kind.chats);
  });
  test(
    "Beeper's pins import after the first sync while contacts are locked",
    () {
      final book = AddressBook(MockLoom(), null, noLinks);
      addTearDown(book.dispose);
      final RoomSummary local = _room(
        "!x:imessage.loom.localhost",
        "Ana",
        "tel:+15550002",
      );
      final RoomSummary pinned = _room(
        "!fav:example.org",
        "Maya",
        "mailto:maya@example.org",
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
    final String previous = a.encode();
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
    "contacts linked both ways on two devices stay one with their third",
    () {
      var now = 100;
      // "a" sorts before the pair it is linked to.
      final first = ContactStore(clock: () => ++now)..link("m", "a");
      final second = ContactStore(clock: () => ++now)..merge(first.encode());
      first.link("n", "m");
      second.link("m", "n");
      final String snapshot = first.encode();
      first.merge(second.encode());
      second.merge(snapshot);
      for (final store in [first, second]) {
        check({"a", "m", "n"}.map(store.root).toSet()).deepEquals({"m"});
      }
    },
  );
  test("combining an edited contact keeps both people's numbers", () async {
    for (final String? edited in [null, "main", "one", "two"]) {
      final book = AddressBook(MockLoom(), null, noLinks);
      addTearDown(book.dispose);
      book.store
        ..phone("main", "Maya", ["tel:+15550001"])
        ..phone("one", "Maya H", ["tel:+15550002"])
        ..phone("two", "Maya L", ["mailto:maya@example.org"]);
      if (edited != null) {
        book.store
          ..put("edited/$edited", "+15550009")
          ..put("labels/$edited", '{"tel:+15550009":"work"}');
      }
      book
        ..update([])
        ..join("main", "one")
        ..join("main", "two");
      await book.commit();
      final own = {
        "main": "tel:+15550001",
        "one": "tel:+15550002",
        "two": "mailto:maya@example.org",
      };
      if (edited != null) own[edited] = "tel:+15550009";
      check(
        because: "$edited edited",
        book.handles("main").toSet(),
      ).deepEquals(own.values.toSet());
      if (edited != null) {
        check(book.handleLabels("main")).deepEquals({"tel:+15550009": "work"});
      }
      // Separated, each still has its own.
      await book.split(book.cards.singleWhere((c) => c.id == "main"));
      for (final id in ["one", "two"]) {
        check(
          because: "$edited edited",
          book.handles(id),
        ).deepEquals([own[id]]);
      }
      check(book.handles("main")).contains(own["main"]!);
    }
  });
  test(
    "shared numbers and matching display names do not merge phone contacts",
    () {
      final book = AddressBook(MockLoom(), null, noLinks);
      addTearDown(book.dispose);
      book.store
        ..phone("a", "Maya", ["tel:+15550001"])
        ..phone("b", "Maya", ["tel:+15550001"]);
      book.update([_room("!dm", "Maya", "tel:+15550001")]);
      check(book.cards).length.equals(3);
    },
  );
  test(
    "a phone-only route stays private and explicit separation survives refresh",
    () async {
      final book = AddressBook(MockLoom(), null, noLinks);
      addTearDown(book.dispose);
      book.store.phone("primary", "Maya", ["tel:+15550001"]);
      final RoomSummary chat = _room(
        "!private:imessage.loom.localhost",
        "Maya",
        "tel:+15550001",
      );
      book.update([chat]);
      check(book.cards.single.id).equals("primary");
      await book.pin("primary", true);
      check(book.store.encode().contains("loom.localhost")).isFalse();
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
      final book = AddressBook(MockLoom(), null, noLinks);
      addTearDown(book.dispose);
      final RoomSummary first = _room(
        "!old",
        "Maya",
        "mailto:maya@example.org",
        network: "imessage",
        account: '["imessage","home"]',
      );
      book.update([first]);
      final String id = book.cards.single.id;
      await book.pin(id, true);
      book.store.put("name/$id", "Maya H");
      book.update([
        _room(
          "!new",
          "Other",
          "mailto:MAYA@example.org",
          network: "imessage",
          account: '["imessage","home"]',
        ),
        first,
      ]);
      check(book.cards.single.id).equals(id);
      check(book.cards.single.name).equals("Maya H");
      check(book.pinIds.single).equals(id);
    },
  );
  test("concurrent pin on child and link to main preserves pin and unpinning clears both", () {
    var now = 100;
    final deviceA = ContactStore(clock: () => ++now);
    final deviceB = ContactStore(clock: () => ++now);

    // Device A pins child offline while Device B links child under main.
    deviceA.pin("child", true);
    deviceB.link("main", "child");

    final String snapA = deviceA.encode();
    final String snapB = deviceB.encode();
    deviceA.merge(snapB);
    deviceB.merge(snapA);

    check(deviceA.pins).deepEquals(["main"]);
    check(deviceB.pins).deepEquals(["main"]);

    // Unpinning main must clear both main and child so child cannot resurrect it.
    deviceA.pin("main", false);
    deviceB.merge(deviceA.encode());
    check(deviceA.pins).isEmpty();
    check(deviceB.pins).isEmpty();
  });
  test(
    "pins sync immediately across devices via reactive remote updates",
    () async {
      final cloud = _FakeCloud();
      addTearDown(cloud.close);
      final RoomSummary alice = _room(
        "!alice:beeper.com",
        "Alice",
        "tel:+15550001",
      );
      final RoomSummary bob = _room("!bob:beeper.com", "Bob", "tel:+15550002");

      final deviceA = AddressBook(
        MockLoom(),
        null,
        noLinks,
        remote: cloud.connect(),
      );
      final deviceB = AddressBook(
        MockLoom(),
        null,
        noLinks,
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
      final String aliceId = deviceA.sources[alice.id]!;
      await deviceA.pin(aliceId, true);
      await deviceA.sync();
      // Let Device B's stream-triggered sync run to completion.
      await pumpEventQueue();

      check(deviceA.pinIds).deepEquals([aliceId]);
      check(deviceB.pinIds).deepEquals([aliceId]);
    },
  );
  test("a move to Channels is a synced field another device merges", () {
    final first = ContactStore()..put("channel/a", true);
    final second = ContactStore()..merge(first.encode());
    check(second.get("channel/a")).equals(true);
    check(second.ids("channel")).deepEquals(["a"]);
    // The later choice wins on both, whichever way the snapshots travel.
    second.put("channel/a", false);
    first.merge(second.encode());
    check(first.get("channel/a")).equals(false);
    check(first.encode()).equals(second.encode());
  });
  test("an on-device bridge's chat with no name goes by its network", () {
    final book = AddressBook(MockLoom(), null, noLinks);
    addTearDown(book.dispose);
    RoomSummary room(String name) => _room("!voice", name, "", onDevice: true);
    // A name kept from when the room was called this.
    book.update([room("Empty Room")]);
    final String id = book.sources["!voice"]!;
    check(book.store.get("profile/$id")).equals("Empty Room");
    book.update([room("")]);
    check(book.cards.single.name).equals("Google Voice chat");
    // The person's own name for it stays.
    book.store.put("name/$id", "Robin");
    book.update([room("")]);
    check(book.cards.single.name).equals("Robin");
  });
  test(
    "a chat goes to Channels by hand, and back, whatever its rooms",
    () async {
      final book = AddressBook(MockLoom(), null, noLinks);
      addTearDown(book.dispose);
      final RoomSummary maya = _room(
        "!maya",
        "Maya",
        "mailto:maya@example.org",
      );
      final RoomSummary ana = _room("!ana", "Ana", "mailto:ana@example.org");
      book.update([maya, ana]);
      final String id = book.sources[maya.id]!;
      final String other = book.sources[ana.id]!;
      Kind kind(String id) => book.cards.firstWhere((c) => c.id == id).kind;
      check(kind(id)).equals(Kind.chats);
      check(book.channelMoves.unlock).isEmpty();
      var told = 0;
      book.addListener(() => told++);

      await book.setChannel(id, on: true);
      check(kind(id)).equals(Kind.channels);
      check(kind(other), because: "nothing else moves").equals(Kind.chats);
      check(book.store.get("channel/$id")).equals(true);
      check(book.channelMoves.unlock).deepEquals({id: true});
      check(told).equals(1);
      // A refresh from the rooms, none of them a channel, leaves it there.
      book.update([maya, ana]);
      check(kind(id)).equals(Kind.channels);
      told = 0;

      await book.setChannel(id, on: false);
      check(kind(id)).equals(Kind.chats);
      check(book.store.get("channel/$id")).equals(false);
      check(book.channelMoves.unlock).deepEquals({id: false});
      check(told).equals(1);
    },
  );
  test("a server's own channel is in Channels with nothing stored", () async {
    final book = AddressBook(MockLoom(), null, noLinks);
    addTearDown(book.dispose);
    final RoomSummary channel = _room("!general", "general", "", channel: true);
    final RoomSummary chat = _room("!maya", "Maya", "mailto:maya@example.org");
    book.update([channel, chat]);
    final String id = book.sources[channel.id]!;
    Kind kind(String id) => book.cards.firstWhere((c) => c.id == id).kind;
    check(kind(id)).equals(Kind.channels);
    check(kind(book.sources[chat.id]!)).equals(Kind.chats);
    check(book.store.ids("channel")).isEmpty();
    check(book.channelMoves.unlock).isEmpty();
    // The stored choice, when there is one, is the one that counts.
    await book.setChannel(id, on: false);
    check(kind(id)).equals(Kind.chats);
  });
  test("a pin stays on a chat moved to Channels and back", () async {
    final book = AddressBook(MockLoom(), null, noLinks);
    addTearDown(book.dispose);
    final RoomSummary maya = _room("!maya", "Maya", "mailto:maya@example.org");
    final RoomSummary ana = _room("!ana", "Ana", "mailto:ana@example.org");
    book.update([maya, ana]);
    final String id = book.sources[maya.id]!;
    final String other = book.sources[ana.id]!;
    await book.pin(other, true);
    await book.pin(id, true);
    check(book.pinIds).deepEquals([other, id]);
    await book.setChannel(id, on: true);
    check(book.pinIds).deepEquals([other, id]);
    check(book.cards.firstWhere((c) => c.id == id).kind).equals(Kind.channels);
    await book.setChannel(id, on: false);
    check(book.pinIds).deepEquals([other, id]);
  });
  test("a move to Channels reaches a second device and a restart", () async {
    final cloud = _FakeCloud();
    addTearDown(cloud.close);
    final RoomSummary alice = _room(
      "!alice:beeper.com",
      "Alice",
      "tel:+15550001",
    );
    final RoomSummary bob = _room("!bob:beeper.com", "Bob", "tel:+15550002");
    AddressBook device() {
      final book = AddressBook(
        MockLoom(),
        null,
        noLinks,
        remote: cloud.connect(),
      );
      addTearDown(book.dispose);
      return book
        ..ready = true
        ..legacy = noLinks
        ..update([alice, bob])
        ..start();
    }

    Kind kind(AddressBook book, RoomSummary room) =>
        book.cards.firstWhere((c) => c.id == book.sources[room.id]).kind;

    final AddressBook deviceA = device();
    final AddressBook deviceB = device();
    await deviceA.sync();
    await deviceB.sync();
    check(kind(deviceB, alice)).equals(Kind.chats);

    final String id = deviceA.sources[alice.id]!;
    await deviceA.pin(id, true);
    await deviceA.setChannel(id, on: true);
    await deviceA.sync();
    await pumpEventQueue();
    check(cloud.data).isNotNull().contains("channel/$id");
    check(kind(deviceB, alice)).equals(Kind.channels);
    check(kind(deviceB, bob)).equals(Kind.chats);
    check(deviceB.channelMoves.unlock).deepEquals({id: true});
    check(deviceB.pinIds).deepEquals([id]);

    // A device set up afterwards has nothing but the synced book.
    final AddressBook restarted = device();
    await restarted.sync();
    check(kind(restarted, alice)).equals(Kind.channels);
    check(restarted.pinIds).deepEquals([id]);

    // Moving it back on the second device undoes it everywhere.
    await deviceB.setChannel(id, on: false);
    await deviceB.sync();
    await pumpEventQueue();
    check(kind(deviceA, alice)).equals(Kind.chats);
    check(kind(restarted, alice)).equals(Kind.chats);
    check(deviceA.pinIds).deepEquals([id]);
  });
  test(
    "concurrent sync calls coalesce instead of dropping recovery key",
    () async {
      final cloud = _FakeCloud()
        ..readError = "Unlock contact sync with recovery";
      addTearDown(cloud.close);
      final gate = Completer<void>();
      final RoomSummary room = _room(
        "!chat:beeper.com",
        "Chat",
        "tel:+15551111",
      );
      final book = AddressBook(
        MockLoom(),
        null,
        noLinks,
        remote: cloud.connect(gateFirstRead: gate),
      );
      addTearDown(book.dispose);
      book
        ..ready = true
        ..legacy = noLinks
        ..update([room]);

      final Future<void> first = book.sync();
      // Second call arrives while first is still awaiting readContacts().
      final Future<void> second = book.sync(recoveryKey: "TEST-RECOVERY-KEY");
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

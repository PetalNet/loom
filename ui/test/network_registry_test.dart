import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/ghost/ghost_store.dart";
import "package:loom_ui_shell/src/features/inbox/application/inbox_rows.dart";
import "package:loom_ui_shell/src/features/inbox/application/room_reads.dart";
import "package:loom_ui_shell/src/features/inbox/data/room_list.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/shared/storage.dart";

import "imessage_fake.dart";

const Direct _direct = (
  sender: "mailto:me@example.org",
  peer: "tel:+14155550100",
);

class _Session extends DeviceLoom {
  new() {
    list = [_work];
  }
  final writes = <String>[];

  @override
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  }) async => writes.add("read $roomId${private ? " privately" : ""}");
  @override
  Future<void> setMuted({required String roomId, required bool on}) async =>
      writes.add("mute $roomId");
}

final _work = RoomSummary(
  id: "!work",
  name: "Sam",
  lastMessage: "older",
  lastTs: BigInt.one,
  unread: BigInt.one,
  faces: const [],
  reactions: true,
  previewSettled: true,
  lastRead: false,
  encrypted: true,
  network: "signal",
  bridgeAccount: "work",
  dmIdentifiers: const ["tel:+1 (415) 555-0100"],
  isDirect: true,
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("same peer, distinct sending handles and replacement accounts have distinct opaque IDs", () {
    final String first = localRoomId(_direct, "one");
    check(first.contains(_direct.peer)).isFalse();
    check(first.contains(_direct.sender)).isFalse();
    check(first == localRoomId(_direct, "two")).isFalse();
    check(
      first ==
          localRoomId((
            sender: "mailto:other@example.org",
            peer: _direct.peer,
          ), "one"),
    ).isFalse();
    final session = _Session();
    final prefs = Control(session.userId(), null);
    addTearDown(prefs.dispose);
    final adapter = MatrixAdapter(session, prefs);
    // No other network stands in for one that isn't there.
    check(() => NetworkRegistry([adapter]).forRoom(first)).throws<StateError>();
    check(() => NetworkRegistry([adapter, adapter]).forRoom("!work"))
        .throws<StateError>();
  });

  /// The app with [session]'s chats, and what its iMessage worker says.
  ProviderContainer app(_Session session, OpenBubblesNetwork network) =>
      ProviderContainer.test(
        overrides: [
          accountProvider.overrideWithBuild((_, _) => session),
          openBubblesProvider.overrideWithValue(network),
          cacheStorageProvider.overrideWithValue(null),
          deviceSettingsProvider.overrideWithValue(null),
        ],
      );

  test("one directory and one inbox, whichever network a chat is on", () async {
    final s = _Session();
    final String id = localRoomId(_direct, login);
    final hike = "!${"c" * 64}:imessage.loom.localhost";
    s.list = [
      _work,
      appleRoom(
        _direct,
        name: "Sam",
        last: "latest",
        time: DateTime.fromMillisecondsSinceEpoch(3000),
        unread: 1,
      ),
      archiveRoom(hike, "The hike", last: "Archive", time: DateTime(1969)),
    ];
    final n = OpenBubblesNetwork();
    addTearDown(n.dispose);
    final ProviderContainer container = app(s, n);
    final ProviderSubscription<AsyncValue<IList<ThreadRow>>> rows = container
        .listen(inboxRowsProvider(s), (_, _) {});
    await container.read(roomListProvider(s).future);
    await container.pump();
    // Cross-network conversations stay separate unless explicitly combined.
    final IList<ThreadRow> separate = rows.read().requireValue;
    check(separate).length.equals(3);
    await container
        .read(addressBookProvider(s))
        .link(
          separate.singleWhere((r) => r.latest.roomId == id).contact,
          separate.singleWhere((r) => r.latest.roomId == _work.id).contact,
        );
    await container.pump();
    final ThreadRow merged = rows.read().requireValue.singleWhere(
      (r) => r.contact.routes.length == 2,
    );
    check(merged.contact.name).equals("Sam");
    check(merged.unread).equals(2);
    check(merged.latest.body).equals("latest");
    check(merged.latest.roomId).equals(id);
    final NetworkRegistry registry = container.read(networkRegistryProvider(s));
    check(registry.forRoom(id)).isA<ImessageAdapter>();
    check(registry.forRoom(hike)).isA<ImessageAdapter>();
    check(registry.forRoom(_work.id).deviceOnly).isFalse();
    final AsyncValue<Map<String, RoomSummary>> rooms = container.read(
      roomMapProvider(s),
    );
    // Nothing can be done in saved history.
    check(rooms.carries(hike, (_) => true)).isFalse();
    check(rooms.carries(id, (r) => r.reactions)).isTrue();
    // iMessage has no threads (#236).
    check(rooms.carries(id, (r) => r.threads)).isFalse();
    final AsyncValue<IList<ThreadRow>> account = container.read(
      inboxRowsProvider(s, account: "account:signal:work"),
    );
    check(account.requireValue.single.latest.body).equals("older");
    final AsyncValue<IList<ThreadRow>> apple = container.read(
      inboxRowsProvider(s, account: localApple),
    );
    check(apple.requireValue.map((r) => r.latest.roomId))
        .deepEquals([id, hike]);
    await container.read(addressBookProvider(s)).split(merged.contact);
    await container.pump();
    check(rows.read().requireValue).length.equals(3);
    check(s.writes).isEmpty();
  });

  test("reading tells the sender only where that was chosen", () async {
    final s = _Session();
    final String id = localRoomId(_direct, login);
    s.list = [_work, appleRoom(_direct, last: "latest", unread: 1)];
    final n = OpenBubblesNetwork();
    addTearDown(n.dispose);
    final ProviderContainer container = app(s, n)
      ..listen(inboxRowsProvider(s), (_, _) {});
    await container.read(roomListProvider(s).future);
    await container.pump();
    final Control prefs = container.read(controlProvider(s));
    final NetworkAdapter adapter = container
        .read(networkRegistryProvider(s))
        .forRoom(id);
    await adapter.markRead(id, null);
    await prefs.set("shareAppleReads", true, scope: roomScope(id));
    await adapter.markRead(id, null);
    await adapter.setMuted(id, true);
    check(s.writes).deepEquals(["read $id privately", "read $id", "mute $id"]);
    s.writes.clear();
    // Ghost Mode marks nothing as read, here or there.
    final GhostController ghost = container.read(ghostProvider(s));
    await ghost.setGlobal(ghostForever);
    await container.read(roomReadsProvider(s).notifier).mark(id);
    check(s.writes.where((w) => !w.endsWith("privately"))).isEmpty();
  });

  test("a new chat is offered from each own handle that has none", () async {
    final phone = ApplePhone()..handles = [robin.sender, "tel:+14155550177"];
    final s = _Session()..list = [_work, appleRoom(robin)];
    final n = OpenBubblesNetwork();
    addTearDown(n.dispose);
    final ProviderContainer container = app(s, n)
      ..listen(unifiedRoomsProvider(s), (_, _) {});
    await n.loadHistory();
    List<NewChatTarget> offered(List<String> handles) => container
        .read(networkRegistryProvider(s))
        .destinations(handles)
        .toList();
    check(offered([robin.peer])).isEmpty();
    await n.request("restore");
    await container.read(roomListProvider(s).future);
    await pumpEventQueue();
    final [NewChatTarget only] = offered([
      robin.peer,
      "Robin",
      // One's own handle is nobody to write to.
      robin.sender,
    ]);
    check(only.sender).equals("+14155550177");
    check(only.recipient).equals("+14155550123");
    final String made = localRoomId((
      sender: "tel:+14155550177",
      peer: robin.peer,
    ), login);
    check(await only.begin()).equals(made);
    await pumpEventQueue();
    check(offered([robin.peer])).isEmpty();
    only.release();
    await pumpEventQueue();
    check(s.asked).contains("drop $made");
    // Another login came in its place while the profile was open.
    phone.scope = "b" * 32;
    await n.request("poll");
    check(await only.begin()).isNull();
  });
}

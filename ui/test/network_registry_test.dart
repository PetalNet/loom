import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/ghost/ghost_store.dart";
import "package:loom_ui_shell/src/features/inbox/application/inbox_rows.dart";
import "package:loom_ui_shell/src/features/inbox/application/room_reads.dart";
import "package:loom_ui_shell/src/features/inbox/data/room_list.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/backup.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/people/application/people.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/shared/storage.dart";

const Direct _direct = (
  sender: "mailto:me@example.org",
  peer: "tel:+14155550100",
);

class _Session extends MockLoom {
  final writes = <String>[];
  @override
  Stream<List<RoomSummary>> rooms() => Stream.value([
    RoomSummary(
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
    ),
  ]);
  @override
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  }) async => writes.add(roomId);
  @override
  Future<void> setMuted({required String roomId, required bool on}) async =>
      writes.add(roomId);
  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) {
    writes.add(roomId);
    return Stream.value([]);
  }
}

class _Observed extends OpenBubblesNetwork {
  int listeners = 0;
  @override
  void addListener(void Function() listener) {
    super.addListener(listener);
    listeners++;
  }

  @override
  void removeListener(void Function() listener) {
    super.removeListener(listener);
    listeners--;
  }

  void poll() => notifyListeners();
}

void main() {
  test("local timeline and inbox projections share a listener and isolate backup refresh", () async {
    final network = _Observed();
    addTearDown(network.dispose);
    final session = _Session();
    final prefs = Control(session.userId(), null);
    addTearDown(prefs.dispose);
    final live = OpenBubblesAdapter(session, prefs, network, readOnly: false);
    final archive = OpenBubblesAdapter(session, prefs, network, readOnly: true);
    final Provider<
      (AsyncValue<IList<RoomSummary>>, AsyncValue<IList<RoomSummary>>)
    >
    provider = Provider((ref) => (live.rooms(ref), archive.rooms(ref)));
    var snapshots = 0;
    final Provider<Stream<IList<Event>>> archived = Provider((ref) {
      snapshots++;
      return archive.timeline(ref, "local:imessage:archive:test");
    });
    final c =
        ProviderContainer.test(
            overrides: [
              accountProvider.overrideWithBuild((_, _) => session),
              deviceSettingsProvider.overrideWithValue(null),
              openBubblesProvider.overrideWithValue(network),
            ],
          )
          ..listen(provider, (_, _) {})
          ..listen(archived, (_, _) {});
    check(network.listeners).equals(1);
    network.poll();
    await c.pump();
    check(snapshots).equals(1);
    network
      ..backup = const Backup(chats: [], skipped: 0)
      ..poll();
    await c.pump();
    check(snapshots).equals(2);
    check(network.listeners).equals(1);
  });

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
    check(() => NetworkRegistry([adapter]).forRoom(first)).throws<StateError>();
    check(() => NetworkRegistry([adapter, adapter]).forRoom("!work"))
        .throws<StateError>();
  });

  test(
    "one directory and one inbox, local controls never reach the session",
    () async {
      final s = _Session();
      final n = OpenBubblesNetwork();
      addTearDown(n.dispose);
      n.chats[_direct] = {
        "live": {
          "mine": false,
          "text": "latest",
          "time": 3000,
          "reactions": {_direct.sender: "heart"},
        },
        "backfill": {
          "mine": false,
          "status": "historical",
          "time": 100,
          "text": "history",
        },
      };
      n.backup = Backup(
        skipped: 0,
        chats: [
          BackupChat(
            id: "file",
            title: "Sam",
            messages: [
              BackupMessage(
                id: "past",
                sender: "Sam",
                text: "Archive",
                mine: false,
                time: DateTime(2000),
                hasAttachments: false,
              ),
            ],
          ),
        ],
      );
      final container = ProviderContainer.test(
        overrides: [
          accountProvider.overrideWithBuild((_, _) => s),
          openBubblesProvider.overrideWithValue(n),
          cacheStorageProvider.overrideWithValue(null),
          deviceSettingsProvider.overrideWithValue(null),
        ],
      );
      final ProviderSubscription<AsyncValue<IList<ThreadRow>>> rows = container
          .listen(inboxRowsProvider(s), (_, _) {});
      await container.read(roomListProvider(s).future);
      await container.pump();
      final ThreadRow merged = rows.read().requireValue.singleWhere(
        (r) => r.contact.routes.length == 2,
      );
      check(merged.contact.name).equals("Sam");
      check(merged.unread).equals(2);
      check(merged.latest.body).equals("latest");
      final String id = merged.latest.roomId;
      final NetworkRegistry registry = container.read(
        networkRegistryProvider(s),
      );
      final ThreadRow archive = rows.read().requireValue.singleWhere(
        (r) => r.contact.routes.length == 1,
      );
      check(registry.forRoom(archive.latest.roomId).chat.readOnly).isTrue();
      final AsyncValue<IList<ThreadRow>> account = container.read(
        inboxRowsProvider(s, account: "account:signal:work"),
      );
      check(account.requireValue.single.latest.body).equals("older");
      check(
        container
            .read(contactsProvider(s))
            .requireValue
            .singleWhere((p) => p.id == merged.contact.id)
            .routes,
      ).length.equals(2);
      final ProviderSubscription<AsyncValue<IList<Event>>> subscription =
          container.listen(timelineProvider(s, id), (_, _) {});
      await container.pump();
      final IList<Event> timeline = subscription.read().requireValue;
      check(timeline.first.body).equals("history");
      check(timeline.last.reactions["❤️"]!.single).equals(s.userId());
      final Control prefs = container.read(controlProvider(s));
      final GhostController ghost = container.read(ghostProvider(s));
      await ghost.setGlobal(ghostForever);
      final RoomReads reads = container.read(roomReadsProvider(s).notifier);
      await reads.mark(id);
      check(prefs.local("readThrough", roomScope(id))).isNull();
      await ghost.setGlobal(null);
      await reads.mark(id);
      await registry.forRoom(id).setMuted(id, true);
      await container.pump();
      final RoomSummary local = container
          .read(unifiedRoomsProvider(s))
          .requireValue
          .singleWhere((r) => r.id == id);
      check(local.muted).isTrue();
      // iMessage has no threads (#236).
      check(local.threads).isFalse();
      check(local.unread).equals(BigInt.zero);
      await container.read(addressBookProvider(s)).split(merged.contact);
      await container.pump();
      check(rows.read().requireValue).length.equals(3);
      check(s.writes).isEmpty();
    },
  );

  test("normalizes replies, edits, uncertain sends, native reactions and hidden targets", () {
    final String id = localRoomId(_direct, null);
    final rows = <String, Wire>{
      "a": {"mine": false, "time": 1, "text": "first"},
      "b": {
        "mine": true,
        "time": 2,
        "text": "edited",
        "edited": true,
        "replyTo": "a",
        "status": "uncertain",
      },
      "c": {
        "mine": true,
        "time": 3,
        "text": "Location: 38.60000, -90.20000\ngeo:38.600000,-90.200000",
      },
    };
    final List<Event> events = localEvents("me", id, _direct, rows);
    check(events[1].reply!.body).equals("first");
    check(events[1].reply!.sender).equals(_direct.peer);
    check(events[1].reply!.senderName).equals("+14155550100");
    check(events[1].edited).isTrue();
    check(events[1].rejected).isNotNull();
    check(events.last.geo).equals("geo:38.600000,-90.200000");
    check(
      localEvents(
        "me",
        id,
        _direct,
        rows,
        hidden: (key) => key == "a",
      ).first.reply!.body,
    ).isNull();
  });
}

import "dart:convert";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/inbox/data/room_list.dart";
import "package:loom_ui_shell/src/features/networks/chat_adapter.dart";
import "package:loom_ui_shell/src/features/networks/matrix_chat.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:shared_preferences/shared_preferences.dart";

import "imessage_fake.dart";

/// A Matrix room and a bridged one, as the core gives them.
class _Rooms extends MockLoom {
  @override
  Stream<List<RoomSummary>> rooms() => Stream.value([
    _room("!matrix:example.org", threads: true),
    _room("!sms:example.org", threads: false),
  ]);
}

RoomSummary _room(String id, {required bool threads}) => RoomSummary(
  id: id,
  name: id,
  lastRead: false,
  unread: BigInt.zero,
  previewSettled: true,
  encrypted: false,
  network: "matrix",
  dmIdentifiers: const [],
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
  faces: const [],
  reactions: true,
  threads: threads,
);

Event _event({required String? eventId}) => Event(
  id: "1",
  roomId: "!matrix:example.org",
  eventId: eventId,
  body: "Lunch?",
  time: DateTime(2026),
  delivery: Delivery.received,
  sender: "@noor:example.org",
  readers: [],
  reactions: {},
  myReactions: {},
  tapbacks: {},
);

void main() {
  test("a thread needs a sent message and a network that has threads", () {
    final session = MockLoom();
    final matrix = MatrixChatAdapter(session);
    final RoomSummary plain = _room("!matrix:example.org", threads: true);
    final RoomSummary sms = _room("!sms:example.org", threads: false);
    final Event sent = _event(eventId: r"$lunch");
    check(matrix.canThread(sent, plain)).isTrue();
    check(matrix.canThread(sent, null)).isTrue();
    check(matrix.canThread(sent, sms)).isFalse();
    check(matrix.canThread(_event(eventId: null), plain)).isFalse();
    // iMessage has none, which its rooms say like any other's.
    final prefs = Control(session.userId(), null);
    addTearDown(prefs.dispose);
    final network = OpenBubblesNetwork();
    addTearDown(network.dispose);
    final ChatAdapter apple = ImessageAdapter(
      session,
      prefs,
      network,
      null,
    ).chat;
    check(apple.canThread(sent, appleRoom(robin))).isFalse();
  });

  test("the saved room list keeps which networks have threads", () async {
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final session = _Rooms();
    final container = ProviderContainer.test(
      overrides: [deviceSettingsProvider.overrideWithValue(prefs)],
    )..listen(roomListProvider(session), (_, _) {});
    await container.read(roomListProvider(session).future);
    await pumpEventQueue();
    final String saved = PrefsStorage(prefs)
        .read(roomCacheKey(session.userId()))!
        .data;
    check([for (final m in jsonDecode(saved) as List) (m as Map)["thr"]])
        .deepEquals([true, false]);

    // Read back before the core has said anything.
    final offline = _Silent();
    await PrefsStorage(prefs).write(
      roomCacheKey(offline.userId()),
      jsonEncode([
        ...jsonDecode(saved) as List,
        // One from before Loom knew of threads.
        {
          "id": "!old:example.org",
          "name": "Old",
          "unread": 0,
          "e2ee": true,
          "dm": true,
        },
      ]),
      offlineCache,
    );
    final later = ProviderContainer.test(
      overrides: [deviceSettingsProvider.overrideWithValue(prefs)],
    );
    final ProviderSubscription<AsyncValue<IList<RoomSummary>>> rooms = later
        .listen(roomListProvider(offline), (_, _) {});
    await later.pump();
    check([for (final r in rooms.read().value!) r.threads])
        .deepEquals([true, false, true]);
  });
}

class _Silent extends MockLoom {
  @override
  Stream<List<RoomSummary>> rooms() => const Stream.empty();
}

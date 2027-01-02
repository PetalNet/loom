import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/data/event_cache.dart";
import "package:loom_ui_shell/src/features/conversation/domain/room_events.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

/// An entry as the core sends it. A room change (#241) has a kind for its
/// icon and its whole line as the body.
TimelineEntry _entry(String id, String kind, String body) => TimelineEntry(
  id: id,
  sender: "@noor:x",
  senderName: "Noor",
  body: body,
  ts: BigInt.from(1741003200000 + id.codeUnitAt(0) * 1000),
  isOwn: false,
  kind: kind,
  edited: false,
  eventId: "\$$id",
  reactions: {},
  myReactions: [],
  reactionStates: {},
  reactionBridge: {},
  tapbacks: {},
  readBy: [],
  readReceipts: [],
);

const _changes = [
  ("a", "state_join", "Noor invited Sam"),
  ("b", "state_leave", "Sam left"),
  ("c", "state_profile", "Noor changed their name to Nour"),
  ("d", "state_room", "Nour named the chat “Book club”"),
  ("e", "state_lock", "Nour turned on encryption"),
];

List<TimelineEntry> _timeline() => [
  _entry("0", "text", "Before"),
  for (final (id, kind, body) in _changes) _entry(id, kind, body),
  // Permissions and the like: the core has no line for them.
  _entry("f", "state", ""),
  _entry("g", "text", "After"),
];

/// A session whose every room has [_timeline].
class _Session extends MockLoom {
  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) =>
      Stream.value(_timeline());
}

void main() {
  test("room changes are left out unless they are turned on", () {
    final List<Event> events = RoomEvents("@me:x", "!room:x")(_timeline());
    check(events.map((e) => e.body)).deepEquals(["Before", "After"]);
  });

  test(
    "turned on, each is a system line and an empty one is still left out",
    () {
      final List<Event> events = RoomEvents(
        "@me:x",
        "!room:x",
        roomChanges: true,
      )(_timeline());
      check(events.map((e) => e.body)).deepEquals([
        "Before",
        for (final (_, _, body) in _changes) body,
        "After",
      ]);
      check(events.where((e) => isRoomChange(e.kind)).map((e) => e.delivery))
          .every((d) => d.equals(Delivery.system));
      check(events.where((e) => isRoomChange(e.kind)).length).equals(5);
    },
  );

  test("turned off, lines already in the offline cache are left out", () {
    final List<Event> shown = RoomEvents("@me:x", "!room:x", roomChanges: true)(
      _timeline(),
    );
    final String cache = timelineToCache(shown);
    check(timelineFromCache(cache, roomChanges: false).map((e) => e.body))
        .deepEquals(["Before", "After"]);
    final IList<Event> kept = timelineFromCache(cache, roomChanges: true);
    check(kept.map((e) => e.body)).deepEquals(shown.map((e) => e.body));
    check(kept.where((e) => isRoomChange(e.kind)).map((e) => e.delivery))
        .every((d) => d.equals(Delivery.system));
  });

  test("the offline cache keeps the newest 60 events", () {
    final String cache = timelineToCache(
      RoomEvents("@me:x", "!room:x")([
        for (var i = 0; i < 70; i++)
          _entry(String.fromCharCode(0x100 + i), "text", "Line $i"),
      ]),
    );
    final IList<Event> events = timelineFromCache(cache, roomChanges: false);
    check(events.length).equals(60);
    check(events.first.body).equals("Line 10");
    check(events.last.body).equals("Line 69");
  });

  test("the setting shows and hides them in an open chat", () async {
    final session = _Session();
    final container = ProviderContainer.test(
      overrides: previewOverrides(session),
    );
    final String room = session.book.contacts.first.routes.first.roomId;
    final ProviderSubscription<AsyncValue<IList<Event>>> sub = container.listen(
      timelineProvider(session, room),
      (_, _) {},
    );
    Future<List<String>> bodies() async {
      await pumpEventQueue();
      return [
        for (final e in sub.read().value ?? const IListConst<Event>([])) e.body,
      ];
    }

    check(await bodies()).deepEquals(["Before", "After"]);
    final Control prefs = container.read(controlProvider(session));
    check(prefs.value(roomChangesKey, true)).isTrue();
    check(prefs.value(roomChangesKey, false)).isFalse();
    await prefs.set(roomChangesKey, true);
    check(await bodies()).deepEquals([
      "Before",
      for (final (_, _, body) in _changes) body,
      "After",
    ]);
    final String matrix = session.book.contacts
        .firstWhere((p) => p.id == "theo")
        .routes
        .first
        .roomId;
    final ProviderSubscription<AsyncValue<IList<Event>>> native = container
        .listen(timelineProvider(session, matrix), (_, _) {});
    await prefs.set("roomChangesMatrixOnly", true);
    check(await bodies()).deepEquals(["Before", "After"]);
    check(native.read().requireValue.map((e) => e.body)).deepEquals([
      "Before",
      for (final (_, _, body) in _changes) body,
      "After",
    ]);
    await prefs.set("roomChangesMatrixOnly", null);
    check(await bodies()).contains("Sam left");
    await prefs.set(roomChangesKey, null);
    check(await bodies()).deepEquals(["Before", "After"]);
  });

  testWidgets("each kind of change is a quiet line with its own icon", (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(420, 1200));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final session = MockLoom();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    final String room = person.routes.first.roomId;
    final List<Event> events = RoomEvents("@me:x", room, roomChanges: true)(
      _timeline(),
    );
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: ProviderContainer.test(
          overrides: [
            ...previewOverrides(session),
            mergedConversationProvider(
              session,
              person.id,
            ).overrideWith((ref) => AsyncData(events.toIList())),
          ],
        ),
        child: MaterialApp(
          home: Conversation(person: person, initialRoom: room),
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    IconData? iconOf(String body) {
      final Finder row = find.ancestor(
        of: find.text(body),
        matching: find.byType(Row),
      );
      final Finder icons = find.descendant(
        of: row.first,
        matching: find.byType(Icon),
      );
      return icons.evaluate().isEmpty ? null : t.widget<Icon>(icons.first).icon;
    }

    const Map<String, IconData> icons = {
      "state_join": Symbols.person_add_rounded,
      "state_leave": Symbols.person_remove_rounded,
      "state_profile": Symbols.badge_rounded,
      "state_room": Symbols.edit_rounded,
      "state_lock": Symbols.shield_lock_rounded,
    };
    for (final (_, kind, body) in _changes) {
      check(because: body, find.text(body).evaluate()).length.equals(1);
      check(because: body, iconOf(body)).equals(icons[kind]);
    }
  });
}

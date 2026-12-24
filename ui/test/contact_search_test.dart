import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/message_search.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart"
    show roomMapProvider;
import "package:loom_ui_shell/src/features/people/presentation/contact_profile.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_search_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

/// A session whose server search is scripted, and which notes each ask.
class _Searched extends MockLoom {
  final asked = <({List<String> rooms, String term, String? nextBatch})>[];
  List<MessageSearchPage> pages = [];
  bool down = false;
  int paged = 0;

  /// Rooms the server can read.
  final open = <String>{};

  @override
  Stream<List<RoomSummary>> rooms() => super.rooms().map(
    (list) => [
      for (final r in list)
        if (open.contains(r.id)) _open(r) else r,
    ],
  );

  @override
  Future<MessageSearchPage> searchMessages({
    required List<String> rooms,
    required String term,
    String? nextBatch,
  }) async {
    asked.add((rooms: rooms, term: term, nextBatch: nextBatch));
    if (down) throw StateError("unreachable");
    return pages.removeAt(0);
  }

  @override
  Future<bool> paginateBack({
    required String roomId,
    required int count,
  }) async {
    paged++;
    return true;
  }
}

void main() {
  final session = _Searched();
  // Someone with one chat, so each test has one way to search.
  final person = session.book.contacts.firstWhere(
    (p) => p.kind == Kind.chats && p.routes.length == 1,
  );
  final room = person.routes.first.roomId;

  setUp(() {
    session
      ..asked.clear()
      ..pages = []
      ..down = false
      ..open.clear()
      ..paged = 0;
  });

  Event event(
    String id,
    String body, {
    int day = 1,
    bool own = false,
    String kind = "text",
  }) => Event(
    id: id,
    roomId: room,
    eventId: "\$$id",
    body: body,
    time: DateTime(2026, 3, day, 12),
    delivery: own ? Delivery.sent : Delivery.received,
    sender: own ? session.userId() : "@ines:example.org",
    senderName: own ? null : "Ines",
    kind: kind,
    readers: [],
    reactions: {},
    myReactions: {},
    tapbacks: {},
  );

  final loaded = [
    event("a", "The ferry leaves at nine", day: 2),
    event("b", "FERRY tickets are booked", day: 4, own: true),
    event("c", "Bring the kite", day: 3),
    event("d", "Unable to decrypt", day: 5, kind: "utd"),
    event("e", "Ines renamed the ferry group", kind: "state_room"),
  ];

  test("a device search reads only people's words, newest first", () {
    final found = searchLoaded(loaded, " Ferry ");
    check(found.map((m) => m.id)).deepEquals(["b", "a"]);
    check(found.first.sender).isNull();
    check(found.last.sender).equals("Ines");
    check(searchLoaded(loaded, "  ")).isEmpty();
    check(
      searchableCount(loaded),
    ).equals((readable: 3, undecrypted: 1));
  });

  test("what could not be searched is said in plain words", () {
    // Every chat searched by the server: nothing to say.
    check(
      searchLimits(
        encrypted: 0,
        open: 2,
        serverFailed: false,
        readable: 0,
        undecrypted: 0,
        complete: true,
      ),
    ).isNull();
    check(
      searchLimits(
        encrypted: 1,
        open: 0,
        serverFailed: false,
        readable: 40,
        undecrypted: 2,
        complete: false,
        since: "Mar 2, 2026",
      ),
    ).equals(
      "This chat is end-to-end encrypted, so the server cannot search it. "
      "Loom searched only the 40 messages loaded on this device, back to "
      "Mar 2, 2026. Earlier messages are not searched until they are "
      "loaded. 2 messages this device could not decrypt were skipped.",
    );
    check(
      searchLimits(
        encrypted: 1,
        open: 1,
        serverFailed: false,
        readable: 1,
        undecrypted: 0,
        complete: true,
      ),
    ).equals(
      "The server cannot search end-to-end encrypted chats. In those, Loom "
      "searched the 1 message on this device, which is all of them.",
    );
    check(
      searchLimits(
        encrypted: 0,
        open: 1,
        serverFailed: true,
        readable: 12,
        undecrypted: 0,
        complete: false,
      ),
    ).isNotNull().startsWith("The server did not answer the search. ");
  });

  Future<ProviderContainer> show(
    WidgetTester t, {
    required bool encrypted,
  }) async {
    await t.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => t.binding.setSurfaceSize(null));
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    late ProviderContainer scope;
    if (!encrypted) session.open.add(room);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          timelineProvider(session, room).overrideWithBuild(
            (ref, notifier) => Stream.value(loaded.toIList()),
          ),
          mergedConversationProvider(
            session,
            person.id,
          ).overrideWithValue(AsyncData(loaded.toIList())),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              scope = ProviderScope.containerOf(context);
              final rooms = ref.watch(roomMapProvider(session));
              if (!rooms.containsKey(room)) return const SizedBox.shrink();
              return ContactSearchPage(session: session, person: person);
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    return scope;
  }

  testWidgets(
    "an encrypted chat is searched on the device, and the page says so",
    (t) async {
      await show(t, encrypted: true);

      // Said before anything is typed.
      check(
        find.textContaining(
          "This chat is end-to-end encrypted, so the server cannot search "
          "it. Loom searched only the 3 messages loaded on this device, "
          "back to Mar 1, 2026.",
        ),
      ).findsOne();
      check(
        find.textContaining("1 message this device could not decrypt"),
      ).findsOne();

      await t.enterText(find.byType(TextField), "ferry");
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      check(session.asked).isEmpty();
      check(find.byType(ListTile)).findsExactly(2);
      check(find.text("You")).findsOne();
      check(find.text("Ines")).findsOne();

      // Loading reaches the chat's start: nothing earlier is left unread,
      // and the button that could do no more is gone.
      await t.tap(find.text("Load earlier messages"));
      await t.pumpAndSettle();
      check(session.paged).equals(1);
      check(find.text("Load earlier messages")).findsNothing();
      check(find.textContaining("which is all of them")).findsOne();

      await t.enterText(find.byType(TextField), "harbour");
      await t.pumpAndSettle();
      check(find.text("No matches")).findsOne();
    },
  );

  testWidgets("a chat that is not encrypted is searched by the server", (
    t,
  ) async {
    session.pages = [
      MessageSearchPage(
        hits: [
          MessageHit(
            roomId: room,
            eventId: r"$old",
            sender: "@ines:example.org",
            body: "Last ferry of the season",
            ts: BigInt.from(DateTime.utc(2024, 6).millisecondsSinceEpoch),
          ),
        ],
        nextBatch: "more",
      ),
      MessageSearchPage(
        hits: [
          MessageHit(
            roomId: room,
            eventId: r"$older",
            sender: session.userId(),
            body: "Is the ferry running?",
            ts: BigInt.from(DateTime.utc(2023, 6).millisecondsSinceEpoch),
          ),
        ],
      ),
    ];
    final scope = await show(t, encrypted: false);
    // Nothing is out of the server's reach, so there is nothing to warn of.
    check(find.textContaining("encrypted")).findsNothing();
    check(find.text("Load earlier messages")).findsNothing();

    await t.enterText(find.byType(TextField), "fer");
    await t.pump(const Duration(milliseconds: 100));
    await t.enterText(find.byType(TextField), "ferry");
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    // Asked once, when the typing paused, and only about this room.
    check(session.asked).length.equals(1);
    check(session.asked.single.rooms).deepEquals([room]);
    check(session.asked.single.term).equals("ferry");
    check(session.asked.single.nextBatch).isNull();
    check(find.byType(ListTile)).findsOne();

    await t.tap(find.text("Show earlier matches"));
    await t.pumpAndSettle();
    check(session.asked.last.nextBatch).equals("more");
    check(find.byType(ListTile)).findsExactly(2);
    check(find.text("Show earlier matches")).findsNothing();

    // A hit hands every hit to the chat, which opens on the one tapped.
    await t.tap(find.textContaining("Is the"));
    await t.pumpAndSettle();
    final found = scope.read(foundInChatProvider);
    check(found).isNotNull();
    check(found!.keys).deepEquals([(room, r"$old"), (room, r"$older")]);
    check(found.at).equals(1);
    check(find.byType(Conversation)).findsOne();
    check(find.text("2 of 2")).findsOne();
  });

  testWidgets("a server that does not answer leaves the device search", (
    t,
  ) async {
    session.down = true;
    await show(t, encrypted: false);
    await t.enterText(find.byType(TextField), "ferry");
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    check(session.asked).length.equals(1);
    check(find.byType(ListTile)).findsExactly(2);
    check(
      find.textContaining("The server did not answer the search."),
    ).findsOne();
  });

  testWidgets("the contact page opens its search", (t) async {
    await t.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: Builder(
            builder: (context) => FilledButton(
              onPressed: () => openContactProfile(context, session, person),
              child: const Text("Open profile"),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text("Open profile"));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Search messages"));
    await t.pumpAndSettle();
    check(find.byType(ContactSearchPage)).findsOne();
    check(find.text("Search messages with ${person.name}")).findsOne();
  });

  testWidgets("the chat steps through hits handed to it, by event ID", (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => t.binding.setSurfaceSize(null));
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          mergedConversationProvider(
            session,
            person.id,
          ).overrideWithValue(AsyncData(loaded.toIList())),
        ],
        child: MaterialApp(
          home: Conversation(
            session: session,
            person: person,
            initialRoom: room,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    check(find.byTooltip("Older match")).findsNothing();

    final scope = ProviderScope.containerOf(
      t.element(find.byType(Conversation)),
    );
    // The server names a message by its event ID; the loaded timeline by
    // its row.
    scope
        .read(foundInChatProvider.notifier)
        .show(rooms: {room}, keys: [(room, "b"), (room, r"$a")], at: 0);
    await t.pumpAndSettle();
    check(find.text("1 of 2")).findsOne();
    await t.tap(find.byTooltip("Older match"));
    await t.pumpAndSettle();
    check(find.text("2 of 2")).findsOne();

    await t.tap(find.byTooltip("Done"));
    await t.pumpAndSettle();
    check(find.byTooltip("Older match")).findsNothing();
    check(scope.read(foundInChatProvider)).isNull();
  });
}

RoomSummary _open(RoomSummary r) => RoomSummary(
  faces: r.faces,
  avatar: r.avatar,
  reactions: r.reactions,
  id: r.id,
  name: r.name,
  unread: r.unread,
  previewSettled: r.previewSettled,
  lastRead: r.lastRead,
  encrypted: false,
  network: r.network,
  dmIdentifiers: r.dmIdentifiers,
  isDirect: r.isDirect,
  markedUnread: r.markedUnread,
  invite: r.invite,
  isSpace: r.isSpace,
  isChannel: r.isChannel,
  isBridgeBot: r.isBridgeBot,
  favourite: r.favourite,
  lowPriority: r.lowPriority,
  muted: r.muted,
  archived: r.archived,
  lastTs: r.lastTs,
  lastMessage: r.lastMessage,
);

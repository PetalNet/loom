import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show Override;
import "package:loom_ui_shell/src/components/unfold.dart";
import "package:loom_ui_shell/src/features/conversation/application/message_search.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline_view.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart"
    show roomMapProvider;
import "package:loom_ui_shell/src/features/people/application/people.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_profile.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_search_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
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

  /// What paging back brings, and whether it reached the chat's start.
  bool Function(String room)? onPage;
  final pagedRooms = <String>[];

  @override
  Future<bool> paginateBack({
    required String roomId,
    required int count,
  }) async {
    paged++;
    pagedRooms.add(roomId);
    return onPage?.call(roomId) ?? true;
  }
}

void main() {
  final session = _Searched();
  // Someone with one chat, so each test has one way to search.
  final Contact person = session.book.contacts.firstWhere(
    (p) => p.kind == Kind.chats && p.routes.length == 1,
  );
  final String room = person.routes.first.roomId;

  setUp(() {
    session
      ..asked.clear()
      ..pages = []
      ..down = false
      ..open.clear()
      ..paged = 0
      ..pagedRooms.clear()
      ..onPage = null;
  });

  Event event(
    String id,
    String body, {
    int day = 1,
    bool own = false,
    String kind = "text",
    String? inRoom,
  }) => Event(
    id: id,
    roomId: inRoom ?? room,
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

  final List<Event> loaded = [
    event("a", "The ferry leaves at nine", day: 2),
    event("b", "FERRY tickets are booked", day: 4, own: true),
    event("c", "Bring the kite", day: 3),
    event("d", "Unable to decrypt", day: 5, kind: "utd"),
    event("e", "Ines renamed the ferry group", kind: "state_room"),
  ];

  test("a device search reads only people's words, newest first", () {
    final List<FoundMessage> found = searchLoaded(loaded, " Ferry ");
    check(found.map((m) => m.id)).deepEquals(["b", "a"]);
    check(found.first.sender).isNull();
    check(found.last.sender).equals("Ines");
    check(searchLoaded(loaded, "  ")).isEmpty();
    check(searchableCount(loaded)).equals((readable: 3, undecrypted: 1));
  });

  test("a message found by the server and on the device is listed once", () {
    // The server names a message by its event ID, the device by its row.
    final List<FoundMessage> server = serverFound(
      [
        MessageHit(
          roomId: room,
          eventId: r"$a",
          sender: "@ines:example.org",
          body: "The ferry leaves at nine",
          ts: BigInt.from(loaded.first.time.millisecondsSinceEpoch),
        ),
      ],
      me: session.userId(),
      name: (_, _) => "Ines",
    );
    final List<FoundMessage> found = mergeFound(
      server,
      searchLoaded(loaded, "ferry"),
    );
    check(found.map((m) => m.id)).deepEquals(["b", r"$a"]);
  });

  test("a date no calendar holds does not take the hits down", () {
    final List<FoundMessage> found = serverFound(
      [
        MessageHit(
          roomId: room,
          eventId: r"$far",
          sender: "@ines:example.org",
          body: "The ferry",
          ts: BigInt.parse("18446744073709551615"),
        ),
      ],
      me: session.userId(),
      name: (_, _) => "Ines",
    );
    check(found.single.time).equals(
      DateTime.fromMillisecondsSinceEpoch(8640000000000000, isUtc: true),
    );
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
    // A chat the room list calls open, but which was kept from the server.
    check(
      searchLimits(
        encrypted: 0,
        open: 0,
        unsure: 1,
        serverFailed: false,
        readable: 3,
        undecrypted: 0,
        complete: true,
      ),
    ).equals(
      "Loom could not confirm that this chat is unencrypted, so it kept the "
      "search off the server. Loom searched the 3 messages on this device, "
      "which is all of them.",
    );
    check(
      searchLimits(
        encrypted: 1,
        open: 1,
        unsure: 2,
        serverFailed: false,
        readable: 3,
        undecrypted: 0,
        complete: true,
      ),
    ).equals(
      "The server cannot search end-to-end encrypted chats. Loom could not "
      "confirm that 2 of these chats are unencrypted, so it kept the search "
      "for them off the server. In those, Loom searched the 3 messages on "
      "this device, which is all of them.",
    );
  });

  Future<ProviderContainer> show(
    WidgetTester t, {
    required bool encrypted,
    Stream<IList<Event>> Function()? timeline,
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
            (ref, notifier) =>
                timeline?.call() ?? Stream.value(loaded.toIList()),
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
              final Map<String, RoomSummary> rooms =
                  ref.watch(roomMapProvider(session)).value ?? const {};
              if (!rooms.containsKey(room)) return const SizedBox.shrink();
              return ContactSearchPage(person: person);
            },
          ),
        ),
      ),
    );
    if (timeline == null) {
      await t.pumpAndSettle();
    } else {
      // The bar over a chat still opening never settles.
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
    }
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
      check(find.textContaining("1 message this device could not decrypt"))
          .findsOne();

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

  testWidgets("a chat still opening is not said to hold no match", (t) async {
    var timeline = StreamController<IList<Event>>();
    addTearDown(() => timeline.close());
    await show(t, encrypted: true, timeline: () => timeline.stream);
    await t.enterText(find.byType(TextField), "harbour");
    await t.pump(const Duration(seconds: 1));
    check(find.text("No matches")).findsNothing();
    check(find.textContaining("0 messages")).findsNothing();
    check(find.byType(LinearProgressIndicator)).findsOne();

    timeline.addError(StateError("offline"));
    await t.pumpAndSettle();
    check(find.text("No matches")).findsNothing();
    check(find.text("Can't load these messages")).findsOne();
    check(find.textContaining("0 messages")).findsNothing();

    unawaited(timeline.close());
    timeline = StreamController()..add(loaded.toIList());
    await t.tap(find.text("Try again"));
    await t.pumpAndSettle();
    check(find.text("No matches")).findsOne();
  });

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
        rooms: [room],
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
        rooms: [room],
      ),
    ];
    final ProviderContainer scope = await show(t, encrypted: false);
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
    final ChatMatches? found = scope.read(foundInChatProvider);
    check(found).isNotNull();
    check(found!.keys).deepEquals([(room, r"$old"), (room, r"$older")]);
    check(found.at).equals(1);
    check(find.byType(Conversation)).findsOne();
    check(find.text("2 of 2")).findsOne();
  });

  testWidgets(
    "a chat kept from the server is searched on the device, and says so",
    (t) async {
      // The room list calls the chat open; the core could not confirm it,
      // sent nothing and says the server answered for no room.
      session.pages = [const MessageSearchPage(hits: [], rooms: [])];
      await show(t, encrypted: false);
      await t.enterText(find.byType(TextField), "ferry");
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      check(session.asked).length.equals(1);
      check(find.byType(ListTile)).findsExactly(2);
      check(
        find.textContaining(
          "Loom could not confirm that this chat is unencrypted, so it kept "
          "the search off the server.",
        ),
      ).findsOne();
      check(find.text("Load earlier messages")).findsOne();
    },
  );

  testWidgets(
    "only hits in the rooms asked about are listed, each under its sender",
    (t) async {
      MessageHit hit(String id, String sender, {String? inRoom}) => MessageHit(
        roomId: inRoom ?? room,
        eventId: id,
        sender: sender,
        body: "The ferry, said $id",
        ts: BigInt.from(DateTime.utc(2024, 6).millisecondsSinceEpoch),
      );
      session.pages = [
        MessageSearchPage(
          hits: [
            hit(r"$here", "@moss:example.org"),
            hit(r"$elsewhere", "@ines:example.org", inRoom: "!other:x"),
          ],
          nextBatch: "more",
          rooms: [room, "!other:x"],
        ),
        // The same token again: there is no further page to ask for.
        MessageSearchPage(
          hits: [hit(r"$unasked", "@ines:example.org", inRoom: "!other:x")],
          nextBatch: "more",
          rooms: [room],
        ),
      ];
      await show(t, encrypted: false);
      await t.enterText(find.byType(TextField), "ferry");
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      check(find.byType(ListTile)).findsOne();
      check(find.textContaining(r"said $here")).findsOne();
      // Someone else's message in this person's chat is not given the
      // person's name.
      check(find.text("moss")).findsOne();
      check(find.text(person.name)).findsNothing();
      check(find.textContaining("could not confirm")).findsNothing();

      await t.tap(find.text("Show earlier matches"));
      await t.pumpAndSettle();
      check(session.asked).length.equals(2);
      check(find.byType(ListTile)).findsOne();
      check(find.text("Show earlier matches")).findsNothing();
    },
  );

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
    check(find.textContaining("The server did not answer the search."))
        .findsOne();
  });

  testWidgets(
    "a server that stops answering does not list its hits a second time",
    (t) async {
      session.pages = [
        MessageSearchPage(
          hits: [
            MessageHit(
              roomId: room,
              eventId: r"$a",
              sender: "@ines:example.org",
              body: "The ferry leaves at nine",
              ts: BigInt.from(loaded.first.time.millisecondsSinceEpoch),
            ),
          ],
          nextBatch: "more",
          rooms: [room],
        ),
      ];
      await show(t, encrypted: false);
      await t.enterText(find.byType(TextField), "ferry");
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      check(find.byType(ListTile)).findsOne();

      // The next page fails: the loaded messages are searched as well, and
      // the one the server already found is among them.
      session.down = true;
      await t.tap(find.text("Show earlier matches"));
      await t.pumpAndSettle();
      check(find.textContaining("The server did not answer the search."))
          .findsOne();
      check(find.byType(ListTile)).findsExactly(2);
      check(find.textContaining("leaves at nine")).findsOne();
    },
  );

  testWidgets("the contact page opens its search", (t) async {
    await t.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: Builder(
            builder: (context) => FilledButton(
              onPressed: () => openContactProfile(context, person),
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

  /// The one chat open on [who], whose loaded messages are [history].
  Future<ProviderContainer> chat(
    WidgetTester t,
    Contact who,
    ValueNotifier<IList<Event>> history, {
    String? initialRoom,
  }) async {
    await t.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => t.binding.setSurfaceSize(null));
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final List<Override> overrides = [
      ...previewOverrides(session),
      mergedConversationProvider(session, who.id).overrideWith((ref) {
        history.addListener(ref.invalidateSelf);
        ref.onDispose(() => history.removeListener(ref.invalidateSelf));
        return AsyncData(history.value);
      }),
    ];
    // A chat opens on people already loaded, as from the inbox.
    await t.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          home: Consumer(
            builder: (_, ref, _) {
              ref.watch(contactsProvider(session));
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          home: Conversation(
            person: who,
            initialRoom: initialRoom ?? who.routes.first.roomId,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    return ProviderScope.containerOf(t.element(find.byType(Conversation)));
  }

  /// The message the chat jumped to and lit up.
  (String, String)? lit(ProviderContainer scope, Contact who) =>
      scope.read(timelineViewProvider(session, who.id)).flash;

  testWidgets("the chat steps through hits handed to it, by event ID", (
    t,
  ) async {
    final ProviderContainer scope = await chat(
      t,
      person,
      ValueNotifier(loaded.toIList()),
    );
    check(find.byTooltip("Older match")).findsNothing();

    // The server names a message by its event ID; the loaded timeline by
    // its row.
    scope
        .read(foundInChatProvider.notifier)
        .show(rooms: {room}, keys: [(room, "b"), (room, r"$a")], at: 0);
    await t.pumpAndSettle();
    check(find.text("1 of 2")).findsOne();
    check(lit(scope, person)).equals((room, "b"));
    await t.tap(find.byTooltip("Older match"));
    await t.pumpAndSettle();
    check(find.text("2 of 2")).findsOne();
    check(lit(scope, person)).equals((room, "a"));

    await t.tap(find.byTooltip("Done"));
    await t.pumpAndSettle();
    check(find.byTooltip("Older match")).findsNothing();
    check(scope.read(foundInChatProvider)).isNull();
    check(lit(scope, person)).isNull();
  });

  /// More messages than a screen holds, so the chat is not at its top and
  /// pages back for nothing but a hit.
  List<Event> screens(String inRoom, String about) => [
    for (var i = 0; i < 40; i++)
      event(
        "$about$i",
        "A long note about the $about, number $i",
        day: 10 + i,
        inRoom: inRoom,
      ),
  ];

  testWidgets("a hit older than what is loaded is paged back to", (t) async {
    final ValueNotifier<IList<Event>> history = ValueNotifier(
      screens(room, "kite").toIList(),
    );
    // Two pages back: the first brings something else, the second the hit.
    final List<Event> earlier = [
      event("filler", "Nothing about boats", day: 0),
      event("old", "Last ferry of the season", day: -1),
    ];
    session.onPage = (_) {
      if (earlier.isNotEmpty) {
        history.value = [earlier.removeAt(0), ...history.value].toIList();
      }
      return false;
    };
    final ProviderContainer scope = await chat(t, person, history);
    check(session.paged).equals(0);
    check(find.text("Last ferry of the season")).findsNothing();

    scope
        .read(foundInChatProvider.notifier)
        .show(rooms: {room}, keys: [(room, r"$old")], at: 0);
    await t.pumpAndSettle();
    check(find.text("1 of 1")).findsOne();
    check(earlier).isEmpty();
    check(find.text("Last ferry of the season")).findsOne();
    check(lit(scope, person)).equals((room, "old"));
  });

  testWidgets("a hit that is nowhere stops the paging at the chat's start", (
    t,
  ) async {
    session.onPage = (_) => true;
    final ProviderContainer scope = await chat(
      t,
      person,
      ValueNotifier(screens(room, "kite").toIList()),
    );
    check(session.paged).equals(0);
    scope
        .read(foundInChatProvider.notifier)
        .show(rooms: {room}, keys: [(room, r"$nowhere")], at: 0);
    await t.pumpAndSettle();
    check(session.paged).equals(1);
    check(lit(scope, person)).isNull();
  });

  testWidgets(
    "a hit in another of the person's chats moves the chat to that one",
    (t) async {
      final Contact both = session.book.contacts.firstWhere(
        (p) => p.kind == Kind.chats && p.routes.length == 2,
      );
      final String first = both.routes.first.roomId;
      final String second = both.routes.last.roomId;
      // Neither chat has anything earlier, and says so each time it is
      // asked.
      session.onPage = (_) => false;
      final ValueNotifier<IList<Event>> history = ValueNotifier(
        [...screens(first, "pier"), ...screens(second, "quay")].toIList(),
      );
      final ProviderContainer scope = await chat(
        t,
        both,
        history,
        initialRoom: first,
      );
      // One network at a time.
      final Control prefs = scope.read(controlProvider(session));
      await prefs.set("combined", false);
      addTearDown(() => prefs.set("combined", null));
      await t.pumpAndSettle();
      check(find.textContaining("pier, number 39")).findsOne();
      check(find.textContaining("quay")).findsNothing();

      scope
          .read(foundInChatProvider.notifier)
          .show(
            rooms: {first, second},
            keys: [(first, "pier20"), (second, r"$quay20")],
            at: 0,
          );
      await t.pumpAndSettle();
      check(lit(scope, both)).equals((first, "pier20"));

      await t.tap(find.byTooltip("Older match"));
      await t.pumpAndSettle();
      check(find.text("2 of 2")).findsOne();
      check(find.textContaining("quay, number 20")).findsOne();
      check(find.textContaining("pier")).findsNothing();
      check(lit(scope, both)).equals((second, "quay20"));

      await t.tap(find.byTooltip("Newer match"));
      await t.pumpAndSettle();
      check(find.text("1 of 2")).findsOne();
      check(find.textContaining("pier, number 20")).findsOne();
      check(find.textContaining("quay")).findsNothing();
      check(lit(scope, both)).equals((first, "pier20"));
      // Nothing went looking for a hit in the chat it is not in.
      check(session.pagedRooms).isEmpty();
    },
  );

  testWidgets("the match bar opens and closes with the timeline", (t) async {
    final ProviderContainer scope = await chat(
      t,
      person,
      ValueNotifier(loaded.toIList()),
    );
    final Finder bar = find.ancestor(
      of: find.text("1 of 2"),
      matching: find.byType(Unfold),
    );

    scope
        .read(foundInChatProvider.notifier)
        .show(rooms: {room}, keys: [(room, "b"), (room, "a")], at: 0);
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    final double opening = t.getSize(bar).height;
    await t.pumpAndSettle();
    final double open = t.getSize(bar).height;
    check(open).isGreaterThan(40);
    check(opening)
      ..isGreaterThan(0)
      ..isLessThan(open);

    await t.tap(find.byTooltip("Done"));
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    // Still there, saying what it said, while it closes.
    check(t.getSize(bar).height)
      ..isGreaterThan(0)
      ..isLessThan(open);
    await t.pumpAndSettle();
    check(bar).findsNothing();
  });

  testWidgets("with reduced motion the match bar is there at once", (t) async {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final ProviderContainer scope = await chat(
      t,
      person,
      ValueNotifier(loaded.toIList()),
    );
    scope
        .read(foundInChatProvider.notifier)
        .show(rooms: {room}, keys: [(room, "b"), (room, "a")], at: 0);
    await t.pump();
    await t.pump();
    final Finder bar = find.ancestor(
      of: find.text("1 of 2"),
      matching: find.byType(Unfold),
    );
    check(t.getSize(bar).height).isGreaterThan(40);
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

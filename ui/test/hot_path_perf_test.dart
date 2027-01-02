import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:flutter/gestures.dart" show TapGestureRecognizer;
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/experimental/persist.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/features/conversation/application/derived.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/body_blocks.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/body_text.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/inbox/application/inbox_rows.dart";
import "package:loom_ui_shell/src/features/inbox/application/room_flags.dart";
import "package:loom_ui_shell/src/features/inbox/application/room_reads.dart";
import "package:loom_ui_shell/src/features/inbox/data/room_list.dart";
import "package:loom_ui_shell/src/features/media/application/media.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/people/application/people.dart";
import "package:loom_ui_shell/src/features/people/domain/people_book.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

import "black_png.dart";

RoomSummary _room(
  String id, {
  String name = "Alex",
  String? avatar,
  String? lastMessage,
  String? lastSender,
  BigInt? lastTs,
  bool lastRead = false,
  int unread = 0,
  bool markedUnread = false,
  bool isDirect = true,
  bool invite = false,
  bool asked = false,
  String? inviter,
  bool isSpace = false,
  bool isChannel = false,
  String? server,
  bool isBridgeBot = false,
  String network = "matrix",
  String? bridgeHost,
  String? bridgeAccount,
  String? dmUser,
  String? loneMember,
  int? memberCount,
  List<String> dmIdentifiers = const [],
  bool favourite = false,
  double? pinOrder,
  List<String>? agentMembers,
  bool localBridge = false,
  bool muted = false,
  bool archived = false,
  bool lowPriority = false,
}) => RoomSummary(
  id: id,
  name: name,
  avatar: avatar,
  lastMessage: lastMessage,
  lastSender: lastSender,
  lastTs: lastTs,
  previewSettled: true,
  lastRead: lastRead,
  unread: BigInt.from(unread),
  encrypted: true,
  network: network,
  bridgeHost: bridgeHost,
  bridgeAccount: bridgeAccount,
  dmIdentifiers: dmIdentifiers,
  dmUser: dmUser,
  loneMember: loneMember,
  memberCount: memberCount,
  isDirect: isDirect,
  markedUnread: markedUnread,
  invite: invite,
  asked: asked,
  inviter: inviter,
  isSpace: isSpace,
  isChannel: isChannel,
  server: server,
  isBridgeBot: isBridgeBot,
  favourite: favourite,
  pinOrder: pinOrder,
  lowPriority: lowPriority,
  muted: muted,
  archived: archived,
  localBridge: localBridge,
  faces: const [],
  reactions: true,
  agentMembers: agentMembers,
);

class _StreamSession extends MockLoom {
  final _rooms = StreamController<List<RoomSummary>>.broadcast();
  List<RoomSummary>? _latest;

  void emit(List<RoomSummary> rooms) {
    _latest = rooms;
    _rooms.add(rooms);
  }

  @override
  Stream<List<RoomSummary>> rooms() async* {
    if (_latest case final current?) yield current;
    yield* _rooms.stream;
  }

  void close() => unawaited(_rooms.close());
}

class _MediaSession extends MockLoom {
  new(this.payloads);
  final Map<String, Uint8List> payloads;

  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async => payloads[source]!;
}

void main() {
  test("room cache follows replacement, reordering and removal", () {
    final encoder = RoomCacheEncoder();
    final RoomSummary a = _room("a", lastMessage: "old");
    final RoomSummary b = _room("b", lastMessage: "line\n2");
    final RoomSummary changed = _room("a", lastMessage: '"new"', unread: 1);
    encoder.encode([a, b]);
    final List<Map<String, Object?>> rows = (jsonDecode(
      encoder.encode([b, changed]),
    ) as List).cast<Map<String, Object?>>();
    check(rows.map((r) => r["id"]).toList()).deepEquals(["b", "a"]);
    check(rows.first["body"]).equals("line\n2");
    check(rows.last["body"]).equals('"new"');
    check(rows.last["unread"]).equals(1);
    check(encoder.encode([])).equals("[]");
  });

  test("merged routes take the newest preview and only pending badges", () {
    const contact = Contact(
      id: "alex",
      name: "Alex",
      kind: Kind.chats,
      routes: [
        Endpoint(roomId: "old", network: Network.voice, handle: "Alex"),
        Endpoint(roomId: "new", network: Network.signal, handle: "Alex"),
      ],
    );
    const book = PeopleBook([contact], {});
    final ThreadRow row = book
        .inbox(
          "me",
          [
            _room("new", lastMessage: "Here", muted: true, markedUnread: true),
            _room("old", unread: 8, archived: true),
          ],
          readRooms: {"old"},
          asked: {
            "new": (muted: null, archived: true, low: null, marked: null),
          },
        )
        .single;
    check(row.latest.body).equals("Here");
    check(row.unread).equals(1);
    check(row.folder).equals(Folder.archive);
    check(row.muted).isFalse();
  });

  testWidgets("Channels builds a large server only as it scrolls into view", (
    t,
  ) async {
    final session = _StreamSession();
    addTearDown(session.close);
    t.view.physicalSize = const Size(420, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    session.emit([
      for (var i = 0; i < 64; i++)
        _room(
          "!channel$i:test",
          name: "Topic $i",
          isDirect: false,
          isChannel: true,
          server: "Field test",
          network: "discord",
          lastTs: BigInt.from(1000 - i),
        ),
    ]);
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
    check(find.text("Topic 0")).findsOne();
    check(find.text("Topic 63")).findsNothing();
    await t.tap(find.byTooltip("Field test"));
    await t.pumpAndSettle();
    check(find.text("Topic 0")).findsOne();
    check(find.text("Topic 63")).findsNothing();
    await t.scrollUntilVisible(
      find.text("Topic 63"),
      600,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await t.pumpAndSettle();
    check(find.text("Topic 63")).findsOne();
  });

  group("AddressBook.update structural diff", () {
    test(
      "skips rebuild and notification when only dynamic message fields change",
      () {
        final book = AddressBook(MockLoom(), null, noLinks);
        addTearDown(book.dispose);
        var notifications = 0;
        book.addListener(() => notifications++);

        final RoomSummary r1 = _room(
          "!r1:example.org",
          name: "Noor",
          dmUser: "@noor:example.org",
          lastMessage: "hello",
          lastTs: BigInt.from(1000),
        );
        final RoomSummary r2 = _room(
          "!r2:example.org",
          name: "Sam",
          dmUser: "@sam:example.org",
          lastMessage: "hey",
          lastTs: BigInt.from(2000),
        );
        book.update([r2, r1]);
        check(notifications).equals(1);
        final List<Contact> initialCards = book.cards;

        // Only dynamic per-message fields change, and r1 moves to the top.
        final RoomSummary r1Updated = _room(
          "!r1:example.org",
          name: "Noor",
          dmUser: "@noor:example.org",
          lastMessage: "new message",
          lastSender: "@noor:example.org",
          lastTs: BigInt.from(3000),
          unread: 3,
          lastRead: true,
          markedUnread: true,
          muted: true,
          archived: true,
          lowPriority: true,
        );
        book.update([r1Updated, r2]);
        check(notifications).equals(1);
        check(identical(book.cards, initialCards)).isTrue();
        // Even on early return, rooms holds the latest snapshot.
        check(book.rooms.first.lastMessage).equals("new message");
        check(book.rooms.first.unread).equals(BigInt.from(3));
      },
    );

    test("rebuilds and notifies whenever any structural field changes", () {
      final book = AddressBook(MockLoom(), null, noLinks);
      addTearDown(book.dispose);
      var notifications = 0;
      book.addListener(() => notifications++);

      final RoomSummary base = _room(
        "!r1:example.org",
        name: "Noor",
        dmUser: "@noor:example.org",
      );
      book.update([base]);
      check(notifications).equals(1);

      final List<RoomSummary> mutations = [
        _room("!r1:example.org", name: "Noor B", dmUser: "@noor:example.org"),
        _room(
          "!r1:example.org",
          name: "Noor B",
          avatar: "mxc://example.org/a",
          dmUser: "@noor:example.org",
        ),
        _room(
          "!r1:example.org",
          name: "Noor B",
          avatar: "mxc://example.org/a",
          isDirect: false,
          dmUser: "@noor:example.org",
        ),
        _room(
          "!r1:example.org",
          name: "Noor B",
          avatar: "mxc://example.org/a",
          isDirect: false,
          loneMember: "@noor:example.org",
          dmUser: "@noor:example.org",
        ),
        _room(
          "!r1:example.org",
          name: "Noor B",
          avatar: "mxc://example.org/a",
          isDirect: false,
          loneMember: "@noor:example.org",
          isChannel: true,
          dmUser: "@noor:example.org",
        ),
        _room(
          "!r1:example.org",
          name: "Noor B",
          avatar: "mxc://example.org/a",
          isDirect: false,
          loneMember: "@noor:example.org",
          isChannel: true,
          server: "Guild",
          dmUser: "@noor:example.org",
        ),
        _room(
          "!r1:example.org",
          name: "Noor B",
          avatar: "mxc://example.org/a",
          isDirect: false,
          loneMember: "@noor:example.org",
          isChannel: true,
          server: "Guild",
          favourite: true,
          pinOrder: 0.5,
          dmUser: "@noor:example.org",
        ),
        _room(
          "!r1:example.org",
          name: "Noor B",
          avatar: "mxc://example.org/a",
          isDirect: false,
          loneMember: "@noor:example.org",
          isChannel: true,
          server: "Guild",
          favourite: true,
          pinOrder: 0.5,
          memberCount: 3,
          agentMembers: const ["@bot:example.org"],
          dmUser: "@noor:example.org",
        ),
        _room(
          "!r1:example.org",
          name: "Noor B",
          avatar: "mxc://example.org/a",
          isDirect: false,
          loneMember: "@noor:example.org",
          isChannel: true,
          server: "Guild",
          favourite: true,
          pinOrder: 0.5,
          memberCount: 3,
          agentMembers: const ["@bot:example.org"],
          dmIdentifiers: const ["tel:+15550100"],
          dmUser: "@noor:example.org",
        ),
        _room(
          "!r1:example.org",
          name: "Noor B",
          avatar: "mxc://example.org/a",
          isDirect: false,
          loneMember: "@noor:example.org",
          isChannel: true,
          server: "Guild",
          favourite: true,
          pinOrder: 0.5,
          memberCount: 3,
          agentMembers: const ["@bot:example.org"],
          dmIdentifiers: const ["tel:+15550100"],
          localBridge: true,
          dmUser: "@noor:example.org",
        ),
      ];
      var expected = 1;
      for (final next in mutations) {
        book.update([next]);
        expected++;
        check(notifications).equals(expected);
      }

      // Flipping ready also rebuilds even with identical rooms.
      book
        ..ready = true
        ..update(book.rooms);
      expected++;
      check(notifications).equals(expected);
    });

    test(
      "rebuilds when a merged contact's rooms swap relative order (chipOrder)",
      () {
        final book = AddressBook(MockLoom(), null, noLinks);
        addTearDown(book.dispose);
        var notifications = 0;
        book.addListener(() => notifications++);

        final RoomSummary sms = _room(
          "!sms:example.org",
          name: "Noor",
          network: "gvoice",
          bridgeAccount: '["gvoice","own"]',
          dmIdentifiers: const ["tel:+15550199"],
        );
        final RoomSummary duplicate = _room(
          "!duplicate:example.org",
          name: "Noor",
          network: "gvoice",
          bridgeAccount: '["gvoice","own"]',
          dmIdentifiers: const ["tel:+15550199"],
        );
        book.update([sms, duplicate]);
        check(notifications).equals(1);
        check(
          book.cards.single.routes.map((r) => r.roomId).toList(),
        ).deepEquals(["!sms:example.org", "!duplicate:example.org"]);

        // The second room gets a newer message and moves ahead of SMS -> must rebuild!
        book.update([duplicate, sms]);
        check(notifications).equals(2);
        check(
          book.cards.single.routes.map((r) => r.roomId).toList(),
        ).deepEquals(["!duplicate:example.org", "!sms:example.org"]);
      },
    );
  });

  group("narrowed contactsProvider & lightweight _unreadAmong", () {
    test(
      "unrelated contact changes do not rebuild contactByIdProvider or chipOrderProvider",
      () async {
        final session = _StreamSession();
        addTearDown(session.close);
        final container = ProviderContainer.test(
          overrides: [accountProvider.overrideWithBuild((_, _) => session)],
        )..listen(contactsProvider(session), (_, _) {});
        final RoomSummary noor = _room(
          "!noor:example.org",
          name: "Noor",
          dmUser: "@noor:example.org",
        );
        final RoomSummary sam = _room(
          "!sam:example.org",
          name: "Sam",
          dmUser: "@sam:example.org",
        );
        session.emit([noor, sam]);
        await pumpEventQueue();

        final String noorId = container
            .read(contactsProvider(session))
            .requireValue
            .firstWhere((c) => c.name == "Noor")
            .id;

        var contactNotifies = 0;
        var chipNotifies = 0;
        container
          ..listen(
            contactByIdProvider((session, noorId)),
            (_, _) => contactNotifies++,
          )
          ..listen(
            chipOrderProvider(session, noorId),
            (_, _) => chipNotifies++,
          );

        // Structural change on Sam (unrelated contact) + brand-new room.
        session.emit([
          noor,
          _room("!sam:example.org", name: "Sam Renamed", dmUser: "@sam:example.org"),
          _room("!kai:example.org", name: "Kai", dmUser: "@kai:example.org"),
        ]);
        await pumpEventQueue();

        check(contactNotifies).equals(0);
        check(chipNotifies).equals(0);
      },
    );

    test(
      "channelsUnread and agentsUnread match inbox rules without building rows",
      () async {
        final session = _StreamSession();
        addTearDown(session.close);
        final container = ProviderContainer.test(
          overrides: [accountProvider.overrideWithBuild((_, _) => session)],
        )
          ..listen(channelsUnreadProvider(session), (_, _) {})
          ..listen(agentsUnreadProvider(session), (_, _) {});

        final AddressBook book = container.read(addressBookProvider(session));
        await book.addAgentRule("@*-agent:example.org");

        // Muted channel and archived agent should NOT light their dots.
        session.emit([
          _room(
            "!ch1:example.org",
            name: "general",
            isDirect: false,
            isChannel: true,
            unread: 2,
            muted: true,
          ),
          _room(
            "!ag1:example.org",
            name: "Helper",
            dmUser: "@helper-agent:example.org",
            unread: 1,
            archived: true,
          ),
        ]);
        await pumpEventQueue();
        check(container.read(channelsUnreadProvider(session))).isFalse();
        check(container.read(agentsUnreadProvider(session))).isFalse();

        // Unmuting the channel lights Channels; marking agent unread lights Agents.
        session.emit([
          _room(
            "!ch1:example.org",
            name: "general",
            isDirect: false,
            isChannel: true,
            unread: 2,
          ),
          _room(
            "!ag1:example.org",
            name: "Helper",
            dmUser: "@helper-agent:example.org",
            markedUnread: true,
          ),
        ]);
        await pumpEventQueue();
        check(container.read(channelsUnreadProvider(session))).isTrue();
        check(container.read(agentsUnreadProvider(session))).isTrue();

        // Optimistic roomFlags mute turns the dot off immediately.
        unawaited(
          container
              .read(roomFlagsProvider(session).notifier)
              .change(
                "!ch1:example.org",
                RoomFlag.muted,
                want: true,
                send: () async {},
              ),
        );
        check(container.read(channelsUnreadProvider(session))).isFalse();

        // Optimistic roomReads hides the agent unread dot immediately.
        unawaited(
          container.read(roomReadsProvider(session).notifier).mark(
            "!ag1:example.org",
          ),
        );
        await pumpEventQueue();
        check(container.read(agentsUnreadProvider(session))).isFalse();
      },
    );
  });

  group("PrefsStorage deduplication and coalescing", () {
    const opts = StorageOptions();

    test("skips duplicate identical writes", () async {
      SharedPreferences.setMockInitialValues({});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      var seals = 0;
      final storage = PrefsStorage(
        prefs,
        seal: CacheSeal({}, (_, plain) async {
          seals++;
          return "enc:$plain";
        }),
      );
      await storage.write("rooms.v2.@a:x", "v1", opts);
      await storage.write("rooms.v2.@a:x", "v1", opts);
      await storage.write("rooms.v2.@a:x", "v1", opts);
      check(seals).equals(1);

      await storage.write("rooms.v2.@a:x", "v2", opts);
      check(seals).equals(2);
      check(storage.read("rooms.v2.@a:x")?.data).equals("v2");
    });

    test(
      "coalesces rapid writes to high-frequency cache keys and flushes on demand",
      () async {
        SharedPreferences.setMockInitialValues({});
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        var seals = 0;
        final storage = PrefsStorage(
          prefs,
          coalesce: const Duration(seconds: 2),
          seal: CacheSeal({}, (_, plain) async {
            seals++;
            return "enc:$plain";
          }),
        );
        final start = DateTime(2026, 1, 1, 12);
        await withClock(Clock.fixed(start), () async {
          // Leading edge writes immediately.
          await storage.write("timeline.@a:x.!r", "v1", opts);
          check(seals).equals(1);
          check(prefs.getString("cache.timeline.@a:x.!r")!).contains("enc:v1");

          // Rapid subsequent updates are coalesced in memory.
          await storage.write("timeline.@a:x.!r", "v2", opts);
          await storage.write("timeline.@a:x.!r", "v3", opts);
          await storage.write("timeline.@a:x.!r", "v4", opts);
          check(seals).equals(1);
          // Read-your-own-writes still returns the newest queued payload.
          check(storage.read("timeline.@a:x.!r")?.data).equals("v4");

          // Non-cache keys (like reads.*) still write immediately.
          await storage.write("reads.@a:x", "r1", opts);
          await storage.write("reads.@a:x", "r2", opts);
          check(seals).equals(3);

          // Explicit flush writes pending cache entries immediately.
          await storage.flush();
          check(seals).equals(4);
          check(prefs.getString("cache.timeline.@a:x.!r")!).contains("enc:v4");
        });
      },
    );

    test("reverting a coalesced write back to persisted value skips flush", () async {
      SharedPreferences.setMockInitialValues({});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      var seals = 0;
      final storage = PrefsStorage(
        prefs,
        coalesce: const Duration(seconds: 2),
        seal: CacheSeal({}, (_, plain) async {
          seals++;
          return "enc:$plain";
        }),
      );
      final start = DateTime(2026, 1, 1, 12);
      await withClock(Clock.fixed(start), () async {
        await storage.write("address.v1.@a:x", "same", opts);
        check(seals).equals(1);
        await storage.write("address.v1.@a:x", "transient", opts);
        await storage.write("address.v1.@a:x", "same", opts);
        await storage.flush();
        check(seals).equals(1);
      });
    });
  });

  group("useLinkedBody memoization & MessageRow control select", () {
    testWidgets(
      "useLinkedBody memoizes across rebuilds with fresh onRoom closure and invalidates on state/style changes",
      (t) async {
        final seen = <List<BodyBlock>>[];
        final opened = <String>[];
        var tick = 0;
        var linkColor = const Color(0xff0055ff);
        var style = const TextStyle(fontSize: 15);
        Typer? Function(String)? mentioned = (_) =>
            const Typer(userId: "@noor:example.org", name: "Noor");

        Widget harness() => MaterialApp(
          home: HookBuilder(
            builder: (_) {
              final version = tick;
              final List<BodyBlock> blocks = useLinkedBody(
                "hi",
                style,
                link: linkColor,
                html:
                    '<p><a href="https://matrix.to/#/@noor:example.org">Noor</a> '
                    '<a href="https://matrix.to/#/!room:example.org">room</a> '
                    "<span data-mx-spoiler>secret</span></p>",
                mentioned: mentioned,
                onRoom: (link) => opened.add("v$version:${link.address}"),
              );
              seen.add(blocks);
              return const SizedBox.shrink();
            },
          ),
        );

        await t.pumpWidget(harness());
        check(seen).length.equals(1);

        // Rebuild with a brand-new onRoom closure and identical inputs -> same instance!
        tick = 1;
        await t.pumpWidget(harness());
        check(seen).length.equals(2);
        check(identical(seen[0], seen[1])).isTrue();

        // Tapping the room link invokes the LATEST onRoom closure (v1, not stale v0).
        final List<InlineSpan> children = seen[1].first.span.children!;
        final TextSpan roomSpan = children.whereType<TextSpan>().firstWhere(
          (s) => s.text == "room",
        );
        (roomSpan.recognizer! as TapGestureRecognizer).onTap!();
        check(opened).deepEquals(["v1:!room:example.org"]);

        // Tapping spoiler reveals it and produces fresh blocks.
        final TextSpan spoilerSpan = children.whereType<TextSpan>().firstWhere(
          (s) => s.text == "secret",
        );
        (spoilerSpan.recognizer! as TapGestureRecognizer).onTap!();
        await t.pump();
        check(seen.length).isGreaterThan(2);
        check(identical(seen[1], seen.last)).isFalse();

        // Changing style invalidates memoization.
        final List<BodyBlock> beforeStyle = seen.last;
        style = const TextStyle(fontSize: 18);
        await t.pumpWidget(harness());
        check(identical(beforeStyle, seen.last)).isFalse();

        // Changing mentioned callback invalidates memoization.
        final List<BodyBlock> beforeMention = seen.last;
        mentioned = (_) =>
            const Typer(userId: "@noor:example.org", name: "Noor Updated");
        await t.pumpWidget(harness());
        check(identical(beforeMention, seen.last)).isFalse();

        // Changing link color invalidates memoization.
        final List<BodyBlock> beforeLink = seen.last;
        linkColor = const Color(0xffcc0000);
        await t.pumpWidget(harness());
        check(identical(beforeLink, seen.last)).isFalse();
      },
    );

    testWidgets("unrelated Control writes do not rebuild MessageRow", (
      t,
    ) async {
      final session = MockLoom();
      final Contact person = session.book.contacts.first;
      await t.pumpWidget(
        ProviderScope(
          overrides: [...previewOverrides(session)],
          child: MaterialApp(home: Conversation(person: person)),
        ),
      );
      await t.pumpAndSettle();
      check(
        find
            .byWidgetPredicate((w) => "${w.runtimeType}" == "MessageRow")
            .evaluate(),
      ).isNotEmpty();

      final ProviderContainer container = ProviderScope.containerOf(
        t.element(find.byType(Conversation)),
      );
      final Control control = container.read(controlProvider(session));

      var messageRowRebuilds = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        final name = "${e.widget.runtimeType}";
        if (name == "MessageRow" || name == "_MessageRow") {
          messageRowRebuilds++;
        }
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);

      await control.set("typing", false);
      await t.pumpAndSettle();
      check(messageRowRebuilds).equals(0);

      // Updating quick reactions (6 unique entries) DOES rebuild the rows.
      await control.set(
        "reaction.quick",
        jsonEncode(["🔥", "👍", "🎉", "😂", "😮", "😢"]),
      );
      await t.pumpAndSettle();
      debugOnRebuildDirtyWidget = null;
      check(messageRowRebuilds).isGreaterThan(0);
    });
  });

  group("mediaPixelsProvider header-only sizing", () {
    testWidgets(
      "reads dimensions via pictureSize without decoding full bitmap",
      (t) async {
        // 30000x30000 PNG would fail tileImage with PictureTooLarge if decoded;
        // pictureSize reads only the header and returns its dimensions cleanly.
        final Uint8List huge = blackPng(30000, 30000);
        final Uint8List turned = base64Decode(
          "/9j/4AAQSkZJRgABAQAAAQABAAD/4QAiRXhpZgAATU0AKgAAAAgAAQESAAMAAAABAAYA"
          "AAAAAAD/2wBDACgcHiMeGSgjISMtKygwPGRBPDc3PHtYXUlkkYCZlo+AjIqgtObDoKra"
          "rYqMyP/L2u71////m8H////6/+b9//j/wAALCAACAAMBAREA/8QAFAABAAAAAAAAAAAA"
          "AAAAAAAABf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AFf/Z",
        );
        final session = _MediaSession({
          "huge": huge,
          "turned": turned,
          "bad": Uint8List.fromList([1, 2, 3, 4]),
        });
        final container = ProviderContainer.test(
          overrides: [accountProvider.overrideWithBuild((_, _) => session)],
        );

        final Size? hugeSize = await t.runAsync(
          () => container.read(mediaPixelsProvider(session, "huge").future),
        );
        check(hugeSize).equals(const Size(30000, 30000));

        final Size? turnedSize = await t.runAsync(
          () => container.read(mediaPixelsProvider(session, "turned").future),
        );
        check(turnedSize).equals(const Size(2, 3));

        // Invalid bytes fall through to tile decode fallback and surface an error.
        final Object? err = await t.runAsync<Object?>(() async {
          try {
            await container.read(mediaPixelsProvider(session, "bad").future);
            return null;
          } on Object catch (e) {
            return e;
          }
        });
        check(err).isNotNull();
      },
    );
  });
}

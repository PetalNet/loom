import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:loom_ui_shell/src/features/composer/application/room_drafts.dart";
import "package:loom_ui_shell/src/features/conversation/application/chat.dart";
import "package:loom_ui_shell/src/features/conversation/application/composer.dart";
import "package:loom_ui_shell/src/features/conversation/application/message_actions.dart";
import "package:loom_ui_shell/src/features/conversation/application/message_search.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline_row.dart";
import "package:loom_ui_shell/src/features/conversation/data/event_cache.dart";
import "package:loom_ui_shell/src/features/conversation/domain/room_events.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/chat_controls.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/chat_header.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/chat_history.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/composer_bar.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/hover_actions.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_dialogs.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_row.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/thread_header.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/thread_summary.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/timeline_divider.dart";
import "package:loom_ui_shell/src/features/ghost/ghost_store.dart";
import "package:loom_ui_shell/src/features/inbox/application/room_reads.dart";
import "package:loom_ui_shell/src/features/media/data/media_drafts.dart";
import "package:loom_ui_shell/src/features/media/presentation/shared_media.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/push/application/push.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";
import "package:shared_preferences/shared_preferences.dart";

import "chat_scope.dart";

const _room = "!theo-matrix:example.org";

/// The preview with threads in Theo's chat. [threads] is whether her network
/// carries them.
class _Loom extends MockLoom {
  new({this.threads = true});
  final bool threads;

  /// Files sent to a thread, and to the chat.
  final files = <(String? thread, String name)>[];

  /// Set to have a thread open at its latest replies, with the rest to load.
  int? pageSize;
  int pages = 1;
  final _paged = StreamController<void>.broadcast(sync: true);
  final marked = <String>[];

  @override
  Stream<List<RoomSummary>> rooms() => super.rooms().map(
    (rooms) => [
      for (final r in rooms)
        if (threads) r else _without(r),
    ],
  );

  @override
  MockThread inThread(String root) => _Thread(this, root);

  @override
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  }) {
    marked.add(roomId);
    return super.markRead(roomId: roomId, private: private, upTo: upTo);
  }

  @override
  Future<void> sendMedia({
    required String roomId,
    required List<int> bytes,
    required String filename,
    required String mimetype,
    String? caption,
    int? width,
    int? height,
    int? durationMs,
    List<double>? waveform,
    MediaThumbnail? thumbnail,
    String? replyTo,
  }) async => files.add((null, filename));
}

class _Thread extends MockThread {
  const new(_Loom super.loom, super.root);
  _Loom get _loom => loom as _Loom;

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) {
    final int? size = _loom.pageSize;
    if (size == null) return super.timeline(roomId: roomId);
    return Stream.multi((sink) {
      var all = const <TimelineEntry>[];
      void add() {
        final int shown = size * _loom.pages;
        sink.add(all.sublist(shown >= all.length ? 0 : all.length - shown));
      }

      final List<StreamSubscription<void>> subs = [
        super.timeline(roomId: roomId).listen((list) {
          all = list;
          add();
        }),
        _loom._paged.stream.listen((_) => add()),
      ];
      sink.onCancel = () => Future.wait([for (final s in subs) s.cancel()]);
    });
  }

  @override
  Future<bool> paginateBack({required String roomId, required int count}) {
    if (_loom.pageSize == null) return Future.syncValue(true);
    _loom.pages++;
    _loom._paged.add(null);
    return Future.syncValue(_loom.pages >= 6);
  }

  @override
  Future<void> sendMedia({
    required String roomId,
    required List<int> bytes,
    required String filename,
    required String mimetype,
    String? caption,
    int? width,
    int? height,
    int? durationMs,
    List<double>? waveform,
    MediaThumbnail? thumbnail,
    String? replyTo,
  }) async {
    _loom
      ..files.add((root, filename))
      ..post(
        roomId,
        filename,
        thread: root,
        media: MediaInfo(
          source: "brick",
          filename: filename,
          mimetype: mimetype,
          width: 64,
          height: 64,
          size: BigInt.from(bytes.length),
        ),
      );
  }
}

RoomSummary _without(RoomSummary r) => RoomSummary(
  id: r.id,
  name: r.name,
  lastRead: r.lastRead,
  unread: r.unread,
  previewSettled: true,
  encrypted: r.encrypted,
  network: r.network,
  dmIdentifiers: r.dmIdentifiers,
  isDirect: r.isDirect,
  markedUnread: false,
  invite: false,
  isSpace: false,
  isChannel: r.isChannel,
  isBridgeBot: false,
  favourite: r.favourite,
  lowPriority: false,
  muted: false,
  archived: false,
  faces: const [],
  reactions: true,
  lastMessage: r.lastMessage,
  lastTs: r.lastTs,
  threads: false,
);

@Dependencies([
  currentChat,
  chatRoute,
  shownRoom,
  shownTimeline,
  chatRooms,
  chatConnection,
  networkNames,
  heard,
  chatAdapter,
  chatControls,
  Composer,
  ChatHistory,
  currentRowKey,
  chatOffline,
  MessageActions,
  MessageDialogs,
])
void main() {
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    MediaDrafts.reset();
  });

  /// What the chat holds, or the thread under [root].
  Future<List<TimelineEntry>> held(
    WidgetTester t,
    _Loom loom, {
    String? root,
    String room = _room,
  }) async => (await t.runAsync(
    () => (root == null ? loom : loom.inThread(root))
        .timeline(roomId: room)
        .first,
  ))!;

  Contact theo(_Loom loom) =>
      loom.book.contacts.firstWhere((p) => p.id == "theo");

  /// A chat of Theo's with one message, "Where do we eat?", and [replies] in
  /// its thread.
  (_Loom, String root) seed({
    int replies = 3,
    bool own = false,
    bool threads = true,
  }) {
    final loom = _Loom(threads: threads);
    final String root = loom.post(_room, "Where do we eat?", own: own);
    for (var n = 1; n <= replies; n++) {
      loom.post(_room, "Answer $n", thread: root, own: n.isEven);
    }
    return (loom, root);
  }

  Future<void> show(
    WidgetTester t,
    _Loom loom, {
    Contact? person,
    Size window = const Size(390, 844),
    ThemeData? theme,
    bool still = false,
  }) async {
    t.view.physicalSize = window;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("dev.petalnet.loom/media_drafts"),
      (_) async => null,
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(loom),
          deviceSettingsProvider.overrideWithValue(prefs),
        ],
        child: MaterialApp(
          theme: theme,
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(disableAnimations: still),
            child: child!,
          ),
          home: Conversation(person: person ?? theo(loom), initialRoom: _room),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  final Finder pill = find.descendant(
    of: find.byType(ThreadSummaryPill),
    matching: find.textContaining(RegExp(r"repl(y|ies)$")),
  );
  final Finder header = find.byType(ThreadHeader);
  Finder text(String s) => find.textContaining(s, findRichText: true);

  Future<void> openThreadFrom(WidgetTester t) async {
    await t.tap(pill);
    await t.pumpAndSettle();
    check(header).findsOne();
  }

  Future<void> type(WidgetTester t, String words) async {
    await t.enterText(find.byType(EditableText), words);
    await t.pump(const Duration(seconds: 1));
  }

  Future<void> send(WidgetTester t, String words) async {
    await type(t, words);
    await t.tap(find.byTooltip("Send message"));
    await t.pumpAndSettle();
  }

  group("the summary", () {
    testWidgets("says how many replies and the latest, and opens the thread", (
      t,
    ) async {
      final (_Loom loom, _) = seed();
      loom.post(_room, "Nobody answered this");
      await show(t, loom);
      // One message has a thread, so one summary is drawn.
      check(pill).findsOne();
      check(find.text("3 replies")).findsOne();
      check(text("Answer 3")).findsOne();
      check(text("Answer 1")).findsNothing();
      check(text("Answer 2")).findsNothing();
      await openThreadFrom(t);
      for (var n = 1; n <= 3; n++) {
        check(because: "$n", text("Answer $n")).findsOne();
      }
    });

    testWidgets("comes with the first reply and goes with the last", (t) async {
      final (_Loom loom, String root) = seed(replies: 0);
      await show(t, loom);
      check(pill).findsNothing();
      final Finder row = find.descendant(
        of: find.ancestor(
          of: text("Where do we eat?"),
          matching: find.byType(MessageRow),
        ),
        matching: find.byType(ThreadSummaryPill),
      );
      final double closed = t.getSize(row).height;
      check(closed).equals(0);
      loom.post(_room, "Noodles", thread: root, own: false);
      // Opens over frames, not in one.
      await t.pump();
      final heights = <double>[];
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(milliseconds: 8));
        heights.add(t.getSize(row).height);
      }
      check(heights.first).isLessThan(heights.last);
      check(heights.last).isGreaterThan(30);
      for (final (i, h) in heights.indexed.skip(1)) {
        check(h - heights[i - 1]).isGreaterOrEqual(0);
        check(h - heights[i - 1]).isLessThan(heights.last / 3);
      }
      check(find.text("1 reply")).findsOne();
      final String reply = (await held(t, loom, root: root)).last.id;
      await loom.hideForMe(roomId: _room, itemId: reply);
      await t.pumpAndSettle();
      check(t.getSize(row).height).equals(0);
      check(pill).findsNothing();
    });

    for (final own in [true, false]) {
      for (final dark in [true, false]) {
        testWidgets("is a labelled button under "
            "${own ? "your" : "their"} message, ${dark ? "dark" : "light"}", (
          t,
        ) async {
          final SemanticsHandle semantics = t.ensureSemantics();
          final (_Loom loom, _) = seed(own: own);
          await show(
            t,
            loom,
            theme: dark ? ThemeData.dark() : ThemeData.light(),
          );
          final Finder button = find.bySemanticsLabel(
            RegExp(r"^Thread, 3 replies\. Latest from .+: Answer 3$"),
          );
          check(button).findsOne();
          check(t.getSemantics(button).flagsCollection.isButton).isTrue();
          final Rect at = t.getRect(
            find.ancestor(of: pill, matching: find.byType(InkWell)).first,
          );
          own
              ? check(at.center.dx).isGreaterThan(195)
              : check(at.center.dx).isLessThan(195);
          // Under its bubble, never in the gutter.
          check(at.top)
              .isGreaterThan(t.getRect(text("Where do we eat?")).bottom);
          semantics.dispose();
        });
      }
    }

    testWidgets("is not joined to its message by a reply line", (t) async {
      final (_Loom loom, _) = seed();
      await show(t, loom);
      for (final ThreadLine line in t.widgetList<ThreadLine>(
        find.ancestor(of: pill, matching: find.byType(ThreadLine)),
      )) {
        check(line.into).isFalse();
        check(line.onward).isFalse();
      }
    });

    testWidgets("a removed message still leads to its thread", (t) async {
      final loom = _Loom();
      final event = Event(
        id: "gone",
        eventId: r"$gone",
        roomId: _room,
        body: "Message deleted",
        kind: "redacted",
        time: DateTime(2026),
        delivery: Delivery.system,
        thread: const ThreadSummary(count: 2, people: []),
      );
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...previewOverrides(loom),
            mergedConversationProvider(
              loom,
              "theo",
            ).overrideWithValue(AsyncData([event].lock)),
          ],
          child: MaterialApp(
            home: Conversation(person: theo(loom), initialRoom: _room),
          ),
        ),
      );
      await t.pumpAndSettle();
      check(find.text("2 replies")).findsOne();
      await openThreadFrom(t);
    });
  });

  group("the timeline's data", () {
    TimelineEntry entry({ThreadSummary? thread, String? root}) => TimelineEntry(
      id: "1",
      eventId: r"$1",
      sender: "@theo:example.org",
      body: "Where do we eat?",
      ts: BigInt.one,
      isOwn: false,
      kind: "text",
      edited: false,
      readBy: const [],
      readReceipts: const [],
      reactions: const {},
      myReactions: const [],
      reactionStates: const {},
      reactionBridge: const {},
      tapbacks: const {},
      thread: thread,
      threadRoot: root,
    );
    // Lists as the core sends them: new ones each time.
    ThreadSummary summary({int count = 1, String said = "Noodles"}) =>
        ThreadSummary(
          count: count,
          people: [
            for (final id in ["@theo:example.org"])
              Typer(userId: id, name: "Theo", avatar: "mxc://example.org/j"),
          ],
          latest: ThreadReply(
            eventId: r"$2",
            sender: "@theo:example.org",
            senderName: "Theo",
            body: said,
            ts: BigInt.two,
          ),
        );

    test("a change in the summary alone redraws the message", () {
      final events = RoomEvents("@me:example.org", _room);
      final Event none = events([entry()]).single;
      final Event one = events([entry(thread: summary())]).single;
      check(one).not((it) => it.identicalTo(none));
      check(one.thread?.count).equals(1);
      check(events([entry(thread: summary())]).single).identicalTo(one);
      final Event two = events([entry(thread: summary(count: 2))]).single;
      check(two).not((it) => it.identicalTo(one));
      final Event said = events([
        entry(thread: summary(count: 2, said: "Rice")),
      ]).single;
      check(said).not((it) => it.identicalTo(two));
      check(events([entry()]).single.thread).isNull();
    });

    test("it is there offline, and older caches still open", () {
      final Event e = RoomEvents("@me:example.org", _room)([
        entry(thread: summary(count: 4), root: r"$0"),
      ]).single;
      final Event back = timelineFromCache(
        timelineToCache([e]),
        roomChanges: true,
      ).single;
      check(back.threadRoot).equals(r"$0");
      check(back.thread!.count).equals(4);
      check(back.thread!.people).deepEquals(e.thread!.people);
      check(back.thread!.latest).equals(e.thread!.latest);
      final Map<String, Object?> old = eventToJson(e)
        ..remove("t")
        ..remove("tr");
      final Event before = eventFromJson(old);
      check(before.body).equals("Where do we eat?");
      check(before.thread).isNull();
      check(before.threadRoot).isNull();
    });
  });

  group("the thread", () {
    testWidgets("has the message, how many replies, then the replies", (
      t,
    ) async {
      final (_Loom loom, _) = seed();
      await show(t, loom);
      await openThreadFrom(t);
      check(find.text("Thread")).findsOne();
      check(find.byType(ChatHeader)).findsNothing();
      final double ask = t.getRect(text("Where do we eat?").last).top;
      final Finder divider = find.descendant(
        of: find.byType(TimelineDivider),
        matching: text("3 replies"),
      );
      final double line = t.getRect(divider).top;
      final List<double> tops = [
        for (var n = 1; n <= 3; n++) t.getRect(text("Answer $n")).top,
      ];
      check(ask).isLessThan(line);
      check([line, ...tops]).deepEquals([line, ...tops]..sort());
      // Nothing of the thread is drawn as a summary inside it.
      check(pill).findsNothing();
    });

    testWidgets("loads older replies on the way back up", (t) async {
      final (_Loom loom, _) = seed(replies: 60);
      loom.pageSize = 12;
      await show(t, loom);
      await openThreadFrom(t);
      check(text("Answer 60")).findsOne();
      final int before = loom.pages;
      for (
        var i = 0;
        i < 30 && text("Where do we eat?").evaluate().isEmpty;
        i++
      ) {
        await t.drag(find.byType(CustomScrollView), const Offset(0, 500));
        await t.pumpAndSettle();
      }
      check(loom.pages).isGreaterThan(before);
      check(text("Where do we eat?")).findsOne();
      check(find.text("60 replies")).findsOne();
      check(text("Answer 1")).findsAny();
    });

    testWidgets("keeps what is sent from it out of the chat", (t) async {
      final (_Loom loom, String root) = seed();
      await show(t, loom);
      await openThreadFrom(t);
      await send(t, "The noodle place");
      check(text("The noodle place")).findsOne();
      check(find.text("4 replies")).findsOne();
      check((await held(t, loom)).map((e) => e.body))
          .not((it) => it.contains("The noodle place"));
      check((await held(t, loom, root: root)).last.body)
          .equals("The noodle place");
      // The message field is empty again, and the chat says one more.
      check(t.widget<EditableText>(find.byType(EditableText)).controller.text)
          .isEmpty();
      await t.pageBack();
      await t.pumpAndSettle();
      check(find.text("4 replies")).findsOne();
    });

    testWidgets("gets the files sent from it", (t) async {
      final (_Loom loom, String root) = seed();
      await show(t, loom);
      await openThreadFrom(t);
      chatContainer(t).read(composerProvider.notifier).addPhotos([
        XFile.fromData(
          Uint8List(8),
          name: "menu.pdf",
          path: "menu.pdf",
          mimeType: "application/pdf",
        ),
      ]);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip("Send message"));
      await t.pumpAndSettle();
      check(loom.files).deepEquals([(root, "menu.pdf")]);
      check(find.text("4 replies")).findsOne();
    });

    testWidgets("has a draft of its own", (t) async {
      final (_Loom loom, String root) = seed();
      await show(t, loom);
      await type(t, "For the chat");
      await openThreadFrom(t);
      EditableText field() => t.widget(find.byType(EditableText));
      check(field().controller.text).isEmpty();
      await type(t, "For the thread");
      final String me = loom.userId();
      check(RoomDrafts(prefs, me).read(_room).text).equals("For the chat");
      check(RoomDrafts(prefs, me, null, root).read(_room).text)
          .equals("For the thread");
      // The chat's is on the account by now. The thread's never goes there,
      // so signing out warns about it.
      check(RoomDrafts(prefs, me).unsynced).equals(1);
      await t.pageBack();
      await t.pumpAndSettle();
      check(field().controller.text).equals("For the chat");
      await openThreadFrom(t);
      check(field().controller.text).equals("For the thread");
      await send(t, "For the thread");
      await t.pageBack();
      await t.pumpAndSettle();
      check(field().controller.text).equals("For the chat");
    });

    testWidgets("can be read, not answered, where the network has none", (
      t,
    ) async {
      final (_Loom loom, _) = seed(threads: false);
      await show(t, loom);
      await openThreadFrom(t);
      check(text("Answer 1")).findsOne();
      check(
        find.descendant(
          of: find.byType(ComposerBar),
          matching: find.byType(EditableText),
        ),
      ).findsNothing();
    });

    testWidgets("stays on its own network in a merged chat", (t) async {
      final loom = _Loom();
      final Contact ines = loom.book.contacts.firstWhere(
        (p) => p.routes.length > 1,
      );
      final Endpoint second = ines.routes[1];
      final String root = loom.post(
        second.roomId,
        "Which one of these?",
        own: false,
      );
      loom.post(second.roomId, "The left one", thread: root);
      await show(t, loom, person: ines);
      await openThreadFrom(t);
      check(find.byType(ChatNetworks)).findsNothing();
      check(find.textContaining("Send via")).findsNothing();
      await send(t, "Or both");
      check((await held(t, loom, root: root, room: second.roomId)).last.body)
          .equals("Or both");
    });

    for (final (name, window) in [
      ("a phone", const Size(390, 844)),
      ("a wide window", const Size(1400, 900)),
    ]) {
      testWidgets("Back is where the chat was left, on $name", (t) async {
        final (_Loom loom, _) = seed();
        for (var n = 0; n < 14; n++) {
          loom.post(_room, "Later $n\n\nand more\n\nof it", own: n.isEven);
        }
        await show(t, loom, window: window);
        @Dependencies([chatControls])
        ScrollController scroll() =>
            chatContainer(t).read(chatControlsProvider).scroll;
        await t.scrollUntilVisible(
          pill,
          200,
          scrollable: find
              .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await t.pumpAndSettle();
        final double at = scroll().offset;
        check(at).isGreaterThan(100);
        await openThreadFrom(t);
        await t.pageBack();
        await t.pumpAndSettle();
        check(header).findsNothing();
        check(scroll().offset).equals(at);
      });
    }

    testWidgets("opens and closes over frames, at once with reduced motion", (
      t,
    ) async {
      final (_Loom loom, _) = seed();
      await show(t, loom);
      double opacity() => t
          .widget<FadeTransition>(
            find
                .ancestor(of: header, matching: find.byType(FadeTransition))
                .last,
          )
          .opacity
          .value;
      await t.tap(pill);
      await t.pump();
      final seen = <double>[];
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(milliseconds: 8));
        seen.add(opacity());
      }
      check(seen.first).isLessThan(.3);
      check(seen.last).equals(1);
      for (final (i, v) in seen.indexed.skip(1)) {
        check(v).isGreaterOrEqual(seen[i - 1]);
      }

      await t.pumpWidget(const SizedBox());
      final (_Loom again, _) = seed();
      await show(t, again, still: true);
      await t.tap(pill);
      await t.pump();
      await t.pump();
      check(header).findsOne();
      check(opacity()).equals(1);
    });
  });

  group("Reply in thread", () {
    testWidgets("starts a thread from a message's menu", (t) async {
      final (_Loom loom, String root) = seed(replies: 0);
      await show(t, loom);
      await t.longPress(text("Where do we eat?").last);
      await t.pumpAndSettle();
      await t.tap(find.text("Reply in thread"));
      await t.pumpAndSettle();
      check(header).findsOne();
      check(text("Where do we eat?")).findsOne();
      await send(t, "Noodles");
      check(find.text("1 reply")).findsOne();
      check((await held(t, loom, root: root)).last.body).equals("Noodles");
      // Threads do not nest.
      await t.longPress(text("Noodles").last);
      await t.pumpAndSettle();
      check(find.text("Copy")).findsOne();
      check(find.text("Reply in thread")).findsNothing();
    });

    testWidgets("is beside a message under the mouse", (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final (_Loom loom, _) = seed(replies: 0);
      await show(t, loom, window: const Size(1400, 900));
      final HoverActions actions = t.widget<HoverActions>(
        find
            .ancestor(
              of: text("Where do we eat?").last,
              matching: find.byType(HoverActions),
            )
            .first,
      );
      check(actions.onThread).isNotNull();
      actions.onThread!();
      await t.pumpAndSettle();
      check(header).findsOne();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets("is not offered where the network has no threads", (t) async {
      final (_Loom loom, _) = seed(replies: 0, threads: false);
      await show(t, loom);
      await t.longPress(text("Where do we eat?").last);
      await t.pumpAndSettle();
      check(find.text("Copy")).findsOne();
      check(find.text("Reply in thread")).findsNothing();
    });
  });

  group("getting to a reply", () {
    testWidgets("a message in a thread opens there, others as before", (
      t,
    ) async {
      final (_Loom loom, String root) = seed(replies: 30);
      final String last = loom.post(_room, "And after that?");
      await show(t, loom);
      final String reply = (await held(t, loom, root: root))[3].eventId!;
      final ChatHistory chat = chatContainer(t)
          .read(chatHistoryProvider.notifier);
      final Future<bool> reached = chat.openMessage(room: _room, id: reply);
      await t.pumpAndSettle();
      check(await reached).isTrue();
      check(header).findsOne();
      check(text("Answer 3").hitTestable()).findsAny();
      await t.pageBack();
      await t.pumpAndSettle();

      final Future<bool> here = chat.openMessage(room: _room, id: last);
      await t.pumpAndSettle();
      check(await here).isTrue();
      check(header).findsNothing();
      // One that is nowhere is still not found.
      final Future<bool> none = chat.openMessage(room: _room, id: r"$none");
      await t.pumpAndSettle();
      check(await none).isFalse();
      check(header).findsNothing();
    });

    testWidgets("a search that found one opens the thread at it", (t) async {
      final (_Loom loom, String root) = seed(replies: 30);
      await show(t, loom);
      final String reply = (await held(t, loom, root: root))[3].eventId!;
      ProviderScope.containerOf(t.element(find.byType(Conversation)))
          .read(foundInChatProvider.notifier)
          .show(rooms: {_room}, keys: [(_room, root), (_room, reply)], at: 1);
      await t.pumpAndSettle();
      check(header).findsOne();
      check(text("Answer 3").hitTestable()).findsAny();
      // The other hits wait in the chat.
      await t.pageBack();
      await t.pumpAndSettle();
      check(header).findsNothing();
      check(find.text("2 of 2")).findsOne();
    });

    testWidgets("a tapped notification about one opens the thread", (t) async {
      final (_Loom loom, String root) = seed();
      await show(t, loom);
      final NoticedMessage noticed = ProviderScope.containerOf(
        t.element(find.byType(Conversation)),
      ).read(noticedMessageProvider.notifier)..show(room: _room, event: root);
      await t.pumpAndSettle();
      check(header).findsNothing();
      final String reply = (await held(t, loom, root: root)).last.eventId!;
      noticed.show(room: "!other:example.org", event: reply);
      await t.pumpAndSettle();
      check(header).findsNothing();
      noticed.show(room: _room, event: reply);
      await t.pumpAndSettle();
      check(header).findsOne();
    });

    test("a notification says which message it is about", () {
      check(roomForNotice(r"3:!x:example.org $e", 3)).equals("!x:example.org");
      check(eventForNotice(r"3:!x:example.org $e", 3)).equals(r"$e");
      check(eventForNotice(r"2:!x:example.org $e", 3)).isNull();
      // Posted by an older build.
      check(roomForNotice("3:!x:example.org", 3)).equals("!x:example.org");
      check(eventForNotice("3:!x:example.org", 3)).isNull();
    });

    testWidgets("photos sent in a loaded thread are in the chat's photos", (
      t,
    ) async {
      final (_Loom loom, String root) = seed();
      loom.post(
        _room,
        "Photo",
        thread: root,
        media: MediaInfo(
          source: "brick",
          filename: "brick.jpg",
          mimetype: "image/jpeg",
          width: 512,
          height: 512,
          size: BigInt.from(31605),
        ),
      );
      await show(t, loom);
      final ProviderContainer scope = ProviderScope.containerOf(
        t.element(find.byType(Conversation)),
      );
      List<String?> photos() => [
        for (final e in sharedMedia(
          scope.read(sharedTimelineProvider(loom, "theo")).value,
        ))
          e.media!.filename,
      ];
      check(photos()).isEmpty();
      await openThreadFrom(t);
      await t.pageBack();
      await t.pumpAndSettle();
      // Long after the thread was closed, while the chat is open.
      await t.pump(const Duration(minutes: 5));
      check(photos()).deepEquals(["brick.jpg"]);
    });
  });

  group("reading", () {
    testWidgets("a thread is read as it opens, and as replies come in", (
      t,
    ) async {
      final (_Loom loom, String root) = seed();
      await show(t, loom);
      // The chat list under the chat keeps the reads that are on their way.
      ProviderScope.containerOf(t.element(find.byType(Conversation)))
          .listen(roomReadsProvider(loom), (_, _) {});
      check(loom.threadReads).isEmpty();
      await openThreadFrom(t);
      check(loom.threadReads).deepEquals([(_room, root, false)]);
      final int chat = loom.marked.length;
      loom.post(_room, "One more", thread: root, own: false);
      await t.pumpAndSettle();
      check(loom.threadReads).length.equals(2);
      // The chat was read before, so it stays read.
      check(loom.marked).length.equals(chat + 1);
    });

    testWidgets("Ghost Mode keeps a thread unread", (t) async {
      final (_Loom loom, _) = seed();
      await show(t, loom, window: const Size(1000, 800));
      await ProviderScope.containerOf(t.element(find.byType(Conversation)))
          .read(ghostProvider(loom))
          .setGlobal(ghostForever);
      await openThreadFrom(t);
      check(loom.threadReads).isEmpty();
    });
  });
}

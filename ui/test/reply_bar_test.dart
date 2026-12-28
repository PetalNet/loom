import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/foundation.dart";
import "package:flutter/gestures.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/composer/application/room_drafts.dart";
import "package:loom_ui_shell/src/features/composer/presentation/emoji_panel.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline_view.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_text.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/tapback.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  Future<MockLoom> open(
    WidgetTester t,
    String id, {
    Size size = const Size(1280, 800),
  }) async {
    await t.binding.setSurfaceSize(size);
    addTearDown(() => t.binding.setSurfaceSize(null));
    // Desktop: hover actions show only where a pointer can hover.
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final session = MockLoom();
    final Contact person = session.book.contacts.firstWhere((p) => p.id == id);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: Conversation(
            person: person,
            initialRoom: person.routes.first.roomId,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    return session;
  }

  /// Hovers [body]'s bubble and picks Reply, as a mouse does on desktop.
  Future<void> replyTo(WidgetTester t, String body) async {
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    final Finder bubbleText = find.descendant(
      of: find.byType(MessageText),
      matching: find.text(body),
    );
    await mouse.moveTo(t.getCenter(bubbleText));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Reply").hitTestable().first);
    await t.pumpAndSettle();
  }

  /// The words in the reply bar above the composer.
  List<String> bar(WidgetTester t) => [
    for (final e
        in find
            .descendant(
              of: find
                  .ancestor(
                    of: find.byTooltip("Cancel reply"),
                    matching: find.byType(Row),
                  )
                  .first,
              matching: find.byType(Text),
            )
            .evaluate())
      (e.widget as Text).data ?? "",
  ];

  testWidgets("the whole bar takes the mouse, above its row too", (t) async {
    await open(t, "weekenders");
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    const body = "It should be dry by Saturday.";
    await mouse.moveTo(
      t.getCenter(
        find.descendant(
          of: find.byType(MessageText),
          matching: find.text(body),
        ),
      ),
    );
    await t.pumpAndSettle();
    final Finder reply = find.byTooltip("Reply").hitTestable();
    final Offset top = t.getRect(reply).topCenter + const Offset(0, 1);
    await mouse.moveTo(top);
    await t.pumpAndSettle();
    check(reply).findsOne();
    await t.tapAt(top, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    check(bar(t).join(" ")).contains(body);
  });

  testWidgets("a quick reaction on the bar lands on the message", (t) async {
    await open(t, "weekenders");
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    // The bars hold the same emoji, so look only among the reactions.
    final Finder landed = find.descendant(
      of: find.byType(Tapbacks),
      matching: find.text("😂"),
    );
    check(landed).findsNothing();
    await mouse.moveTo(
      t.getCenter(
        find.descendant(
          of: find.byType(MessageText),
          matching: find.text("It should be dry by Saturday."),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("React 😂").hitTestable());
    await mouse.moveTo(Offset.zero);
    await t.pumpAndSettle();
    check(landed).findsOne();
  });

  testWidgets("the bar leaves the message's words clear", (t) async {
    await open(t, "weekenders");
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    final Finder words = find.descendant(
      of: find.byType(MessageText),
      matching: find.text("It should be dry by Saturday."),
    );
    await mouse.moveTo(t.getCenter(words));
    await t.pumpAndSettle();
    check(t.getRect(find.byTooltip("Reply").hitTestable()).bottom)
        .isLessOrEqual(t.getRect(words).top);
  });

  testWidgets("the bar stays under the header", (t) async {
    await open(t, "weekenders", size: const Size(1000, 392));
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    final Finder top = find.descendant(
      of: find.byType(MessageText),
      matching: find.text("Anyone up for the river path?"),
    );
    await mouse.moveTo(t.getRect(top).bottomCenter - const Offset(0, 1));
    await t.pumpAndSettle();
    check(t.getRect(find.byTooltip("Reply").hitTestable()).top)
        .isGreaterOrEqual(t.getRect(find.byType(CustomScrollView)).top);
  });

  testWidgets("a message's actions show once the mouse rests on it", (t) async {
    await open(t, "weekenders");
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    final Finder reply = find.byTooltip("Reply").hitTestable();
    final Offset message = t.getCenter(
      find.descendant(
        of: find.byType(MessageText),
        matching: find.text("It should be dry by Saturday."),
      ),
    );

    // Passing over it, twice, never shows them.
    for (var i = 0; i < 2; i++) {
      await mouse.moveTo(message);
      await t.pump(const Duration(milliseconds: 60));
      check(reply).findsNothing();
      await mouse.moveTo(Offset.zero);
      await t.pump(const Duration(milliseconds: 20));
    }
    await t.pump(const Duration(milliseconds: 500));
    check(reply).findsNothing();

    await mouse.moveTo(message);
    await t.pumpAndSettle();
    check(reply).findsOne();

    // Leaving hides them at once.
    await mouse.moveTo(Offset.zero);
    await t.pump();
    check(reply).findsNothing();
  });

  testWidgets("the reply bar names who wrote it, never the chat", (t) async {
    await open(t, "weekenders");
    await replyTo(t, "It should be dry by Saturday.");
    check(bar(t)).deepEquals(["Theo Ellis", "It should be dry by Saturday."]);
  });

  testWidgets("a screen reader hears the reply bar as a button", (t) async {
    await open(t, "weekenders");
    await replyTo(t, "It should be dry by Saturday.");
    expect(
      find.semantics.byHint("Go to message"),
      isSemantics(isButton: true, hasTapAction: true),
    );
  });

  testWidgets("without a sender the reply bar shows only the preview", (
    t,
  ) async {
    // Inés's preview messages carry no sender name; her chat is "Inés Park".
    await open(t, "ines");
    await replyTo(t, "See you by the west doors.");
    check(bar(t)).deepEquals(["See you by the west doors."]);
  });

  testWidgets(
    "Esc closes the emoji popover, then the reply, keeping the draft",
    (t) async {
      await open(t, "weekenders");
      await replyTo(t, "It should be dry by Saturday.");
      final Finder field = find.byType(TextField);
      await t.enterText(field, "count me in");
      await t.pump();

      await t.tap(find.byTooltip("Emoji"));
      await t.pumpAndSettle();
      check(find.byType(EmojiPanel)).findsOne();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      check(find.byType(EmojiPanel)).findsNothing();
      check(find.byTooltip("Cancel reply")).findsOne();

      // Closing the popover hands focus back to the composer.
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      check(find.byTooltip("Cancel reply")).findsNothing();
      check(t.widget<TextField>(field).controller!.text).equals("count me in");
      check(
        t.widget<TextField>(field).focusNode!.hasFocus,
        because: "Esc must not blur the composer",
      ).isTrue();
    },
  );

  testWidgets("a phone-sized desktop window keeps the mouse's actions", (
    t,
  ) async {
    await open(t, "weekenders", size: const Size(400, 700));
    await replyTo(t, "It should be dry by Saturday.");
    check(find.byTooltip("Cancel reply")).findsOne();

    // The picker is a popover here too: it leaves the composer in place.
    final Finder composer = find.widgetWithText(TextField, "Message on Matrix");
    final Rect field = t.getRect(composer);
    await t.tap(find.byTooltip("Emoji"));
    await t.pumpAndSettle();
    check(find.byType(EmojiPanel).hitTestable()).findsOne();
    check(t.getRect(composer)).equals(field);
  });

  testWidgets("replying to a photo shows a real thumbnail in the reply bar", (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final session = _PhotoMock();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "theo",
    );
    final String room = person.routes.first.roomId;
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: Conversation(person: person, initialRoom: room),
        ),
      ),
    );
    await t.pumpAndSettle();
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    final Finder photoTile = find.byType(MediaView).first;
    await mouse.moveTo(t.getCenter(photoTile));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Reply").hitTestable().first);
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await t.pumpAndSettle();
    check(bar(t)).deepEquals(["Photo"]);
    check(
      find.descendant(
        of: find.byType(QuoteThumb),
        matching: find.byType(Image),
      ),
    ).findsOne();
  });

  group("a tap on the bar", () {
    /// Opens Theo's chat on [session] with a saved reply to message [to],
    /// whose row had another ID when the draft was written.
    Future<TextField> restore(WidgetTester t, _Pages session, int to) async {
      await t.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => t.binding.setSurfaceSize(null));
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel("com.llfbandit.record/messages"),
        (_) async => null,
      );
      final Contact person = session.book.contacts.firstWhere(
        (p) => p.id == "theo",
      );
      final String room = person.routes.first.roomId;
      SharedPreferences.setMockInitialValues({});
      final SharedPreferences store = await SharedPreferences.getInstance();
      RoomDrafts(store, session.userId()).write(
        room,
        "half a thought",
        Event(
          id: "a row of an earlier run",
          roomId: room,
          eventId: "\$m$to",
          body: "message $to",
          time: DateTime(2026),
          delivery: Delivery.received,
          readers: [],
          reactions: {},
          myReactions: {},
          tapbacks: {},
        ),
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...previewOverrides(session),
            deviceSettingsProvider.overrideWithValue(store),
          ],
          child: MaterialApp(
            home: Conversation(person: person, initialRoom: room),
          ),
        ),
      );
      await t.pumpAndSettle();
      final TextField field = t.widget(find.byType(TextField));
      field.focusNode!.requestFocus();
      await t.pumpAndSettle();
      check(field.controller!.text).equals("half a thought");
      return field;
    }

    Finder row(int n) => find.descendant(
      of: find.byType(MessageText),
      matching: find.text("message $n"),
    );
    final Finder quoted = find.descendant(
      of: find.byType(InkWell),
      matching: find.textContaining(RegExp(r"^message \d+$")),
    );

    void kept(TextField field) {
      check(find.byTooltip("Cancel reply")).findsOne();
      check(field.controller!.text).equals("half a thought");
      check(field.focusNode!.hasFocus).isTrue();
    }

    testWidgets("loads the message when it is further back", (t) async {
      final session = _Pages(loaded: 40, total: 130);
      final TextField field = await restore(t, session, 20);
      session.gate = Completer<void>();
      await t.tap(quoted.last);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      check(
        find.ancestor(
          of: find.byType(CircularProgressIndicator),
          matching: find.byType(InkWell),
        ),
        because: "the bar shows that it is looking",
      ).findsOne();
      session.gate!.complete();
      await t.pumpAndSettle();
      check(row(20).hitTestable()).findsOne();
      kept(field);
    });

    testWidgets("comes back down to it without going up first", (t) async {
      final session = _Pages(loaded: 100, total: 1000);
      final TextField field = await restore(t, session, 990);
      final ScrollController scroll = t
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      scroll.jumpTo(scroll.position.minScrollExtent + 2000);
      await t.pumpAndSettle();
      check(row(990)).findsNothing();
      final double from = scroll.offset;
      var highest = from;
      scroll.addListener(() {
        if (scroll.offset > highest) highest = scroll.offset;
      });
      await t.tap(quoted.last);
      await t.pumpAndSettle();
      check(row(990).hitTestable()).findsOne();
      check(highest).equals(from);
      kept(field);
    });

    testWidgets("says so when the message cannot be reached", (t) async {
      final session = _Pages(loaded: 40, total: 60);
      final TextField field = await restore(t, session, 5000);
      await t.tap(quoted.last);
      await t.pumpAndSettle();
      check(find.text("That message is too far back to show here.")).findsOne();
      kept(field);
    });

    testWidgets("goes to the message being edited, lit until cancelled", (
      t,
    ) async {
      final session = _Pages(loaded: 100, total: 100);
      await restore(t, session, 95);
      final TestGesture mouse = await t.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(t.getCenter(row(99)));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip("More").hitTestable().first);
      await t.pumpAndSettle();
      await t.tap(find.text("Edit"));
      await t.pumpAndSettle();
      final ScrollController scroll = t
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      scroll.jumpTo(scroll.position.minScrollExtent + 2000);
      await t.pumpAndSettle();
      check(row(99)).findsNothing();
      await t.tap(find.text("Editing"));
      await t.pumpAndSettle();
      check(row(99).hitTestable()).findsOne();
      final ProviderContainer scope = ProviderScope.containerOf(
        t.element(find.byType(Conversation)),
      );
      (String, String)? lit() =>
          scope.read(timelineViewProvider(session, "theo")).flash;
      check(lit()?.$2).equals("row 99");
      // Cancelling the edit brings the reply back; cancelling that too puts
      // out what it had lit.
      await t.tap(find.byTooltip("Cancel edit"));
      await t.pumpAndSettle();
      check(lit()).isNull();
      await t.tap(quoted.last);
      await t.pumpAndSettle();
      check(lit()?.$2).equals("row 95");
      await t.tap(find.byTooltip("Cancel reply"));
      await t.pumpAndSettle();
      check(lit()).isNull();
    });
  });
}

/// A chat of [total] messages that has [loaded] of them, and gets 30 more a
/// page. The newest is your own.
class _Pages extends MockLoom {
  new({required this.loaded, required this.total});
  int loaded;
  final int total;

  /// Holds pages back until it completes.
  Completer<void>? gate;
  final _changes = StreamController<void>.broadcast();

  List<TimelineEntry> get _entries => [
    for (int i = total - loaded; i < total; i++)
      TimelineEntry(
        id: "row $i",
        eventId: "\$m$i",
        sender: "@theo:example.org",
        body: "message $i",
        ts: BigInt.from(
          DateTime(2026, 12, 20).millisecondsSinceEpoch + i * 60000,
        ),
        isOwn: i == total - 1,
        kind: "text",
        edited: false,
        reactions: const {},
        myReactions: const [],
        reactionStates: const {},
        reactionBridge: const {},
        tapbacks: const {},
        readBy: const [],
        readReceipts: const [],
      ),
  ];

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) async* {
    yield _entries;
    yield* _changes.stream.map((_) => _entries);
  }

  @override
  Future<bool> paginateBack({
    required String roomId,
    required int count,
  }) async {
    await gate?.future;
    loaded = loaded + 30 > total ? total : loaded + 30;
    _changes.add(null);
    return loaded == total;
  }
}

class _PhotoMock extends MockLoom {
  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) =>
      Stream.value([
        TimelineEntry(
          id: "photo-1",
          eventId: r"$photo-1",
          sender: "@june:example.org",
          body: "Photo",
          ts: BigInt.from(DateTime(2026, 12, 20, 10).millisecondsSinceEpoch),
          isOwn: false,
          kind: "image",
          edited: false,
          reactions: const {},
          myReactions: const [],
          reactionStates: const {},
          reactionBridge: const {},
          tapbacks: const {},
          readBy: const [],
          readReceipts: const [],
          media: const MediaInfo(
            source: "camera",
            filename: "camera.jpg",
            mimetype: "image/jpeg",
            width: 200,
            height: 200,
          ),
        ),
      ]);
}

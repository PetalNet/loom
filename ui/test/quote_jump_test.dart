import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:legacy_checks/legacy_checks.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline_view.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/media/presentation/lightbox.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

void main() {
  final session = MockLoom();
  final Contact person = session.book.contacts.firstWhere(
    (p) => p.id == "ines",
  );
  final String room = person.routes.first.roomId;
  final Contact groupChat = session.book.contacts.firstWhere(
    (p) => p.id == "weekenders",
  );
  Event event(
    String id, {
    ReplyQuote? reply,
    String? inRoom,
    MediaInfo? media,
    bool own = false,
  }) => Event(
    id: id,
    roomId: inRoom ?? room,
    eventId: id,
    body: id,
    time: DateTime(2026),
    delivery: own ? Delivery.sent : Delivery.received,
    media: media,
    reply: reply,
    sender: "@sender:example.org",
    readers: [],
    reactions: {},
    myReactions: {},
    tapbacks: {},
  );
  final Event reply = event(
    "reply",
    reply: const ReplyQuote(eventId: "original", body: "quoted text"),
  );
  Future<void> show(WidgetTester t, List<Event> events, {Contact? who}) async {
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
            (who ?? person).id,
          ).overrideWithValue(AsyncData(events.toIList())),
        ],
        child: MaterialApp(
          home: Conversation(
            person: who ?? person,
            initialRoom: events.first.roomId,
          ),
        ),
      ),
    );
  }

  Finder rowOf(String body) => find.ancestor(
    of: find.text(body, findRichText: true),
    matching: find.byType(ThreadLine),
  );
  double rowWidth(WidgetTester t, String body) => t.getSize(rowOf(body)).width;
  double rowHeight(WidgetTester t, String body) =>
      t.getSize(rowOf(body)).height;

  // Where the line drawn in [body]'s row starts and ends.
  Rect line(WidgetTester t, String body) {
    late Rect bounds;
    check(t.renderObject<RenderBox>(rowOf(body))).legacyMatcher(
      (paints..something((method, args) {
            if (method != #drawPath) return false;
            bounds = (args.first as Path).getBounds();
            return true;
          }))
          as Matcher,
    );
    return bounds;
  }

  for (final (kind, who, x) in [
    ("1:1 chat", person, 18.0),
    ("group", groupChat, 14.0),
  ]) {
    group("in a $kind", () {
      final String inRoom = who.routes.first.roomId;
      Event said(String id, {bool own = false}) =>
          event(id, own: own, inRoom: inRoom);
      Event answer({required bool own}) =>
          event("reply", own: own, inRoom: inRoom, reply: reply.reply);
      final inGroup = who == groupChat;
      Event also(String id, {required bool own, String to = "original"}) =>
          event(
            id,
            own: own,
            inRoom: inRoom,
            reply: ReplyQuote(eventId: to, body: "quoted $to"),
          );

      /// Where the reply's row starts.
      double edge(WidgetTester t) => t
          .getTopLeft(
            find.ancestor(
              of: find.text("reply", findRichText: true),
              matching: find.byType(ThreadLine),
            ),
          )
          .dx;

      testWidgets("a reply right under its original has a line and no quote", (
        t,
      ) async {
        for (final (original, own) in [
          (true, false),
          (true, true),
          (false, true),
          (false, false),
        ]) {
          await show(t, [
            said("original", own: original),
            answer(own: own),
          ], who: who);
          await t.pumpAndSettle();
          check(find.text("quoted text")).findsNothing();
          // A 1:1 chat has it at the end, unless both bubbles are there.
          final bool atEnd = !inGroup && !(original && own);
          // Bubbles across from it are turned in to, from the row they are in.
          for (final (id, mine) in [("original", original), ("reply", own)]) {
            if (mine == atEnd) continue;
            final Rect drawn = line(t, id);
            check(atEnd ? rowWidth(t, id) - drawn.right : drawn.left).equals(x);
            check(drawn.width).isGreaterThan(0);
          }
          // Between two of theirs in a group it runs straight, down the face
          // column.
          if (inGroup && !original && !own) {
            check(line(t, "reply"))
              ..has((r) => r.left, "left").equals(x)
              ..has((r) => r.width, "width").equals(0)
              ..has((r) => r.height, "height").isGreaterThan(0);
          }
        }
      });

      testWidgets(
        "a reply further down has the quote, and the line starts there",
        (t) async {
          // The quote starts the line to your reply.
          await show(t, [
            said("original"),
            said("between"),
            answer(own: true),
          ], who: who);
          await t.pumpAndSettle();
          check(find.text("quoted text")).findsOne();
          final Rect hook = line(t, "reply");
          check(hook.left).equals(x);
          check(hook.width).isGreaterThan(0);
          check(hook.top).isGreaterThan(0);
        },
      );

      testWidgets("a divider starts clear of the line", (t) async {
        await show(t, [
          said("original", own: true),
          answer(own: false).copyWith(time: DateTime(2026, 1, 2)),
        ], who: who);
        await t.pumpAndSettle();
        final Finder rule = find.descendant(
          of: find.ancestor(
            of: find.text("reply", findRichText: true),
            matching: find.byType(ThreadLine),
          ),
          matching: find.byType(Divider),
        );
        if (inGroup) {
          check(
            t.getTopLeft(rule.first).dx + t.widget<Divider>(rule.first).indent!,
          ).isGreaterThan(edge(t) + x + 4);
        } else {
          check(
            t.getTopRight(rule.last).dx -
                t.widget<Divider>(rule.last).endIndent!,
          ).isLessThan(edge(t) + rowWidth(t, "reply") - x - 4);
        }
      });

      testWidgets("a failed message's reason starts clear of the line", (
        t,
      ) async {
        // The reason is long.
        await show(t, [
          said(
            "original",
            own: true,
          ).copyWith(delivery: Delivery.failed, rejected: "Too old. " * 60),
          answer(own: true),
        ], who: who);
        await t.pumpAndSettle();
        final Finder failed = find.byIcon(Symbols.error_rounded);
        check(t.getTopLeft(failed).dx).isGreaterThan(edge(t) + x + 4);
      });

      testWidgets(
        "replies in a row to one message share its quote and one line",
        (t) async {
          await show(t, [
            said("original", own: true),
            said("between"),
            also("first", own: false),
            also("second", own: false),
            also("third", own: true),
            also("other", own: true, to: "between"),
          ], who: who);
          await t.pumpAndSettle();
          check(find.text("quoted original")).findsOne();
          check(find.text("quoted between")).findsOne();
          // It carries on past the first two on one side, to the third.
          for (final id in ["first", "second"]) {
            final Rect drawn = line(t, id);
            check(inGroup ? drawn.left : rowWidth(t, id) - drawn.right)
                .equals(x);
            // In a group the second has the run's face at its foot, which the
            // line stops above.
            if (inGroup && id == "second") {
              check(drawn.height).isGreaterThan(0);
            } else {
              check(drawn.bottom).isGreaterThan(rowHeight(t, id));
            }
          }
        },
      );

      testWidgets("two answers in a row share one line from their original", (
        t,
      ) async {
        // Two answers of yours in a row leave room only at the start, so the
        // whole line is there.
        await show(t, [
          said("original"),
          also("first", own: true),
          also("second", own: true),
          also("third", own: false),
        ], who: who);
        await t.pumpAndSettle();
        check(find.text("quoted original")).findsNothing();
        for (final id in ["first", "second"]) {
          final Rect drawn = line(t, id);
          check(drawn.left).equals(x);
          // It loops only at the last of yours, before theirs.
          check(drawn.width).has((w) => w > 0, "loops").equals(id == "second");
          check(drawn.bottom).isGreaterThan(rowHeight(t, id));
        }
      });

      testWidgets("a chain of replies has a line for each", (t) async {
        // A group's line runs across from yours, a 1:1 chat's from theirs.
        await show(t, [
          said("original", own: !inGroup),
          also("first", own: inGroup),
          also("second", own: inGroup, to: "first"),
          also("third", own: !inGroup, to: "second"),
          also("fourth", own: inGroup, to: "third"),
        ], who: who);
        await t.pumpAndSettle();
        check(line(t, "first").width).equals(0);
        check(line(t, "second").width).isGreaterThan(0);
      });

      testWidgets(
        "a line that starts at a quote runs across to the next reply",
        (t) async {
          await show(t, [
            said("original", own: true),
            said("between"),
            also("late", own: false),
            also("later", own: true),
          ], who: who);
          await t.pumpAndSettle();
          check(find.text("quoted original")).findsOne();
          if (!inGroup) check(line(t, "late").width).isGreaterThan(0);
        },
      );
    });
  }

  testWidgets(
    "a jump lights up the bubble alone until the background is tapped",
    (t) async {
      await show(t, [
        for (var i = 0; i < 40; i++) event("earlier $i"),
        event("original"),
        event("between"),
        reply,
      ]);
      await t.pumpAndSettle();
      final Finder bubble = find
          .ancestor(
            of: find.text("original", findRichText: true),
            matching: find.byType(ClipRRect),
          )
          .first;
      // The highlight is drawn beside the bubble, under it.
      final Finder light = find.descendant(
        of: find.ancestor(of: bubble, matching: find.byType(Stack)).first,
        matching: find.byType(AnimatedContainer),
      );
      double alpha() =>
          (t
                      .widget<DecoratedBox>(
                        find.descendant(
                          of: light.first,
                          matching: find.byType(DecoratedBox),
                        ),
                      )
                      .decoration
                  as BoxDecoration)
              .color!
              .a;
      check(alpha()).equals(0);
      final Rect before = t.getRect(bubble);
      await t.tap(find.text("quoted text"));
      await t.pumpAndSettle();
      check(t.getSize(bubble)).equals(before.size);
      check(alpha()).isGreaterThan(0);
      final Rect lit = t.getRect(light.first);
      final Rect at = t.getRect(bubble);
      check(lit.width).isGreaterThan(at.width);
      check(lit.width).isLessThan(at.width + 24);
      check(lit.height).isGreaterThan(at.height);
      check(lit.height).isLessThan(at.height + 24);

      await t.pump(const Duration(minutes: 1));
      await t.pumpAndSettle();
      check(alpha()).isGreaterThan(0);

      final ScrollController scroll = t
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      for (var i = 0; i < 8; i++) {
        scroll.jumpTo(scroll.offset + 200);
        await t.pump();
      }
      check(find.text("original", findRichText: true)).findsNothing();
      scroll.jumpTo(scroll.position.minScrollExtent);
      await t.pumpAndSettle();
      check(alpha(), because: "scrolling away leaves it lit").isGreaterThan(0);
      // Beside the bubble, in its own row.
      await t.tapAt(t.getRect(bubble).centerRight + const Offset(200, 0));
      await t.pumpAndSettle();
      check(alpha()).equals(0);
    },
  );

  testWidgets("sending puts a jump's highlight out", (t) async {
    final session = MockLoom();
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(
          home: Conversation(person: person, initialRoom: room),
        ),
      ),
    );
    await t.pumpAndSettle();
    final ProviderContainer scope = ProviderScope.containerOf(
      t.element(find.byType(Conversation)),
    );
    final TimelineViewProvider view = timelineViewProvider(session, person.id);
    final Event last = scope
        .read(mergedConversationProvider(session, person.id))
        .requireValue
        .last;
    scope.read(view.notifier).flash((last.roomId, last.id));
    await t.pumpAndSettle();
    check(scope.read(view).flash).isNotNull();
    await t.enterText(find.byType(TextField), "on my way");
    await t.pump();
    await t.tap(find.byTooltip("Send message"));
    await t.pumpAndSettle();
    check(find.text("on my way", findRichText: true)).findsOne();
    check(scope.read(view).flash).isNull();
  });

  testWidgets("tapping a tile opens it and shows nothing under it", (t) async {
    // What a tap on a file's tile does is in file_thumbnail_test.
    const photo = MediaInfo(
      source: "launch",
      filename: "launch.jpg",
      mimetype: "image/jpeg",
    );
    await show(t, [event("photo", media: photo)]);
    await t.pumpAndSettle();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await t.pump();
    final NavigatorState navigator = t.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    Future<void> tapAndClose() async {
      await t.tap(find.byType(MediaView));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      check(find.byType(Lightbox)).findsOne();
      navigator.pop();
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      check(find.byType(Lightbox)).findsNothing();
    }

    await tapAndClose();
    // #400: a tap moves nothing; its time comes from a sideways swipe.
    check(
      find.textContaining("Received", findRichText: true, skipOffstage: false),
    ).findsNothing();
  });

  testWidgets("a photo sent as a reply is a bare tile under its quote", (
    t,
  ) async {
    // #119: the quote sits above as a pill, so the photo needs no bubble.
    const photo = MediaInfo(
      source: "launch",
      filename: "launch.jpg",
      mimetype: "image/jpeg",
    );
    await show(t, [
      event(
        "photo",
        media: photo,
        reply: const ReplyQuote(eventId: "original", body: "quoted text"),
      ),
    ]);
    await t.pump();
    check(find.text("quoted text")).findsOne();
    check(t.widget<MediaView>(find.byType(MediaView)).corners)
        .equals(BorderRadius.circular(20));
  });
}

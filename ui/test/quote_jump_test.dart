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
import "package:material_ui/material_ui.dart";

void main() {
  final session = MockLoom();
  final Contact person = session.book.contacts.firstWhere(
    (p) => p.id == "ines",
  );
  final String room = person.routes.first.roomId;
  // The thread line runs in the face column, which only group chats have.
  final Contact group = session.book.contacts.firstWhere(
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

  testWidgets("the gutter detours only around intervening left bubbles", (
    t,
  ) async {
    final String inGroup = group.routes.first.roomId;
    for (final (endpointsOwn, betweenOwn) in [
      (false, false),
      (true, true),
      (true, false),
    ]) {
      Event message(String id, {required bool own, String? target}) => event(
        id,
        own: own,
        inRoom: inGroup,
        reply: target == null
            ? null
            : ReplyQuote(eventId: target, body: "preview of $target"),
      );
      await show(t, [
        message("start", own: endpointsOwn),
        message("middle A", own: betweenOwn),
        message("middle B", own: betweenOwn),
        message("reply", own: endpointsOwn, target: "start"),
        message("final reply", own: endpointsOwn, target: "reply"),
      ], who: group);
      await t.pumpAndSettle();
      RenderBox line(String body) => t.renderObject<RenderBox>(
        find.ancestor(
          of: find.text(body, findRichText: true),
          matching: find.byType(ThreadLine),
        ),
      );
      final bool detour = endpointsOwn && !betweenOwn;
      for (final body in ["middle A", "middle B"]) {
        check(line(body)).legacyMatcher(
          (paints..something((method, args) {
                if (method != #drawPath) return false;
                final Rect bounds = (args.first as Path).getBounds();
                return detour
                    ? bounds.left < 14 && bounds.right == 14
                    : bounds.left == 14 && bounds.right == 14;
              }))
              as Matcher,
        );
      }
      if (endpointsOwn) {
        // The through line and the open hook are separate contours, not the
        // old single lobe at a continuing outgoing reply.
        check(line("reply")).legacyMatcher(
          (paints..something(
                (method, args) =>
                    method == #drawPath &&
                    (args.first as Path).computeMetrics().length == 2,
              ))
              as Matcher,
        );
      }
    }
  });

  testWidgets("only adjacent targets omit the quote, even with a thread line", (
    t,
  ) async {
    final String inGroup = group.routes.first.roomId;
    final Event groupReply = event(
      "reply",
      reply: const ReplyQuote(eventId: "original", body: "quoted text"),
      inRoom: inGroup,
    );
    await show(t, [event("original", inRoom: inGroup), groupReply], who: group);
    await t.pumpAndSettle();
    check(find.text("quoted text")).findsNothing();
    await show(t, [
      event("original", inRoom: inGroup),
      event("between", inRoom: inGroup),
      groupReply,
    ], who: group);
    await t.pumpAndSettle();
    check(find.text("quoted text")).findsOne();
    await show(t, [event("between", inRoom: inGroup), groupReply], who: group);
    await t.pumpAndSettle();
    check(find.text("quoted text")).findsOne();
  });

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

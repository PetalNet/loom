import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/preview/presentation/openbubbles_reply_line.dart";
import "package:loom_ui_shell/src/features/preview/presentation/reply_line_lab.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

// Rows marked "own" are yours. A target is the row a message replies to.
List<Event> chat(List<int?> targets, {Set<int> own = const {}}) => [
  for (final (i, target) in targets.indexed)
    (
      roomId: "room",
      id: "$i",
      eventId: "$i",
      body: "Message $i",
      time: DateTime(2026, 1, 1, 9, i),
      delivery: own.contains(i) ? Delivery.sent : Delivery.received,
      written: null,
      uploadPercent: null,
      readAt: null,
      reactions: {},
      media: null,
      reply: target == null ? null : ReplyQuote(eventId: "$target"),
      readers: [],
      rejected: null,
      myReactions: {},
      tapbacks: {},
      geo: null,
      html: null,
      sender: own.contains(i) ? null : "@fern:example.org",
      senderName: own.contains(i) ? null : "Fern Abel",
      senderAvatar: null,
      kind: "text",
      edited: false,
    ),
];

void main() {
  group("OpenBubbles' rules", () {
    test("a reply right under its original joins it with no small copy", () {
      final [first, reply] = openBubblesRows(chat([null, 0]));
      check(first.line).isTrue();
      check(first.connectUpper).isFalse();
      check(first.connectLower).isTrue();
      check(reply.quote).isNull();
      check(reply.line).isTrue();
      check(reply.connectUpper).isTrue();
      check(reply.connectLower).isFalse();
    });

    test("a reply further down gets a small copy of its original above", () {
      final rows = openBubblesRows(chat([null, null, 0]));
      // The original has a thread and a message under it, so OpenBubbles
      // decorates it, with nothing to join on either side.
      check(rows[0].line).isTrue();
      check(rows[0].connectUpper).isFalse();
      check(rows[0].connectLower).isFalse();
      check(rows[1].line).isFalse();
      check(rows[2].quote?.id).equals("0");
      check(rows[2].quoteLine).isTrue();
      check(rows[2].connectUpper).isTrue();
    });

    test("a small copy from the other side carries no line", () {
      final rows = openBubblesRows(chat([null, null, 0], own: {2}));
      check(rows[2].quote?.id).equals("0");
      check(rows[2].quoteLine).isFalse();
      // The reply's own bubble still draws its upper line.
      check(rows[2].line).isTrue();
      check(rows[2].connectUpper).isTrue();
    });

    test("replies in one thread join downward only on the same side", () {
      // A reply to a reply belongs to the first message's thread.
      final rows = openBubblesRows(chat([null, 0, 1, 2], own: {3}));
      check(rows[1].connectLower).isTrue();
      check(rows[2].quote).isNull();
      check(rows[2].connectLower).isFalse();
      check(rows[3].quote).isNull();
      check(rows[3].connectUpper).isTrue();
    });

    test("a reply to a message that is not loaded has no small copy", () {
      final rows = openBubblesRows([
        ...chat([null]),
        (chat([null, null]).last, const ReplyQuote(eventId: "gone")).apply(),
      ]);
      check(rows[1].quote).isNull();
      check(rows[1].connectUpper).isTrue();
    });
  });

  testWidgets("rows from different senders sit 5 further apart on each side", (
    t,
  ) async {
    t.view.physicalSize = const Size(390, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    // Rows 1 and 2 are yours; 0 and 3 are someone else's, and 3 replies to 0.
    final events = chat([null, null, null, 0, 0], own: {1, 2});
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: OpenBubblesReplies(events: events, group: true)),
      ),
    );
    Rect row(int n) => t.getRect(find.byKey(ValueKey("$n")));
    // A row's own bubble, not a small copy of it over a reply.
    Rect bubble(int n) => t.getRect(
      find
          .ancestor(
            of: find.descendant(
              of: find.byKey(ValueKey("$n")),
              matching: find.text("Message $n"),
            ),
            matching: find.byType(Container),
          )
          .first,
    );
    // The same sender twice: 2 under one bubble and 2 over the next.
    check(bubble(2).top - bubble(1).bottom).equals(4);
    check(bubble(4).top - bubble(3).bottom).equals(4);
    // Another sender: 5 more from each of the two rows.
    check(bubble(1).top - bubble(0).bottom).equals(14);
    // The gap is outside the box the line is drawn in, so a line between
    // two senders' rows stops short of the next row by it.
    // Row 3 has two: around the small copy, and around its own bubble.
    final lined = find.descendant(
      of: find.byKey(const ValueKey("3")),
      matching: find.byWidgetPredicate(
        (w) => w is DecoratedBox && w.decoration is OpenBubblesReplyLine,
      ),
    );
    check(lined).findsExactly(2);
    check(row(3).bottom - t.getRect(lined.last).bottom).equals(2);
    check(t.getRect(lined.first).top - row(3).top).equals(7);
  });

  group("OpenBubbles' line", () {
    const box = Size(355, 40);
    OpenBubblesReplyLine line({
      required bool own,
      bool upper = false,
      bool lower = false,
    }) => OpenBubblesReplyLine(
      isFromMe: own,
      connectUpper: upper,
      connectLower: lower,
      color: const Color(0xFF000000),
      paneWidth: 390,
    );

    test("theirs turns in from 35 inside the far edge to mid height", () {
      // Down the box at x = 355 - 35, a quarter turn of radius 20, then
      // straight on to three quarters of the conversation's width.
      final upper = line(own: false, upper: true).path(Offset.zero, box);
      check(upper.getBounds()).equals(const Rect.fromLTRB(292.5, 0, 320, 20));
      final lower = line(own: false, lower: true).path(Offset.zero, box);
      check(lower.getBounds()).equals(const Rect.fromLTRB(292.5, 20, 320, 40));
    });

    test("yours turns in from 35 inside the near edge", () {
      // 355 + 35 - 292.5 - 30 = 67.5 is where the straight run stops.
      final upper = line(own: true, upper: true).path(Offset.zero, box);
      check(upper.getBounds()).equals(const Rect.fromLTRB(35, 0, 67.5, 20));
      final lower = line(own: true, lower: true).path(Offset.zero, box);
      check(lower.getBounds()).equals(const Rect.fromLTRB(35, 20, 67.5, 40));
    });

    test("a tall box keeps the turn at 30 and runs straight before it", () {
      final path = line(
        own: false,
        upper: true,
      ).path(Offset.zero, const Size(355, 100));
      check(path.getBounds()).equals(const Rect.fromLTRB(290, 0, 320, 50));
      // Straight for the first 20 down, where the turn starts.
      final metric = path.computeMetrics().single;
      check(metric.getTangentForOffset(20)!.position).equals(
        const Offset(320, 20),
      );
    });

    test("with neither side joined it draws nothing", () {
      check(
        line(own: false).path(Offset.zero, box).computeMetrics(),
      ).isEmpty();
    });
  });

  testWidgets("the comparison draws one chat both ways at phone width", (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    // Tall enough for each drawing's full 844, so every row is built.
    t.view.physicalSize = const Size(1000, 1100);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final session = MockLoom(replyLines: true);
    var closed = false;
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(
          home: ReplyLineLab(session: session, onClose: () => closed = true),
        ),
      ),
    );
    await t.pumpAndSettle();
    check(find.text("Loom now")).findsOne();
    check(find.text("OpenBubbles, ported")).findsOne();
    // Loom's own chat window, with its own thread line, is one side.
    final loom = find.byType(Conversation);
    check(t.getSize(loom).width).equals(ReplyLineLab.phone);
    check(
      find.descendant(of: loom, matching: find.byType(ThreadLine)),
    ).findsAtLeast(1);
    // The port is the other, and draws the same messages.
    final port = find.byType(OpenBubblesReplies);
    check(t.getSize(port).width).equals(ReplyLineLab.phone);
    for (final body in ["Top one, next to the trays.", "Thanks, all."]) {
      check(
        find.descendant(
          of: loom,
          matching: find.textContaining(body, findRichText: true),
        ),
      ).findsAtLeast(1);
      check(
        find.descendant(of: port, matching: find.text(body)),
      ).findsAtLeast(1);
    }
    // "Which shelf are the reels on?" answers a message three rows up, so
    // the port shows a small copy of that one above it.
    check(
      find.descendant(
        of: port,
        matching: find.text("Bring the spare reels too."),
      ),
    ).findsExactly(2);
    await t.tap(find.byTooltip("Close"));
    check(closed).isTrue();
  });

  test("the fixture chat is only in the comparison's session", () {
    bool has(MockLoom session) =>
        session.book.contacts.any((p) => p.id == MockLoom.replyLinesChat);
    check(has(MockLoom())).isFalse();
    check(has(MockLoom(replyLines: true))).isTrue();
  });
}

extension on (Event, ReplyQuote) {
  /// The event, as a reply.
  Event apply() => (
    roomId: $1.roomId,
    id: $1.id,
    eventId: $1.eventId,
    body: $1.body,
    time: $1.time,
    delivery: $1.delivery,
    written: null,
    uploadPercent: null,
    readAt: null,
    reactions: {},
    media: null,
    reply: $2,
    readers: [],
    rejected: null,
    myReactions: {},
    tapbacks: {},
    geo: null,
    html: null,
    sender: $1.sender,
    senderName: $1.senderName,
    senderAvatar: null,
    kind: "text",
    edited: false,
  );
}

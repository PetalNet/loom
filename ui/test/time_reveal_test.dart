import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart" hide test, testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/ago.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/time_reveal.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

import "fixed_clock.dart";

/// #400: a tap on a message moves nothing, and a sideways swipe shows the
/// times of every message, photos included.
void main() {
  final session = MockLoom();
  final Contact person = session.book.contacts.firstWhere(
    (p) => p.id == "ines",
  );
  final String room = person.routes.first.roomId;
  Event event(
    String id, {
    MediaInfo? media,
    bool own = false,
    Delivery? delivery,
    DateTime? readAt,
    DateTime? written,
  }) => Event(
    id: id,
    roomId: room,
    eventId: id,
    body: id,
    time: DateTime(2026, 1, 5, 9, 41),
    delivery: delivery ?? (own ? Delivery.sent : Delivery.received),
    written: written,
    readAt: readAt,
    media: media,
    sender: "@sender:example.org",
    readers: [],
    reactions: {},
    myReactions: {},
    tapbacks: {},
  );
  const photo = MediaInfo(
    source: "launch",
    filename: "launch.jpg",
    mimetype: "image/jpeg",
    width: 640,
    height: 360,
  );
  Future<void> show(WidgetTester t, List<Event> events) async {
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
          ).overrideWithValue(AsyncData(events.toIList())),
        ],
        child: MaterialApp(
          home: Conversation(person: person, initialRoom: room),
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
  }

  final Finder times = find.byKey(TimeSlot.label, skipOffstage: false);
  double screen(WidgetTester t) =>
      t.view.physicalSize.width / t.view.devicePixelRatio;

  testWidgets("a tap on a message moves nothing and shows no time", (t) async {
    await show(t, [event("first"), event("second"), event("mine", own: true)]);
    Map<String, Rect> places() => {
      for (final id in ["first", "second", "mine"])
        id: t.getRect(find.text(id)),
    };
    final Map<String, Rect> before = places();
    for (final id in ["first", "mine"]) {
      await t.tap(find.text(id));
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      check(places()).deepEquals(before);
      // Every time still waits past the end edge.
      for (final Element e in times.evaluate()) {
        check(t.getRect(find.byElementPredicate((x) => x == e)).left)
            .isGreaterOrEqual(screen(t));
      }
    }
  });

  testWidgets("a message that waited offline shows when it was written, and "
      "its info when it was sent (#461)", (t) async {
    await show(t, [
      event("online", own: true),
      event("today", own: true, written: DateTime(2026, 1, 5, 7, 5)),
      event("before", written: DateTime(2026, 1, 4, 23, 50)),
    ]);
    final Set<String> shown = {
      for (final e in times.evaluate()) (e.widget as Text).data!,
    };
    final String day = dayLabel(DateTime(2026, 1, 4), clock.now());
    check(shown).unorderedEquals({"9:41", "7:05", "$day 11:50"});

    await t.longPress(find.text("today"));
    await t.pumpAndSettle();
    await t.tap(find.text("More"));
    await t.pumpAndSettle();
    await t.tap(find.text("Info"));
    await t.pumpAndSettle();
    check(find.textContaining("7:05").hitTestable()).findsOne();
    check(find.textContaining("9:41").hitTestable()).findsOne();
  });

  testWidgets("a sideways swipe slides every row together and shows each "
      "time, a photo's too", (t) async {
    await show(t, [
      event("first"),
      event("photo", media: photo),
      event("mine", own: true),
    ]);
    check(times).findsExactly(3);
    List<Rect> stamps() => [
      for (final e in times.evaluate())
        t.getRect(find.byElementPredicate((x) => x == e)),
    ];
    final ({Rect first, Rect mine, Rect photo}) rest = (
      first: t.getRect(find.text("first")),
      photo: t.getRect(find.byType(MediaView)),
      mine: t.getRect(find.text("mine")),
    );
    final List<Rect> restStamps = stamps();
    final TestGesture drag = await t.startGesture(
      t.getCenter(find.text("first")),
    );
    for (var i = 0; i < 6; i++) {
      await drag.moveBy(const Offset(-30, 0));
      await t.pump();
    }
    // Fully open: each row sits exactly one column over, at the same
    // height, and all three times are inside the screen.
    const over = Offset(-TimeReveal.width, 0);
    check(t.getRect(find.text("first"))).equals(rest.first.shift(over));
    check(t.getRect(find.byType(MediaView))).equals(rest.photo.shift(over));
    check(t.getRect(find.text("mine"))).equals(rest.mine.shift(over));
    final List<Rect> open = stamps();
    for (final (i, r) in open.indexed) {
      check(r).equals(restStamps[i].shift(over));
      check(r.right).isLessOrEqual(screen(t));
    }
    // Each time is level with its own message.
    final List<double> levels = [for (final r in open) r.center.dy]..sort();
    check(levels[0]).isCloseTo(rest.first.center.dy, 1);
    check(levels[1]).isCloseTo(rest.photo.center.dy, 1);
    // Yours has what became of it under its time; the pair is level.
    final Finder status = find.byKey(TimeSlot.statusLabel);
    final Rect sent = t.getRect(status);
    final Rect at = t.getRect(
      find.descendant(
        of: find.ancestor(of: status, matching: find.byType(TimeSlot)),
        matching: times,
      ),
    );
    check(sent.top).isGreaterOrEqual(at.bottom - .01);
    check(at.expandToInclude(sent).center.dy).isCloseTo(rest.mine.center.dy, 1);
    check(find.text("9:41", skipOffstage: false)).findsExactly(3);

    // Letting go slides everything back to where it was.
    await drag.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 90));
    final double mid = t.getRect(find.text("first")).left - rest.first.left;
    check(mid).isLessThan(0);
    check(mid).isGreaterThan(-TimeReveal.width);
    check(t.getRect(find.text("mine")).left - rest.mine.left)
        .isCloseTo(mid, 1e-6);
    await t.pumpAndSettle();
    check(t.getRect(find.text("first"))).equals(rest.first);
    check(t.getRect(find.text("mine"))).equals(rest.mine);
    check(stamps()).deepEquals(restStamps);
  });

  testWidgets("a message you sent says what became of it beside its time", (
    t,
  ) async {
    await show(t, [
      event("theirs"),
      event("sent", own: true),
      event("delivered", delivery: Delivery.delivered),
      event("seen", delivery: Delivery.read),
      event(
        "timed",
        delivery: Delivery.read,
        readAt: DateTime(2026, 1, 5, 9, 47),
      ),
      event("waiting", delivery: Delivery.queued),
    ]);
    final List<String?> shown = [
      for (final slot in t.widgetList<TimeSlot>(
        find.byType(TimeSlot, skipOffstage: false),
      ))
        slot.status,
    ];
    // A received message has only its time, and one still sending says so
    // under its bubble.
    check(
      shown,
    ).unorderedEquals([null, "Sent", "Delivered", "Read", "Read 9:47", null]);
    // Each fits in the column the swipe opens.
    final TestGesture drag = await t.startGesture(
      t.getCenter(find.text("theirs")),
    );
    for (var i = 0; i < 6; i++) {
      await drag.moveBy(const Offset(-30, 0));
      await t.pump();
    }
    final Finder labels = find.byKey(TimeSlot.statusLabel, skipOffstage: false);
    check(labels).findsExactly(4);
    for (final Element e in labels.evaluate()) {
      final Rect r = t.getRect(find.byElementPredicate((x) => x == e));
      check(r.left).isGreaterOrEqual(screen(t) - TimeReveal.width);
      check(r.right).isLessOrEqual(screen(t));
    }
    await drag.up();
    await t.pumpAndSettle();
  });

  testWidgets("a swipe the other way shows no times", (t) async {
    await show(t, [event("mine", own: true)]);
    final Rect rest = t.getRect(find.text("mine"));
    // On the blank start side, clear of the bubble's own swipe to reply.
    final TestGesture drag = await t.startGesture(Offset(60, rest.center.dy));
    for (var i = 0; i < 4; i++) {
      await drag.moveBy(const Offset(30, 0));
      await t.pump();
    }
    check(t.getRect(find.text("mine"))).equals(rest);
    await drag.up();
    await t.pumpAndSettle();
  });

  testWidgets("with reduced motion the times go back at once", (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: TimeReveal(
            child: SizedBox.expand(
              child: TimeShift(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: TimeSlot(time: "9:41", own: false, child: Text("hi")),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final Rect rest = t.getRect(find.text("hi"));
    final TestGesture drag = await t.startGesture(const Offset(300, 300));
    for (var i = 0; i < 4; i++) {
      await drag.moveBy(const Offset(-30, 0));
      await t.pump();
    }
    check(t.getRect(find.text("hi")).left).equals(rest.left - TimeReveal.width);
    await drag.up();
    await t.pump();
    check(t.getRect(find.text("hi"))).equals(rest);
  });
}

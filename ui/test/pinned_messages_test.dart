import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/pins.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_menu.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/pinned_banner.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/select_text.dart";
import "package:loom_ui_shell/src/features/networks/matrix_chat.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

const _group = "!weekenders-matrix:example.org";

Event _event(
  String id, {
  String room = _group,
  bool own = false,
  String? eventId,
}) => Event(
  id: id,
  roomId: room,
  eventId: eventId ?? "\$$id",
  body: "$id body",
  time: DateTime(2026),
  delivery: own ? Delivery.sent : Delivery.received,
  sender: "@noor:example.org",
  senderName: "Noor",
  readers: [],
  reactions: {},
  myReactions: {},
  tapbacks: {},
);

PinnedMessage _pin(String id, int ts, {bool own = false, String? text}) =>
    PinnedMessage(
      eventId: "\$$id",
      sender: "@noor:example.org",
      senderName: "Noor",
      isOwn: own,
      body: "$id body",
      text: text,
      ts: BigInt.from(ts),
    );

void main() {
  test("the preview pins and unpins a group's messages", () async {
    final session = MockLoom();
    final TimelineEntry first =
        (await session.timeline(roomId: _group).first).first;
    final String id = first.eventId!;
    RoomPins pins = await session.pins(roomId: _group).first;
    check(pins.canPin).isTrue();
    check(pins.messages).isEmpty();

    await MatrixChatAdapter(session).pin(_event("x", eventId: id), on: true);
    pins = await session.pins(roomId: _group).first;
    check(pins.messages.map((m) => m.eventId)).deepEquals([id]);
    check(pins.messages.single.body).equals(first.body);

    await session.setPinned(roomId: _group, eventId: id, on: false);
    check((await session.pins(roomId: _group).first).messages).isEmpty();
    // Two people have nothing to pin for each other.
    check((await session.pins(roomId: "!theo-matrix:example.org").first).canPin)
        .isFalse();
  });

  testWidgets("the message menu has Pin or Unpin only where it can work", (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(MockLoom()),
        child: const MaterialApp(home: Scaffold(body: SizedBox.expand())),
      ),
    );
    MessageChoice? picked;
    Future<void> open({required bool? pinned}) async {
      picked = null;
      unawaited(
        showMessageMenu(
          tester.element(find.byType(Scaffold)),
          event: _event("one"),
          own: false,
          from: const Rect.fromLTWH(20, 120, 160, 40),
          pinned: pinned,
        ).then((choice) => picked = choice),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text("More"));
      await tester.pumpAndSettle();
    }

    await open(pinned: null);
    check(find.text("Pin").evaluate()).isEmpty();
    check(find.text("Unpin").evaluate()).isEmpty();
    Navigator.of(tester.element(find.text("Reply"))).pop();
    await tester.pumpAndSettle();

    await open(pinned: false);
    check(find.text("Unpin").evaluate()).isEmpty();
    await tester.tap(find.text("Pin"));
    await tester.pumpAndSettle();
    check(picked).equals(MessageAction.pin);

    await open(pinned: true);
    check(find.text("Pin").evaluate()).isEmpty();
    await tester.tap(find.text("Unpin"));
    await tester.pumpAndSettle();
    check(picked).equals(MessageAction.unpin);
  });

  group("the banner", () {
    final session = MockLoom();
    final Contact group = session.book.contacts.firstWhere(
      (p) => p.id == "weekenders",
    );
    late StreamController<RoomPins?> pins;

    Future<void> show(
      WidgetTester t, {
      bool still = false,
      List<Event>? events,
    }) async {
      pins = StreamController<RoomPins?>();
      addTearDown(pins.close);
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel("com.llfbandit.record/messages"),
        (_) async => null,
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...previewOverrides(session),
            mergedConversationProvider(session, group.id).overrideWithValue(
              AsyncData(
                (events ?? [_event("map"), _event("gate"), _event("bus")])
                    .toIList(),
              ),
            ),
            roomPinsProvider((session, _group))
                .overrideWith((ref) => pins.stream),
          ],
          child: MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: still),
              child: Conversation(person: group, initialRoom: _group),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    double height(WidgetTester t) =>
        t.getSize(find.byType(PinnedBanner)).height;

    testWidgets("unfolds with the first pin and folds away with the last", (
      t,
    ) async {
      await show(t);
      check(height(t)).equals(0);
      check(find.textContaining("Pinned message").evaluate()).isEmpty();

      pins.add(RoomPins(messages: [_pin("gate", 2)], canPin: true));
      await t.pump();
      await t.pump();
      // Opening: part of the way on the frames between.
      await t.pump(const Duration(milliseconds: 60));
      check(height(t)).isGreaterThan(0);
      check(height(t)).isLessThan(PinnedBanner.height);
      await t.pumpAndSettle();
      check(height(t)).equals(PinnedBanner.height);
      check(find.text("Pinned message").evaluate()).length.equals(1);
      check(find.text("Noor: gate body").evaluate()).length.equals(1);

      pins.add(const RoomPins(messages: [], canPin: true));
      await t.pump();
      await t.pump();
      await t.pump(const Duration(milliseconds: 60));
      // Closing: what it showed is still drawn as it shrinks.
      check(height(t)).isGreaterThan(0);
      check(find.text("Noor: gate body").evaluate()).length.equals(1);
      await t.pumpAndSettle();
      check(height(t)).equals(0);
      check(find.textContaining("Pinned message").evaluate()).isEmpty();
    });

    testWidgets("shows the newest pin, and a tap brings up the one before", (
      t,
    ) async {
      await show(t);
      pins.add(
        RoomPins(
          messages: [_pin("map", 1), _pin("bus", 3, own: true)],
          canPin: false,
        ),
      );
      await t.pumpAndSettle();
      check(find.text("Pinned message 2 of 2").evaluate()).length.equals(1);
      check(find.text("You: bus body").evaluate()).length.equals(1);

      await t.tap(find.byType(PinnedBanner));
      await t.pumpAndSettle();
      check(find.text("Pinned message 1 of 2").evaluate()).length.equals(1);
      check(find.text("Noor: map body").evaluate()).length.equals(1);
      check(find.text("You: bus body").evaluate()).isEmpty();

      // Round to the newest again.
      await t.tap(find.byType(PinnedBanner));
      await t.pumpAndSettle();
      check(find.text("Pinned message 2 of 2").evaluate()).length.equals(1);

      // A pin for a photo the chat cannot reach says so; nothing jumps.
      pins.add(RoomPins(messages: [_pin("lost", 0)], canPin: false));
      await t.pumpAndSettle();
      await t.tap(find.byType(PinnedBanner));
      await t.pumpAndSettle();
      check(find.text("That message is too far back to show here.").evaluate())
          .length
          .equals(1);
    });

    testWidgets("a tap scrolls the chat to a message that is far up", (
      t,
    ) async {
      await show(
        t,
        events: [
          _event("rules"),
          for (var i = 0; i < 60; i++) _event("walk$i"),
        ],
      );
      final Finder rules = find.text("rules body", findRichText: true);
      // Too far up to be built, let alone seen.
      check(rules.evaluate()).isEmpty();
      pins.add(RoomPins(messages: [_pin("rules", 1)], canPin: false));
      await t.pumpAndSettle();
      await t.tap(find.byType(PinnedBanner));
      await t.pumpAndSettle();
      check(rules.evaluate()).length.equals(1);
      final Rect banner = t.getRect(find.byType(PinnedBanner));
      check(t.getRect(rules).top).isGreaterThan(banner.bottom);
      check(t.getRect(rules).bottom).isLessThan(600);
      check(find.byType(SelectTextPage).evaluate()).isEmpty();
      check(find.textContaining("too far back").evaluate()).isEmpty();
      await t.pump(const Duration(seconds: 2));
    });

    testWidgets("a text pinned too far back opens to be read in full", (
      t,
    ) async {
      await show(t);
      const rules = "Be kind.\nBring water.\nNo dogs past the gate.";
      pins.add(
        RoomPins(messages: [_pin("old", 0, text: rules)], canPin: false),
      );
      await t.pumpAndSettle();
      await t.tap(find.byType(PinnedBanner));
      await t.pumpAndSettle();
      final SelectTextPage page = t.widget<SelectTextPage>(
        find.byType(SelectTextPage),
      );
      check(page.body).equals(rules);
      check(page.sender).equals("Noor");
      check(find.textContaining("too far back").evaluate()).isEmpty();
    });

    testWidgets("with reduced motion it opens at once", (t) async {
      await show(t, still: true);
      pins.add(RoomPins(messages: [_pin("gate", 2)], canPin: true));
      await t.pump();
      await t.pump();
      check(height(t)).equals(PinnedBanner.height);
    });
  });
}

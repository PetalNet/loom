import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/preview_label.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/domain/room_events.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

/// A call as the core sends it (#254): its kind says voice or video and its
/// body is the whole line.
TimelineEntry _call(String id, String kind, String body, {bool own = false}) =>
    TimelineEntry(
      id: id,
      sender: own ? "@me:x" : "@noor:x",
      senderName: own ? "Me" : "Noor",
      body: body,
      ts: BigInt.from(1741003200000),
      isOwn: own,
      kind: kind,
      edited: false,
      eventId: "\$$id",
      reactions: {},
      myReactions: [],
      reactionStates: {},
      reactionBridge: {},
      tapbacks: {},
      readBy: [],
      readReceipts: [],
    );

void main() {
  const lines = [
    ("a", "call_voice", "Noor started a voice call"),
    ("b", "call_video", "Video call ended · 4 min 12 sec"),
    ("c", "call_voice", "Missed voice call"),
    ("d", "call", "Noor started a call"),
  ];

  test("a call is a system line, never a message bubble or a receipt", () {
    final List<Event> events = RoomEvents("@me:x", "!room:x")([
      for (final (id, kind, body) in lines) _call(id, kind, body),
      _call("mine", "call_video", "You started a video call", own: true),
    ]);
    check(events.map((e) => e.body)).deepEquals([
      for (final (_, _, body) in lines) body,
      "You started a video call",
    ]);
    check(events.map((e) => e.delivery))
        .every((d) => d.equals(Delivery.system));
    check(events.map((e) => e.kind)).deepEquals([
      "call_voice",
      "call_video",
      "call_voice",
      "call",
      "call_video",
    ]);
  });

  testWidgets("voice and video calls are drawn with different icons", (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(420, 1200));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final session = MockLoom();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    final String room = person.routes.first.roomId;
    final List<Event> events = RoomEvents("@me:x", room)([
      for (final (id, kind, body) in lines) _call(id, kind, body),
    ]);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: ProviderContainer.test(
          overrides: [
            ...previewOverrides(session),
            mergedConversationProvider(
              session,
              person.id,
            ).overrideWith((ref) => AsyncData(events.toIList())),
          ],
        ),
        child: MaterialApp(
          home: Conversation(
            session: session,
            person: person,
            initialRoom: room,
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    IconData? iconOf(String body) {
      final Finder row = find.ancestor(
        of: find.text(body),
        matching: find.byType(Row),
      );
      final Finder icons = find.descendant(
        of: row.first,
        matching: find.byType(Icon),
      );
      return icons.evaluate().isEmpty ? null : t.widget<Icon>(icons.first).icon;
    }

    for (final (_, _, body) in lines) {
      check(because: body, find.text(body).evaluate()).length.equals(1);
    }
    check(find.text("(unsupported event)").evaluate()).isEmpty();
    check(iconOf("Noor started a voice call")).equals(Symbols.call_rounded);
    check(iconOf("Missed voice call")).equals(Symbols.call_rounded);
    check(iconOf("Video call ended · 4 min 12 sec"))
        .equals(Symbols.videocam_rounded);
    // The events did not say which: a phone, as for any call.
    check(iconOf("Noor started a call")).equals(Symbols.call_rounded);
  });

  test("a call preview in the room list has its icon", () {
    check(previewPresentation("Voice call").icon).equals(Symbols.call_rounded);
    check(previewPresentation("Video call").icon)
        .equals(Symbols.videocam_rounded);
    check(previewPresentation("Video call").text).equals("Video call");
  });
}

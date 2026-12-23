import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/domain/photo_stack.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/photo_stack.dart";
import "package:loom_ui_shell/src/features/media/presentation/lightbox.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

/// #399: photos sent close together draw as one stack, as in Beeper; photos
/// sent apart stay separate messages.
void main() {
  final session = MockLoom();
  final person = session.book.contacts.firstWhere((p) => p.id == "ines");
  final room = person.routes.first.roomId;
  final start = DateTime(2026, 3, 4, 10);
  Event event(
    String id,
    int seconds, {
    bool photo = true,
    String? caption,
    ReplyQuote? reply,
    bool own = false,
    String sender = "@tester:example.org",
    Delivery? delivery,
    Map<String, List<String>> reactions = const {},
  }) => (
    id: id,
    roomId: room,
    eventId: id,
    body: id,
    time: start.add(Duration(seconds: seconds)),
    delivery: delivery ?? (own ? Delivery.sent : Delivery.received),
    uploadPercent: null,
    readAt: null,
    media: photo
        ? MediaInfo(
            source: MockLoom.photos.keys.elementAt(
              seconds % MockLoom.photos.length,
            ),
            filename: "$id.jpg",
            mimetype: "image/jpeg",
            width: 512,
            height: 512,
            caption: caption,
          )
        : null,
    geo: null,
    html: null,
    reply: reply,
    sender: own ? "@me:example.org" : sender,
    senderName: null,
    senderAvatar: null,
    kind: "text",
    edited: false,
    readers: [],
    reactions: reactions,
    myReactions: {},
    tapbacks: {},
    rejected: null,
  );

  group("which photos stack", () {
    test("photos seconds apart stack; a minute or more apart do not", () {
      check(photoStacks([event("a", 0), event("b", 5), event("c", 40)]))
          .deepEquals({0: 3});
      check(photoStacks([event("a", 0), event("b", 60)])).isEmpty();
      // Consecutive, yet sent an hour apart.
      check(photoStacks([event("a", 0), event("b", 3600)])).isEmpty();
    });

    test("a text, another sender or another side ends the stack", () {
      check(
        photoStacks([
          event("a", 0),
          event("b", 2),
          event("text", 4, photo: false),
          event("c", 6),
        ]),
      ).deepEquals({0: 2});
      check(
        photoStacks([
          event("a", 0),
          event("b", 2, sender: "@other:example.org"),
        ]),
      ).isEmpty();
      check(photoStacks([event("a", 0), event("b", 2, own: true)])).isEmpty();
    });

    test("a caption, a reply or a failed send keeps a photo on its own", () {
      check(photoStacks([event("a", 0), event("b", 2, caption: "The pier")]))
          .isEmpty();
      check(
        photoStacks([
          event("a", 0),
          event(
            "b",
            2,
            reply: const ReplyQuote(eventId: "a", body: "photo"),
          ),
        ]),
      ).isEmpty();
      check(
        photoStacks([
          event("a", 0, own: true),
          event("b", 2, own: true, delivery: Delivery.failed),
          event("c", 4, own: true),
          event("d", 6, own: true),
        ]),
      ).deepEquals({2: 2});
    });

    test("photos either side of midnight do not stack", () {
      final late = DateTime(2026, 3, 4, 23, 59, 50).difference(start).inSeconds;
      check(photoStacks([event("a", late), event("b", late + 20)])).isEmpty();
    });
  });

  group("layout", () {
    test("every count fills the width with no overlap", () {
      for (final count in [2, 3, 4, 5, 9]) {
        final cells = stackLayout(count, 300);
        check(cells.length).equals(count > stackShown ? stackShown : count);
        for (final (i, a) in cells.indexed) {
          check(a.left).isGreaterOrEqual(0);
          check(a.right).isLessOrEqual(300.001);
          for (final b in cells.skip(i + 1)) {
            check(a.overlaps(b)).isFalse();
          }
        }
        check(cells.map((r) => r.right).reduce((a, b) => a > b ? a : b))
            .isCloseTo(300, .001);
      }
    });
  });

  Future<void> show(
    WidgetTester t,
    List<Event> events, {
    Size size = const Size(440, 800),
  }) async {
    await t.binding.setSurfaceSize(size);
    addTearDown(() => t.binding.setSurfaceSize(null));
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
          home: Conversation(
            session: session,
            person: person,
            initialRoom: room,
            tick: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets("three photos sent together are one stack", (t) async {
    await show(t, [
      event("hello", 0, photo: false),
      event("a", 100),
      event("b", 103),
      event("c", 106),
    ]);
    check(find.byType(PhotoStack).evaluate()).length.equals(1);
    check(
      find
          .descendant(
            of: find.byType(PhotoStack),
            matching: find.byType(MediaView),
          )
          .evaluate(),
    ).length.equals(3);
    // No photo is also drawn on its own.
    check(find.byType(MediaView).evaluate()).length.equals(3);
    // Less room than three tiles: the stack is no taller than it is wide.
    final size = t.getSize(find.byType(PhotoStack));
    check(size.height).isLessOrEqual(size.width);
  });

  testWidgets("photos sent apart stay separate", (t) async {
    await show(t, [event("a", 0), event("b", 600)]);
    check(find.byType(PhotoStack).evaluate()).isEmpty();
    check(find.byType(MediaView).evaluate()).length.equals(2);
  });

  testWidgets("more than five show five and count the rest", (t) async {
    await show(t, [for (var i = 0; i < 8; i++) event("p$i", i * 2)]);
    check(
      find
          .descendant(
            of: find.byType(PhotoStack),
            matching: find.byType(MediaView),
          )
          .evaluate(),
    ).length.equals(5);
    check(find.text("+3").evaluate()).length.equals(1);
  });

  testWidgets("a tap opens that photo without moving the chat", (t) async {
    // Wide enough for the lightbox's controls in the test font.
    await show(t, [
      event("hello", 0, photo: false),
      event("a", 100),
      event("b", 103),
    ], size: const Size(900, 800));
    final before = t.getRect(find.byType(PhotoStack));
    final first = find
        .descendant(
          of: find.byType(PhotoStack),
          matching: find.byType(MediaView),
        )
        .first;
    await t.tap(first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    final box = t.widget<Lightbox>(find.byType(Lightbox));
    check(box.items[box.initial].id).equals("a");
    check(t.getRect(find.byType(PhotoStack, skipOffstage: false)))
        .equals(before);
  });

  testWidgets("each photo's reactions show under the stack", (t) async {
    await show(t, [
      event(
        "a",
        100,
        reactions: {
          "🌊": ["@tester:example.org"],
        },
      ),
      event("b", 103),
    ]);
    check(find.byType(PhotoStack).evaluate()).length.equals(1);
    check(find.textContaining("🌊").evaluate()).isNotEmpty();
  });
}

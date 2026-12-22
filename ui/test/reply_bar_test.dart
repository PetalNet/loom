import "package:checks/checks.dart";
import "package:flutter/foundation.dart";
import "package:flutter/gestures.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/composer/presentation/emoji_panel.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_text.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

void main() {
  Future<MockLoom> open(WidgetTester t, String id) async {
    await t.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    // Desktop: hover actions show only where a pointer can hover.
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final session = MockLoom();
    final person = session.book.contacts.firstWhere((p) => p.id == id);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: Conversation(
            session: session,
            person: person,
            initialRoom: person.routes.first.roomId,
            tick: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    return session;
  }

  /// Hovers [body]'s bubble and picks Reply, as a mouse does on desktop.
  Future<void> replyTo(WidgetTester t, String body) async {
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    final bubbleText = find.descendant(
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

  testWidgets("the reply bar names who wrote it, never the chat", (t) async {
    await open(t, "weekenders");
    await replyTo(t, "It should be dry by Saturday.");
    check(bar(t)).deepEquals(["Theo Ellis", "It should be dry by Saturday."]);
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
    (
      t,
    ) async {
      await open(t, "weekenders");
      await replyTo(t, "It should be dry by Saturday.");
      final field = find.byType(TextField);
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
    const Contact person = (
      id: "photo-peer",
      name: "June",
      kind: Kind.chats,
      routes: [
        (
          roomId: "!photo-reply:example.org",
          network: Network.matrix,
          handle: "@june:example.org",
        ),
      ],
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: Conversation(
            session: session,
            person: person,
            initialRoom: "!photo-reply:example.org",
            tick: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    final photoTile = find.byType(MediaView).first;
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
}

class _PhotoMock extends MockLoom {
  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) =>
      roomId == "!photo-reply:example.org"
      ? Stream.value([
          TimelineEntry(
            id: "photo-1",
            eventId: r"$photo-1",
            sender: "@june:example.org",
            body: "Photo",
            ts: BigInt.from(
              DateTime(2026, 12, 20, 10).millisecondsSinceEpoch,
            ),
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
        ])
      : super.timeline(roomId: roomId);
}

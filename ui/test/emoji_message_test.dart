import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart" hide expect;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_content.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

Event _event(
  String body, {
  String id = "e",
  String room = "!r:example.org",
  String? html,
  String kind = "text",
  Delivery delivery = Delivery.received,
}) => Event(
  id: id,
  eventId: id,
  roomId: room,
  body: body,
  html: html,
  kind: kind,
  time: DateTime(2026),
  delivery: delivery,
  sender: "@sender:example.org",
);

void main() {
  test("only a text of nothing but emoji is one", () {
    for (final body in [
      "😀",
      " 🎉 🎉\n🎉 ",
      "❤️",
      "👍🏽",
      "☝🏽",
      "👩‍🚀",
      "🏳️‍🌈",
      "❤‍🔥",
      "🇨🇦🇫🇷",
      "🏴󠁧󠁢󠁳󠁣󠁴󠁿",
      "1️⃣#️⃣",
      "©️",
    ]) {
      check(because: body, isEmojiOnly(_event(body))).isTrue();
    }
    for (final body in [
      "",
      " ",
      "ok 👍",
      "👍 ok",
      "👍!",
      "123",
      "#",
      "™",
      "🇨",
      "⌚︎",
      ":)",
      "‍",
    ]) {
      check(because: body, isEmojiOnly(_event(body))).isFalse();
    }
    check(isEmojiOnly(_event("😀", html: "<p>😀</p>"))).isTrue();
    check(isEmojiOnly(_event("😀", html: "<p>😀 hello</p>"))).isFalse();
    check(isEmojiOnly(_event("😀", kind: "notice"))).isFalse();
  });

  testWidgets("a message of only emoji is large, with no bubble", (t) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final session = MockLoom();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    final String room = person.routes.first.roomId;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          mergedConversationProvider(session, person.id).overrideWithValue(
            AsyncData(
              [
                _event("🎉", id: "emoji", room: room),
                _event("party 🎉", id: "words", room: room),
                _event(
                  "😢",
                  id: "failed",
                  room: room,
                  delivery: Delivery.failed,
                ),
              ].toIList(),
            ),
          ),
        ],
        child: MaterialApp(
          home: Conversation(person: person, initialRoom: room),
        ),
      ),
    );
    await t.pumpAndSettle();
    double height(String text) =>
        t.getSize(find.text(text, findRichText: true).first).height;
    BoxDecoration box(String text) =>
        t
                .widget<Container>(
                  find
                      .ancestor(
                        of: find.text(text, findRichText: true).first,
                        matching: find.byType(Container),
                      )
                      .first,
                )
                .decoration!
            as BoxDecoration;
    check(height("🎉")).isGreaterThan(height("party 🎉") * 2);
    check(height("😢")).equals(height("🎉"));
    check(box("🎉").color).isNull();
    check(box("party 🎉").color).isNotNull();
  });
}

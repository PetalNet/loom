import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart" hide expect;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/loom_theme.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_menu.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/select_text.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

void main() {
  for (final width in [412.0, 1400.0]) {
    for (final BubbleDensity density in BubbleDensity.values) {
      testWidgets("a held message keeps its shape while its text is selected "
          "(${density.name}, $width wide)", (t) async {
        t.view
          ..devicePixelRatio = 1
          ..physicalSize = Size(width, 900);
        addTearDown(t.view.reset);
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel("com.llfbandit.record/messages"),
          (_) async => null,
        );
        final session = MockLoom();
        final Contact person = session.book.contacts.firstWhere(
          (p) => p.id == "ines",
        );
        final String room = person.routes.first.roomId;
        for (final (body, own) in [
          ("I can grab coffee", true),
          ("Enough words to need more than a line of it. " * 4, true),
          ("Enough words to need more than a line of it. " * 4, false),
          ("🎉🎉🎉🎉🎉🎉🎉🎉🎉", true),
        ]) {
          final ThemeData base = theme(night: true);
          await t.pumpWidget(
            ProviderScope(
              key: UniqueKey(),
              overrides: [
                ...previewOverrides(session),
                mergedConversationProvider(
                  session,
                  person.id,
                ).overrideWithValue(
                  AsyncData(
                    [
                      Event(
                        id: "e",
                        eventId: "e",
                        roomId: room,
                        body: body,
                        time: DateTime(2026),
                        delivery: own ? Delivery.read : Delivery.received,
                        sender: "@sender:example.org",
                      ),
                    ].toIList(),
                  ),
                ),
              ],
              child: MaterialApp(
                theme: base.copyWith(
                  extensions: [
                    LoomChatStyle(bubbles: BubbleShapeSpec(density: density)),
                  ],
                ),
                home: Conversation(person: person, initialRoom: room),
              ),
            ),
          );
          await t.pumpAndSettle();
          final Finder text = find.text(body, findRichText: true);
          final Rect chat = t.getRect(text.first);
          await t.longPress(text.first);
          await t.pumpAndSettle();
          Rect inside(Type bubble, Finder what) => t.getRect(
            find.descendant(of: find.byType(bubble), matching: what).first,
          );
          final Rect lifted = inside(PlainBubble, text);
          await t.longPress(find.text("Copy"));
          await t.pumpAndSettle();
          final Rect selected = inside(SelectBubble, find.byType(EditableText));
          for (final r in [lifted, selected]) {
            check(because: body, r.height).isCloseTo(chat.height, .01);
            // The field keeps a pixel for its cursor.
            check(because: body, r.left).isCloseTo(chat.left, 1.01);
            check(because: body, r.top).isCloseTo(chat.top, .01);
            check(because: body, r.width).isCloseTo(chat.width, 1.01);
          }
        }
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));
    }
  }
}

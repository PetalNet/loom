import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/expandable_body.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/settings/application/preferences.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  test("the long-message chat is only in the offline preview's session", () {
    bool has(MockLoom session) =>
        session.book.contacts.any((p) => p.id == MockLoom.longMessagesChat);
    check(has(MockLoom())).isFalse();
    check(has(MockLoom(longMessages: true))).isTrue();
  });

  testWidgets("every long-message case is cut off, the caption included", (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    // Tall enough to build the whole chat at a phone's width.
    t.view.physicalSize = const Size(390, 6000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final session = MockLoom(longMessages: true);
    final person = session.book.contacts.firstWhere(
      (p) => p.id == MockLoom.longMessagesChat,
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(
          home: Consumer(
            builder: (_, ref, _) => Conversation(
              session: session,
              person: person,
              tick: ref.read(preferencesProvider.notifier).tick,
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    // Plain text, the long answer, the link, the code block and the caption.
    check(find.byType(ExpandableBody)).findsExactly(6);
    check(find.text("Show more")).findsExactly(5);
    check(find.text("Show less")).findsNothing();
    // Both replies show a small copy of a long original.
    check(find.byType(ReplyQuoteView)).findsExactly(2);
    for (final quote in t.widgetList<ReplyQuoteView>(
      find.byType(ReplyQuoteView),
    )) {
      check(quote.quote.body ?? "").length.isGreaterThan(400);
    }
    for (final copy in t.renderObjectList<RenderBox>(
      find.byType(ReplyQuoteView),
    )) {
      check(copy.size.height).isLessThan(90);
    }

    // The caption opens and closes like any long message.
    final caption = find.ancestor(
      of: find.textContaining("tram depot", findRichText: true),
      matching: find.byType(ExpandableBody),
    );
    check(caption).findsOne();
    final short = t.getSize(caption).height;
    await t.tap(
      find.descendant(of: caption, matching: find.text("Show more")),
    );
    await t.pumpAndSettle();
    check(t.getSize(caption).height).isGreaterThan(short);
    check(
      find.descendant(of: caption, matching: find.text("Show less")),
    ).findsOne();
  });
}

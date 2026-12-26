import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/expandable_body.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  test("the long-message chat is only in the offline preview's session", () {
    bool has(MockLoom session) =>
        session.book.contacts.any((p) => p.id == MockLoom.longMessagesChat);
    check(has(MockLoom())).isFalse();
    check(has(MockLoom(longMessages: true))).isTrue();
  });

  Future<void> open(WidgetTester t, Size window) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = window;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final session = MockLoom(longMessages: true);
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == MockLoom.longMessagesChat,
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(
          home: Consumer(builder: (_, ref, _) => Conversation(person: person)),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  // Plain text, the long answer, the link, the code block and the caption.
  void cutOff(WidgetTester t) {
    for (final part in [
      "Notes from the zine meeting",
      "proofs.example.org",
      "Nothing missing",
      "sheets written to",
      "tram depot",
    ]) {
      final Finder body = find.ancestor(
        of: find.textContaining(part, findRichText: true),
        matching: find.byType(ExpandableBody),
      );
      check(because: part, body).findsOne();
      check(
        because: part,
        find.descendant(of: body, matching: find.text("Show more")),
      ).findsOne();
    }
    check(find.text("Show more")).findsExactly(5);
    check(find.text("Show less")).findsNothing();
  }

  // The test font's glyphs are a full em wide, about twice a real font's, so
  // this window holds about what a 1920-wide desktop window does, and more
  // than a narrower one.
  testWidgets("every long-message case is cut off in a wide window too", (
    t,
  ) async {
    await open(t, const Size(3840, 9000));
    cutOff(t);
  });

  for (final window in [const Size(390, 9000), const Size(3840, 9000)]) {
    testWidgets("a long thread is one line in the chat and whole when opened, "
        "${window.width.round()} wide", (t) async {
      await open(t, window);
      Finder said(String s) => find.textContaining(s, findRichText: true);
      // The message, with no copy of it over any reply.
      check(said("what do we cut first?")).findsOne();
      final Finder pill = find.ancestor(
        of: find.text("12 replies"),
        matching: find.byType(InkWell),
      );
      check(pill).findsOne();
      // Only the summary has any of the replies: the latest.
      check(said("The second colour on the inside pages.")).findsNothing();
      check(said("I will tell Pell before the meeting.")).findsNothing();
      check(find.descendant(of: pill, matching: said("It goes out tonight.")))
          .findsOne();
      check(said("It goes out tonight.")).findsOne();

      // A latest reply that runs long takes no more room than a short one.
      final Finder long = find.ancestor(
        of: find.text("1 reply"),
        matching: find.byType(InkWell),
      );
      check(said("She did, at length.")).findsOne();
      check(t.getSize(long).height).equals(t.getSize(pill).height);
      check(t.getSize(long).width).isLessOrEqual(360);
      check(t.getSize(long).height).isLessThan(60);

      await t.tap(find.text("12 replies"));
      await t.pumpAndSettle();
      check(find.text("Thread")).findsOne();
      check(said("what do we cut first?")).findsOne();
      for (final reply in [
        "The second colour on the inside pages.",
        "Not the colour. Cut the heavier cover stock first.",
        "The cover is what people pick it up for.",
        "Then four pages. Twenty is still five sheets.",
        "Which four, though? Nobody will give theirs up.",
        "The listings. They are out of date by the launch anyway.",
        "Fine by me. The listings go on a loose slip instead.",
        "A slip costs almost nothing on the offcuts.",
        "Agreed. Listings out, slip in, colour and cover stay.",
        "I will tell Pell before the meeting.",
        "Tell the printer too. The sheet count changes the quote.",
        "It goes out tonight.",
      ]) {
        check(because: reply, said(reply)).findsOne();
      }
    });
  }

  testWidgets("every long-message case is cut off, the caption included", (
    t,
  ) async {
    // Tall enough to build the whole chat at a phone's width.
    await open(t, const Size(390, 9000));
    cutOff(t);
    // Two replies show a small copy of a long original.
    final List<ReplyQuoteView> long = [
      for (final quote in t.widgetList<ReplyQuoteView>(
        find.byType(ReplyQuoteView),
      ))
        if ((quote.quote.body ?? "").length > 400) quote,
    ];
    check(long).length.equals(2);
    for (final RenderBox copy in t.renderObjectList<RenderBox>(
      find.byType(ReplyQuoteView),
    )) {
      check(copy.size.height).isLessThan(90);
    }

    // The caption opens and closes like any long message.
    final Finder caption = find.ancestor(
      of: find.textContaining("tram depot", findRichText: true),
      matching: find.byType(ExpandableBody),
    );
    check(caption).findsOne();
    final double short = t.getSize(caption).height;
    await t.tap(find.descendant(of: caption, matching: find.text("Show more")));
    await t.pumpAndSettle();
    check(t.getSize(caption).height).isGreaterThan(short);
    check(find.descendant(of: caption, matching: find.text("Show less")))
        .findsOne();
  });
}

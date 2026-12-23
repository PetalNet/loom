import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart" show LoomApp;
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_profile.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

// Going back passed through the same screens more than once (#391): a chat
// opened from a contact's page was stacked on the chat already open, and a
// contact's page on the one already open. Each step back leaves a screen for
// good.
void main() {
  final profile = find.byWidgetPredicate(
    (w) => w.runtimeType.toString() == "_Profile",
  );
  final chat = find.byType(Conversation);
  final inbox = find.byType(Inbox);

  Future<(MockLoom, Contact)> open(
    WidgetTester t, {
    bool inRoom = false,
  }) async {
    final session = MockLoom();
    final ines = session.book.contacts.firstWhere((p) => p.id == "ines");
    if (inRoom) {
      t.platformDispatcher.defaultRouteNameTestValue =
          "/room/${ines.routes.first.roomId}";
      addTearDown(t.platformDispatcher.clearDefaultRouteNameTestValue);
    }
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => session)],
        child: const LoomApp(),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    await t.pumpAndSettle();
    return (session, ines);
  }

  Future<void> back(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  }

  Future<void> tapHeader(WidgetTester t, Contact p) async {
    await t.tap(
      find.descendant(of: find.byType(AppBar), matching: find.text(p.name)),
    );
    await t.pumpAndSettle();
  }

  Future<void> tapChat(WidgetTester t) async {
    await t.tap(find.widgetWithText(FilledButton, "Chat").first);
    await t.pumpAndSettle();
  }

  testWidgets("a chat opened from its own contact page is the same chat", (
    t,
  ) async {
    final (_, ines) = await open(t, inRoom: true);
    check(chat).findsOne();
    await tapHeader(t, ines);
    check(profile).findsOne();
    await tapChat(t);
    check(profile).findsNothing();
    check(chat).findsOne();
    await back(t);
    check(chat).findsNothing();
    check(profile).findsNothing();
    check(inbox).findsOne();
  });

  testWidgets("contact, chat, contact again: back never repeats a screen", (
    t,
  ) async {
    // The 23 December review: start on a contact, open a network's chat.
    final (session, ines) = await open(t);
    openContactProfile(t.element(inbox), session, ines).ignore();
    await t.pumpAndSettle();
    check(profile).findsOne();
    await tapChat(t);
    check(chat).findsOne();
    check(profile).findsNothing();
    await tapHeader(t, ines);
    check(profile).findsOne();
    await back(t);
    check(profile).findsNothing();
    check(chat).findsOne();
    await back(t);
    check(chat).findsNothing();
    check(profile).findsNothing();
    check(inbox).findsOne();
  });

  testWidgets("a page that names its screen is only open once", (t) async {
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(
      MaterialApp(navigatorKey: nav, home: const Text("home")),
    );
    BuildContext top() => nav.currentState!.overlay!.context;
    const robin = Screen("profile", {"robin", "!a"});
    // The same person after a merge: a new id, the same room.
    const merged = Screen("profile", {"robin-and-sam", "!a"});
    for (final (label, screen) in [
      ("first", robin),
      ("chat", const Screen("chat", {"robin", "!a"})),
      ("second", merged),
    ]) {
      top().openPage<void>(Text(label), screen: screen).ignore();
      await t.pumpAndSettle();
    }
    check(find.text("second")).findsOne();
    await back(t);
    check(find.text("chat")).findsOne();
    await back(t);
    check(find.text("first", skipOffstage: false)).findsNothing();
    check(find.text("home")).findsOne();
  });
}

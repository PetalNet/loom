import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:go_router/go_router.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart" show LoomApp;
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/open_chat.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_profile.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

// Leaving a chat from its details page closes what was about that chat and
// nothing else (#244). The page opens from more places than the chat.
void main() {
  final Finder profile = find.byWidgetPredicate(
    (w) => w.runtimeType.toString() == "_Profile",
  );
  final Finder chat = find.byType(Conversation);
  final Finder inbox = find.byType(Inbox);

  Contact named(MockLoom s, String id) =>
      s.book.contacts.firstWhere((p) => p.id == id);

  Future<MockLoom> open(
    WidgetTester t,
    String id, {
    bool desktop = false,
  }) async {
    if (desktop) {
      t.view
        ..physicalSize = const Size(1280, 800)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
    }
    final session = MockLoom();
    t.platformDispatcher.defaultRouteNameTestValue =
        "/room/${named(session, id).routes.first.roomId}";
    addTearDown(t.platformDispatcher.clearDefaultRouteNameTestValue);
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => session)],
        child: const LoomApp(),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    await t.pumpAndSettle();
    check(chat).findsOne();
    return session;
  }

  String address(WidgetTester t) =>
      GoRouter.of(t.element(inbox.evaluate().isEmpty ? chat : inbox))
          .routerDelegate
          .currentConfiguration
          .uri
          .path;

  /// What the details page does once the server has let go of [room].
  Future<void> leave(
    WidgetTester t,
    MockLoom session,
    Contact p,
    String room,
  ) async {
    check(profile).findsOne();
    final Element page = t.element(profile);
    await session.leaveRoom(roomId: room);
    closeLeft(page, p, room);
    await t.pumpAndSettle();
  }

  testWidgets("leaving the chat on screen returns to the inbox", (t) async {
    final MockLoom session = await open(t, "theo");
    final Contact theo = named(session, "theo");
    openContactProfile(t.element(chat), session, theo).ignore();
    await t.pumpAndSettle();
    await leave(t, session, theo, theo.routes.single.roomId);
    check(profile).findsNothing();
    check(chat).findsNothing();
    check(inbox).findsOne();
    check(address(t)).equals("/");
  });

  testWidgets("a member's chat left from a group leaves the group open", (
    t,
  ) async {
    final MockLoom session = await open(t, "weekenders");
    final Contact theo = named(session, "theo");
    openContactProfile(t.element(chat), session, theo).ignore();
    await t.pumpAndSettle();
    await leave(t, session, theo, theo.routes.single.roomId);
    check(profile).findsNothing();
    check(chat).findsOne();
    check(t.widget<Conversation>(chat).person.name).equals("Weekend walks");
  });

  testWidgets("a member's chat opened over a group goes back to the group", (
    t,
  ) async {
    final MockLoom session = await open(t, "weekenders");
    final Contact theo = named(session, "theo");
    openChat(t.element(chat), session, theo);
    await t.pumpAndSettle();
    check(t.widget<Conversation>(chat).person.name).equals("Theo Ellis");
    openContactProfile(t.element(chat), session, theo).ignore();
    await t.pumpAndSettle();
    await leave(t, session, theo, theo.routes.single.roomId);
    check(profile).findsNothing();
    check(chat).findsOne();
    check(t.widget<Conversation>(chat).person.name).equals("Weekend walks");
  });

  testWidgets("beside another chat, only the page in the sidebar closes", (
    t,
  ) async {
    final MockLoom session = await open(t, "weekenders", desktop: true);
    final String before = address(t);
    final Contact theo = named(session, "theo");
    openContactProfile(t.element(inbox), session, theo).ignore();
    await t.pumpAndSettle();
    await leave(t, session, theo, theo.routes.single.roomId);
    check(profile).findsNothing();
    check(inbox).findsOne();
    check(t.widget<Conversation>(chat).person.name).equals("Weekend walks");
    check(address(t)).equals(before);
  });

  testWidgets("leaving one route keeps the chat with the person", (t) async {
    final MockLoom session = await open(t, "ines");
    final Contact ines = named(session, "ines");
    check(ines.routes.length).isGreaterThan(1);
    openContactProfile(t.element(chat), session, ines).ignore();
    await t.pumpAndSettle();
    await leave(t, session, ines, ines.routes.first.roomId);
    // Their page stays, over the chat on a route that is left.
    check(profile).findsOne();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    check(profile).findsNothing();
    check(chat).findsOne();
    check(t.widget<Conversation>(chat).initialRoom)
        .equals(ines.routes[1].roomId);
  });
}

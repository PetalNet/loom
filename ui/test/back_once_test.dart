import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:go_router/go_router.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart" show LoomApp;
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/open_chat.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_profile.dart";
import "package:loom_ui_shell/src/features/people/presentation/directory_page.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/presentation/settings_page.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

// Going back passed through the same screens more than once (#391): a chat
// opened from a contact's page was stacked on the chat already open, and a
// contact's page on the one already open. Each step back leaves a screen for
// good.
void main() {
  final Finder profile = find.byWidgetPredicate(
    (w) => w.runtimeType.toString() == "_Profile",
  );
  final Finder chat = find.byType(Conversation);
  final Finder inbox = find.byType(Inbox);

  Future<(MockLoom, Contact)> open(
    WidgetTester t, {
    bool inRoom = false,
    bool desktop = false,
  }) async {
    if (desktop) {
      t.view
        ..physicalSize = const Size(1280, 800)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
    }
    final session = MockLoom();
    final Contact ines = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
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
    final (_, Contact ines) = await open(t, inRoom: true);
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
    final (MockLoom session, Contact ines) = await open(t);
    openContactProfile(t.element(inbox), ines).ignore();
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

  String shown(WidgetTester t) => t.widget<Conversation>(chat).initialRoom!;
  String address(WidgetTester t) =>
      GoRouter.of(t.element(chat)).routerDelegate.currentConfiguration.uri.path;

  testWidgets("another network of the open chat leaves the contact page", (
    t,
  ) async {
    final (MockLoom session, Contact ines) = await open(t, inRoom: true);
    final String other = ines.routes.last.roomId;
    check(other).not((r) => r.equals(ines.routes.first.roomId));
    await tapHeader(t, ines);
    check(profile).findsOne();
    openChat(t.element(profile), ines, room: other);
    await t.pumpAndSettle();
    check(profile).findsNothing();
    check(chat).findsOne();
    check(shown(t)).equals(other);
    await back(t);
    check(chat).findsNothing();
    check(inbox).findsOne();
  });

  testWidgets("a wide window shows one chat however many are picked", (
    t,
  ) async {
    final (MockLoom session, Contact ines) = await open(
      t,
      inRoom: true,
      desktop: true,
    );
    check(inbox).findsOne();
    // The sidebar is the same one throughout, not a copy stacked on it.
    final Element sidebar = t.element(inbox);
    for (final id in ["milo", "theo", "iris"]) {
      final Contact p = session.book.contacts.firstWhere((p) => p.id == id);
      // Pinned, so its tile goes by the first name.
      final String tile = p.name.split(" ").first;
      await t.tap(find.descendant(of: inbox, matching: find.text(tile)));
      await t.pumpAndSettle();
      // One inbox, one chat, and the address is the chat on screen.
      check(inbox).findsOne();
      check(find.byType(Inbox, skipOffstage: false)).findsOne();
      check(find.byType(Conversation, skipOffstage: false)).findsOne();
      check(t.widget<Conversation>(chat).person.name).equals(p.name);
      check(address(t)).equals("/room/${p.routes.first.roomId}");
    }
    check(t.element(inbox)).identicalTo(sidebar);
    check(ines.id).equals("ines");
    await back(t);
    check(chat).findsNothing();
    check(inbox).findsOne();
  });

  testWidgets("a wide window: the first chat keeps the sidebar as it was", (
    t,
  ) async {
    await open(t, desktop: true);
    final Element sidebar = t.element(inbox);
    final Rect before = t.getRect(inbox);
    await t.dragFrom(Offset(before.right + 3, 400), const Offset(80, 0));
    await t.pumpAndSettle();
    final double width = t.getRect(inbox).width;
    check(width).isGreaterThan(before.width);
    await t.tap(find.descendant(of: inbox, matching: find.text("Milo")));
    await t.pumpAndSettle();
    check(chat).findsOne();
    check(t.element(inbox)).identicalTo(sidebar);
    check(t.getRect(inbox).width).equals(width);
    // And so does leaving the last one.
    await back(t);
    check(chat).findsNothing();
    check(t.element(inbox)).identicalTo(sidebar);
    check(t.getRect(inbox).width).equals(width);
  });

  testWidgets("a wide window: Settings goes back to the chat it opened from", (
    t,
  ) async {
    await open(t, inRoom: true, desktop: true);
    final String from = shown(t);
    final Element sidebar = t.element(inbox);
    await t.tap(find.byIcon(Symbols.search_rounded).hitTestable());
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Account and Settings"));
    await t.pumpAndSettle();
    check(find.byType(SettingsPage)).findsOne();
    // The list's own Back leaves Settings from however deep.
    await t.tap(find.text("Chats").hitTestable().last);
    await t.pumpAndSettle();
    await t.tap(find.text("Swipe actions"));
    await t.pumpAndSettle();
    await t.tap(find.byType(BackButton).hitTestable().first);
    await t.pumpAndSettle();
    check(find.byType(SettingsPage)).findsNothing();
    check(shown(t)).equals(from);
    check(address(t)).equals("/room/$from");
    check(t.element(inbox)).identicalTo(sidebar);
  });

  testWidgets("a wide window: Settings is one click from Chats and Channels", (
    t,
  ) async {
    await open(t, inRoom: true, desktop: true);
    final String from = shown(t);
    for (final tab in ["Chats", "Channels"]) {
      await t.tap(find.byTooltip(tab));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip("Account and Settings"));
      await t.pumpAndSettle();
      check(find.byType(SettingsPage)).findsOne();
      await back(t);
      check(find.byType(SettingsPage)).findsNothing();
      check(shown(t)).equals(from);
    }
  });

  testWidgets("a phone: Contacts leads to a person and their chat", (t) async {
    t.view
      ..physicalSize = const Size(384, 832)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await open(t);
    await t.tap(find.byTooltip("Search"));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Contacts"));
    await t.pumpAndSettle();
    await t.tap(
      find.descendant(
        of: find.byType(DirectoryPage),
        matching: find.text("Milo Reyes"),
      ),
    );
    await t.pumpAndSettle();
    check(profile).findsOne();
    await tapChat(t);
    // The chat is on top, with nothing of the way there over it.
    check(chat.hitTestable()).findsOne();
    check(t.widget<Conversation>(chat).person.name).equals("Milo Reyes");
    check(profile).findsNothing();
    check(find.byType(DirectoryPage)).findsNothing();
  });

  testWidgets("a wide window: Contacts leads to a person and their chat", (
    t,
  ) async {
    await open(t, desktop: true);
    final Element sidebar = t.element(inbox);
    await t.tap(find.byTooltip("Search"));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Contacts"));
    await t.pumpAndSettle();
    await t.tap(
      find.descendant(
        of: find.byType(DirectoryPage),
        matching: find.text("Milo Reyes"),
      ),
    );
    await t.pumpAndSettle();
    check(profile).findsOne();
    await tapChat(t);
    check(t.widget<Conversation>(chat).person.name).equals("Milo Reyes");
    check(t.element(find.byType(Inbox, skipOffstage: false)))
        .identicalTo(sidebar);
  });

  testWidgets("a wide window: Chat on the pane's contact page shows the chat", (
    t,
  ) async {
    final (_, Contact ines) = await open(t, inRoom: true, desktop: true);
    await tapHeader(t, ines);
    check(profile).findsOne();
    await tapChat(t);
    check(profile).findsNothing();
    check(chat).findsOne();
  });

  testWidgets("a wide window: another network leaves the pane's contact page", (
    t,
  ) async {
    final (MockLoom session, Contact ines) = await open(
      t,
      inRoom: true,
      desktop: true,
    );
    final String other = ines.routes.last.roomId;
    await tapHeader(t, ines);
    check(profile).findsOne();
    openChat(t.element(profile), ines, room: other);
    await t.pumpAndSettle();
    check(profile).findsNothing();
    check(shown(t)).equals(other);
    check(address(t)).equals("/room/$other");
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

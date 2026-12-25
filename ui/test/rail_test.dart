import "package:checks/checks.dart";
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:go_router/go_router.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart" show LoomApp;
import "package:loom_ui_shell/src/components/avatar.dart";
import "package:loom_ui_shell/src/components/photo.dart" show AccountButton;
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/people/presentation/directory_page.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:material_ui/material_ui.dart";

// A computer's window too narrow for the sidebar: a rail of faces beside the
// chat, and the inbox in a panel over it.
void main() {
  final Finder chat = find.byType(Conversation);
  final Finder panel = find.byType(Inbox);
  final Finder rail = find.byType(InboxRail);
  final desktop = TargetPlatformVariant.only(TargetPlatform.linux);

  Future<MockLoom> open(
    WidgetTester t, {
    Size size = const Size(683, 600),
  }) async {
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(
      () =>
          (FontLoader("Schibsted Grotesk")..addFont(
                rootBundle.load("assets/SchibstedGrotesk-Regular.ttf"),
              ))
              .load(),
    );
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final session = MockLoom();
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => session)],
        child: const LoomApp(),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    await t.pumpAndSettle();
    return session;
  }

  Finder face(String name) => find.descendant(
    of: rail,
    matching: find.byWidgetPredicate(
      (w) => w is Avatar && w.size == 36 && w.p.name == name,
    ),
  );
  String shown(WidgetTester t) => t.widget<Conversation>(chat).person.name;

  Future<void> tap(WidgetTester t, Finder at) async {
    await t.tap(at, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
  }

  Future<void> press(
    WidgetTester t,
    LogicalKeyboardKey key, {
    LogicalKeyboardKey? held,
  }) async {
    if (held != null) await t.sendKeyDownEvent(held);
    await t.sendKeyEvent(key);
    if (held != null) await t.sendKeyUpEvent(held);
    await t.pumpAndSettle();
  }

  bool typing(WidgetTester t) => t
      .widget<EditableText>(
        find.descendant(of: chat, matching: find.byType(EditableText)).last,
      )
      .focusNode
      .hasPrimaryFocus;

  testWidgets(
    "a face opens its chat beside the rail, and Esc never closes it",
    (t) async {
      await open(t);
      check(rail).findsOne();
      check(panel).findsNothing();
      await tap(t, face("Milo Reyes"));
      check(shown(t)).equals("Milo Reyes");
      check(typing(t)).isTrue();
      await tap(t, face("Lev Novak"));
      check(shown(t)).equals("Lev Novak");
      check(find.byType(Conversation, skipOffstage: false)).findsOne();
      await press(t, LogicalKeyboardKey.escape);
      check(shown(t)).equals("Lev Novak");
      check(rail).findsOne();
    },
    variant: desktop,
  );

  testWidgets("the panel finds a chat from the keyboard and closes behind it", (
    t,
  ) async {
    await open(t);
    await tap(t, face("Milo Reyes"));
    await press(
      t,
      LogicalKeyboardKey.keyK,
      held: LogicalKeyboardKey.controlLeft,
    );
    check(panel).findsOne();
    // The chat is still there under it.
    check(shown(t)).equals("Milo Reyes");
    await t.enterText(
      find.descendant(of: panel, matching: find.byType(EditableText)),
      "ruth",
    );
    await t.pumpAndSettle();
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    check(panel).findsNothing();
    check(shown(t)).equals("Ruth Finn");
    check(typing(t)).isTrue();
    // It is not one of the latest, so it takes a place on the rail.
    check(face("Ruth Finn").hitTestable()).findsOne();
  }, variant: desktop);

  testWidgets(
    "Esc or a click beside the panel closes it and returns to the chat",
    (t) async {
      await open(t);
      await tap(t, face("Milo Reyes"));
      for (final Future<void> Function() close in [
        () => press(t, LogicalKeyboardKey.escape),
        () async {
          await t.tapAt(const Offset(600, 300), kind: PointerDeviceKind.mouse);
          await t.pumpAndSettle();
        },
      ]) {
        await tap(t, find.byTooltip("Find a chat"));
        check(panel).findsOne();
        check(typing(t)).isFalse();
        await close();
        check(panel).findsNothing();
        check(shown(t)).equals("Milo Reyes");
        check(typing(t)).isTrue();
      }
      await tap(t, find.byTooltip("New chat"));
      check(find.byType(DirectoryPage)).findsOne();
      // The other button swaps what the panel holds.
      await tap(t, find.byTooltip("Find a chat"));
      check(find.byType(DirectoryPage)).findsNothing();
      check(panel).findsOne();
    },
    variant: desktop,
  );

  testWidgets("the rail has the one account button, its panel none", (t) async {
    await open(t);
    final Finder account = find.byType(AccountButton);
    check(account).findsOne();
    final Rect place = t.getRect(account);
    await tap(t, find.byTooltip("Find a chat"));
    check(panel).findsOne();
    check(account).findsOne();
    check(t.getRect(account)).equals(place);
    check(find.descendant(of: panel, matching: account)).findsNothing();
  }, variant: desktop);

  testWidgets("Contacts opens in the panel, and a chat from it closes it", (
    t,
  ) async {
    await open(t);
    final Finder contacts = find.byTooltip("Contacts");
    final Finder page = find.widgetWithText(AppBar, "Contacts");
    check(contacts).findsOne();
    check(t.getSize(contacts).shortestSide).isGreaterOrEqual(48);
    // Between New chat and the account.
    check(t.getCenter(contacts).dy)
      ..isGreaterThan(t.getCenter(find.byTooltip("New chat")).dy)
      ..isLessThan(t.getCenter(find.byType(AccountButton)).dy);
    await tap(t, contacts);
    check(page).findsOne();
    await tap(t, contacts);
    check(page).findsNothing();
    await tap(t, contacts);
    await tap(t, find.byTooltip("Find a chat"));
    check(page).findsNothing();
    // The panel's own search has no second one.
    check(panel).findsOne();
    check(contacts).findsOne();
    await tap(t, contacts);
    check(panel).findsNothing();
    await tap(
      t,
      find.descendant(
        of: find.byType(DirectoryPage),
        matching: find.text("Milo Reyes"),
      ),
    );
    await tap(t, find.widgetWithText(FilledButton, "Chat").first);
    check(shown(t)).equals("Milo Reyes");
    check(find.byType(DirectoryPage, skipOffstage: false)).findsNothing();
  }, variant: desktop);

  testWidgets("Contacts fits a short window, with Find open too", (t) async {
    await open(t, size: const Size(480, 320));
    await tap(t, find.byTooltip("Find a chat"));
    check(find.byTooltip("Contacts").hitTestable()).findsOne();
    await tap(t, find.byTooltip("Contacts"));
    check(find.widgetWithText(AppBar, "Contacts")).findsOne();
    check(t.takeException()).isNull();
  }, variant: desktop);

  testWidgets("Alt and an arrow step through the rail, pins first", (t) async {
    await open(t);
    Future<void> step(LogicalKeyboardKey arrow) =>
        press(t, arrow, held: LogicalKeyboardKey.altLeft);
    await tap(t, face("Iris Hall"));
    await step(LogicalKeyboardKey.arrowDown);
    check(shown(t)).equals("Lev Novak");
    await step(LogicalKeyboardKey.arrowUp);
    check(shown(t)).equals("Iris Hall");
  }, variant: desktop);

  testWidgets("a new message brings its face up, beside the open chat", (
    t,
  ) async {
    final MockLoom session = await open(t);
    await tap(t, face("Milo Reyes"));
    check(face("Nora James").hitTestable()).findsNothing();
    session.receive(
      "!nora-chat:example.org",
      "On my way.",
      session.day.add(const Duration(hours: 23)),
    );
    await t.pumpAndSettle();
    check(face("Nora James").hitTestable()).findsOne();
    check(t.getTopLeft(face("Nora James")).dy)
        .isLessThan(t.getTopLeft(face("Lev Novak")).dy);
    check(shown(t)).equals("Milo Reyes");
  }, variant: desktop);

  testWidgets("the rail gives way to the sidebar and keeps the chat", (
    t,
  ) async {
    await open(t);
    await tap(t, face("Milo Reyes"));
    final Element page = t.element(chat);
    await tap(t, find.byTooltip("Find a chat"));
    t.view.physicalSize = const Size(1280, 800);
    await t.pumpAndSettle();
    check(rail).findsNothing();
    check(panel).findsOne();
    check(t.element(chat)).identicalTo(page);
    // The panel that was open does not come back.
    t.view.physicalSize = const Size(683, 600);
    await t.pumpAndSettle();
    check(rail).findsOne();
    check(panel).findsNothing();
    check(t.element(chat)).identicalTo(page);
  }, variant: desktop);

  testWidgets("Settings returns to the chat it was opened from", (t) async {
    await open(t);
    await tap(t, face("Milo Reyes"));
    await tap(t, find.byTooltip("Account and Settings"));
    check(rail).findsNothing();
    await press(t, LogicalKeyboardKey.escape);
    check(rail).findsOne();
    check(shown(t)).equals("Milo Reyes");
    check(
      GoRouter.of(t.element(rail)).routerDelegate.currentConfiguration.uri
          .toString(),
    ).startsWith("/room/");
  }, variant: desktop);

  testWidgets("a short window keeps a place for the latest chat", (t) async {
    await open(t, size: const Size(480, 420));
    check(face("Lev Novak").hitTestable()).findsNothing();
    await t.scrollUntilVisible(
      face("Lev Novak"),
      50,
      scrollable: find.descendant(of: rail, matching: find.byType(Scrollable)),
    );
    await tap(t, face("Lev Novak"));
    check(shown(t)).equals("Lev Novak");
  }, variant: desktop);

  testWidgets("a phone as narrow has no rail", (t) async {
    await open(t);
    check(rail).findsNothing();
    check(panel).findsOne();
  });
}

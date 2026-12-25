import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart" show LoomApp;
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/hover_actions.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/people/presentation/directory_page.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

// Getting around a desktop window without the mouse.
void main() {
  final Finder chat = find.byType(Conversation);
  final Finder inbox = find.byType(Inbox);
  final desktop = TargetPlatformVariant.only(TargetPlatform.linux);

  Future<void> open(WidgetTester t, {required double width}) async {
    t.view
      ..physicalSize = Size(width, 800)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    // The attach panel overflows in the wider test font.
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
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => MockLoom())],
        child: const LoomApp(),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    await t.pumpAndSettle();
  }

  Future<void> press(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyEvent(key);
    await t.pumpAndSettle();
  }

  Future<void> pick(WidgetTester t, String name) async {
    await t.tap(find.descendant(of: inbox, matching: find.text(name)));
    await t.pumpAndSettle();
  }

  bool typing(WidgetTester t) => t
      .widget<TextField>(find.widgetWithText(TextField, "Message"))
      .focusNode!
      .hasPrimaryFocus;

  testWidgets("one pane: a chat opens ready to type in, and Esc leaves it", (
    t,
  ) async {
    await open(t, width: 700);
    await pick(t, "Milo");
    check(typing(t)).isTrue();
    // What is open over the composer closes first.
    await t.tap(find.byTooltip("Attachments"));
    await t.pumpAndSettle();
    check(find.text("Browse")).findsOne();
    await press(t, LogicalKeyboardKey.escape);
    check(find.text("Browse")).findsNothing();
    check(typing(t)).isTrue();
    check(chat).findsOne();
    // Then the page over the chat, then the chat.
    await t.tap(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text("Milo Reyes"),
      ),
    );
    await t.pumpAndSettle();
    check(chat).findsNothing();
    await press(t, LogicalKeyboardKey.escape);
    check(chat).findsOne();
    await press(t, LogicalKeyboardKey.escape);
    check(chat).findsNothing();
    check(inbox).findsOne();
  }, variant: desktop);

  testWidgets("two panes: Esc lets go of ticked chats, never of the chat", (
    t,
  ) async {
    await open(t, width: 1280);
    await pick(t, "Milo");
    await t.tap(
      find
          .byWidgetPredicate((w) => w.key.toString().startsWith("[<'pick "))
          .first,
    );
    await t.pumpAndSettle();
    check(find.byKey(const ValueKey("selection bar"))).findsOne();
    await press(t, LogicalKeyboardKey.escape);
    check(find.byKey(const ValueKey("selection bar"))).findsNothing();
    await press(t, LogicalKeyboardKey.escape);
    check(chat).findsOne();
  }, variant: desktop);

  testWidgets("search: the arrows walk the results and Enter opens one", (
    t,
  ) async {
    await open(t, width: 1280);
    await t.tap(find.byIcon(Symbols.search_rounded).hitTestable());
    await t.pumpAndSettle();
    await t.enterText(
      find.widgetWithText(TextField, "Search conversations"),
      "o",
    );
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.arrowDown);
    await press(t, LogicalKeyboardKey.arrowDown);
    await press(t, LogicalKeyboardKey.enter);
    // The second row's chat, in the order they are listed.
    final List<double> tops = [
      for (final e in find.byKey(const ValueKey("row fill")).evaluate())
        t.getTopLeft(find.byWidget(e.widget)).dy,
    ]..sort();
    final Finder selected = find.byWidgetPredicate(
      (w) =>
          w.key == const ValueKey("row fill") &&
          w is ColoredBox &&
          w.color != Colors.transparent,
    );
    check(t.getTopLeft(selected).dy).equals(tops[1]);
    check(typing(t)).isTrue();
  }, variant: desktop);

  testWidgets("New chat is ready for a name", (t) async {
    await open(t, width: 1280);
    await t.tap(find.byTooltip("New chat"));
    await t.pumpAndSettle();
    final Finder field = find.descendant(
      of: find.byType(DirectoryPage),
      matching: find.byType(EditableText),
    );
    check(t.widget<EditableText>(field).focusNode.hasPrimaryFocus).isTrue();
    await press(t, LogicalKeyboardKey.escape);
    check(find.byType(DirectoryPage)).findsNothing();
  }, variant: desktop);

  testWidgets("a message's buttons show while one has the focus", (t) async {
    await open(t, width: 1280);
    await pick(t, "Milo");
    final Finder more = find.descendant(
      of: find.byType(HoverActions).last,
      matching: find.byIcon(Symbols.more_vert_rounded),
    );
    check(more.hitTestable()).findsNothing();
    Focus.of(t.element(more)).requestFocus();
    await t.pumpAndSettle();
    check(more.hitTestable()).findsOne();
  }, variant: desktop);

  testWidgets("a phone opens a chat without its keyboard", (t) async {
    await open(t, width: 400);
    await pick(t, "Milo");
    check(typing(t)).isFalse();
  });
}

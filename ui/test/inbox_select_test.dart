import "dart:ui" show CheckedState, PointerDeviceKind;

import "package:checks/checks.dart";
import "package:flutter/gestures.dart" show kSecondaryMouseButton;
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/tick.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:material_ui/material_ui.dart";

void main() {
  Future<void> open(WidgetTester t, {bool search = false}) async {
    t.view.physicalSize = const Size(420, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final session = MockLoom();
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(home: Inbox(search: search)),
      ),
    );
    await t.pumpAndSettle();
  }

  // The sample account's unpinned chats include these two.
  final Finder remy = find.byKey(const ValueKey("pick remy"));
  final Finder ash = find.byKey(const ValueKey("pick ash"));
  final Finder bar = find.byKey(const ValueKey("selection bar"));
  double opacityOver(WidgetTester t, Finder of) => t
      .widget<AnimatedOpacity>(
        find.ancestor(of: of, matching: find.byType(AnimatedOpacity)).first,
      )
      .opacity;
  bool ticked(WidgetTester t, Finder photo) =>
      t.getSemantics(photo).flagsCollection.isChecked == CheckedState.isTrue;

  testWidgets("a tap on a chat's photo ticks it and does not open it", (
    t,
  ) async {
    await open(t);
    check(bar).findsNothing();
    await t.ensureVisible(remy);
    await t.pumpAndSettle();
    await t.tap(remy);
    await t.pumpAndSettle();
    check(find.byType(Conversation)).findsNothing();
    check(ticked(t, remy)).isTrue();
    check(bar).findsOne();
    check(find.text("1 selected")).findsOne();
    // The toolbar it replaced is out of reach while chats are ticked.
    check(find.byTooltip("New chat").hitTestable()).findsNothing();

    await t.tap(ash);
    await t.pumpAndSettle();
    check(find.text("2 selected")).findsOne();

    // A second tap unticks; the last one puts the toolbar back.
    await t.tap(ash);
    await t.tap(remy);
    await t.pumpAndSettle();
    check(ticked(t, remy)).isFalse();
    check(bar).findsNothing();
    check(find.byTooltip("New chat").hitTestable()).findsOne();
  });

  testWidgets("filled rows beside each other stay two shapes", (t) async {
    await open(t);
    await t.ensureVisible(remy);
    await t.pumpAndSettle();
    await t.tap(remy);
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.tap(ash);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pumpAndSettle();
    Rect fill(String id) => t.getRect(
      find.descendant(
        of: find.byKey(ValueKey(id)),
        matching: find.byKey(const ValueKey("row fill")),
      ),
    );
    // Remy, Nora and Ash are listed one under another.
    check(fill("nora").top - fill("remy").bottom).equals(2);
    check(fill("ash").top - fill("nora").bottom).equals(2);
  });

  testWidgets("Shift and a click tick every chat in between", (t) async {
    await open(t);
    await t.ensureVisible(remy);
    await t.pumpAndSettle();
    await t.tap(remy);
    await t.pump();
    // Nora is listed between Remy and Ash.
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.tap(ash);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pumpAndSettle();
    final List<String> between = [
      for (final Element e in find.byType(Text).evaluate())
        if ((e.widget as Text).data case final String s?
            when s.endsWith(" selected"))
          s,
    ];
    check(between).deepEquals(["3 selected"]);
  });

  testWidgets("a mouse finds Read and Archive on a row unassigned", (t) async {
    await open(t);
    await t.ensureVisible(remy);
    await t.pumpAndSettle();
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.text("Remy Diaz")));
    await t.pumpAndSettle();
    check(find.byTooltip("Read / Unread")).findsOne();
    check(find.byTooltip("Archive")).findsOne();
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets("the rest of the row still opens the chat", (t) async {
    await open(t);
    await t.ensureVisible(remy);
    await t.pumpAndSettle();
    await t.tap(find.text("Remy Diaz"));
    await t.pumpAndSettle();
    check(find.byType(Conversation)).findsOne();
  });

  testWidgets("the bar's action applies to every ticked chat", (t) async {
    await open(t);
    await t.ensureVisible(remy);
    await t.pumpAndSettle();
    await t.tap(remy);
    await t.tap(ash);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Archive"));
    await t.pumpAndSettle();
    check(remy).findsNothing();
    check(ash).findsNothing();
    check(bar).findsNothing();
  });

  testWidgets("back lets go of the ticked chats before it leaves", (t) async {
    await open(t);
    await t.ensureVisible(remy);
    await t.pumpAndSettle();
    await t.tap(remy);
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    check(ticked(t, remy)).isFalse();
    check(bar).findsNothing();
  });

  testWidgets("a mouse over the photo turns it into a checkbox", (t) async {
    await open(t);
    await t.ensureVisible(remy);
    await t.pumpAndSettle();
    final Finder box = find.descendant(
      of: remy,
      matching: find.byKey(Tick.emptyRing),
    );
    check(opacityOver(t, box)).equals(0);
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(remy));
    await t.pumpAndSettle();
    check(opacityOver(t, box)).equals(1);

    // A click there selects; it opens neither the chat nor its info.
    await mouse.down(t.getCenter(remy));
    await mouse.up();
    await t.pumpAndSettle();
    check(find.byType(Conversation)).findsNothing();
    check(ticked(t, remy)).isTrue();
    check(opacityOver(t, box)).equals(0);

    // The hold menu is still the row's, from the photo too.
    await t.tap(remy, buttons: kSecondaryMouseButton);
    await t.pumpAndSettle();
    check(find.text("Ghost Mode")).findsOne();
  });

  testWidgets("a search that hides a ticked chat lets go of its tick", (
    t,
  ) async {
    await open(t, search: true);
    final Finder field = find.byType(TextField);
    await t.enterText(field, "Remy");
    await t.pumpAndSettle();
    await t.tap(remy);
    await t.pumpAndSettle();
    check(find.text("1 selected")).findsOne();

    await t.enterText(field, "Ash");
    await t.pumpAndSettle();
    check(remy).findsNothing();
    // Nothing ticked is on screen, so there is nothing for the bar to act on.
    check(bar).findsNothing();
    await t.tap(ash);
    await t.pumpAndSettle();
    check(find.text("1 selected")).findsOne();
    check(find.text("2 selected")).findsNothing();

    // The hidden chat was let go, not kept for later.
    await t.tap(find.byTooltip("Clear selection"));
    await t.enterText(field, "Remy");
    await t.pumpAndSettle();
    check(ticked(t, remy)).isFalse();
    check(bar).findsNothing();
  });

  testWidgets("the bar has no read action for a Ghost Mode chat", (t) async {
    await open(t);
    await t.ensureVisible(remy);
    await t.pumpAndSettle();
    final Finder read = find.byWidgetPredicate(
      (w) =>
          w is IconButton &&
          (w.tooltip == "Mark as read" || w.tooltip == "Mark as unread"),
    );
    await t.tap(remy);
    await t.pumpAndSettle();
    check(read).findsOne();

    // Ghost the ticked chat from its own menu: it now stays unread, so the
    // bar drops the action instead of offering one that does nothing.
    await t.tap(remy, buttons: kSecondaryMouseButton);
    await t.pumpAndSettle();
    await t.tap(find.text("Ghost Mode"));
    await t.pumpAndSettle();
    check(find.text("1 selected")).findsOne();
    check(read).findsNothing();
    check(find.byTooltip("Mute")).findsOne();

    // Beside a chat that can change, it is back and leaves the ghost alone.
    await t.tap(ash);
    await t.pumpAndSettle();
    check(find.text("2 selected")).findsOne();
    check(read).findsOne();
  });
}

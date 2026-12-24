import "package:checks/checks.dart";
import "package:flutter/widgets.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/app/shell.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";

void main() {
  // #287: a finger on one chat row, such as the start of every scroll,
  // rebuilt the whole inbox. (Opening the chat may: it marks the row read.)
  testWidgets("pressing a chat row rebuilds that row, not the inbox", (
    t,
  ) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(MockLoom())],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    final int elements = t.allElements.length;

    var rebuilt = 0;
    var inbox = 0;
    debugOnRebuildDirtyWidget = (e, _) {
      rebuilt++;
      if ("${e.widget.runtimeType}" == "_InboxPage") inbox++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    final TestGesture press = await t.startGesture(
      t.getCenter(find.text("Here’s the track I meant.", findRichText: true)),
    );
    await t.pump();
    final onPress = rebuilt;
    await press.cancel();
    await t.pumpAndSettle();
    debugOnRebuildDirtyWidget = null;

    // Printed for the PR: elements in the tree, and rebuilt on press and in
    // total until the cancelled press settles.
    debugPrint(
      "inbox rebuild: $elements elements; press rebuilt $onPress, "
      "press and cancel $rebuilt, Inbox $inbox times",
    );
    check(inbox).equals(0);
  });

  // Performance audit: the inbox and shell watched Control whole, so any
  // preference saved from a chat or settings page rebuilt the window.
  testWidgets(
    "an unrelated preference write rebuilds neither inbox nor shell",
    (t) async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [...previewOverrides(MockLoom())],
          child: const LoomApp(),
        ),
      );
      await t.pumpAndSettle();
      final ProviderContainer container = ProviderScope.containerOf(
        t.element(find.byType(Inbox)),
      );
      final LoomSession session = container.read(accountProvider).requireValue!;
      final Control control = container.read(controlProvider(session));

      var inbox = 0;
      var pins = 0;
      var shell = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        if ("${e.widget.runtimeType}" == "_InboxPage") inbox++;
        if ("${e.widget.runtimeType}" == "_PinGrid") pins++;
        if (e.widget is Shell) shell++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      await control.set("typing", false);
      await t.pumpAndSettle();
      check(inbox).equals(0);
      check(shell).equals(0);

      // A preference the pins draw redraws them, and still not the inbox.
      await control.set("pins.expanded", true);
      await t.pumpAndSettle();
      debugOnRebuildDirtyWidget = null;
      check(pins).equals(1);
      check(inbox).equals(0);
    },
  );
}

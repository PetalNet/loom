import "dart:ui";

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/swipe_row.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/view_switcher.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

void main() {
  testWidgets("the Archive swipe takes an archived chat back out", (t) async {
    final session = MockLoom();
    final container = ProviderContainer(
      overrides: [...previewOverrides(session)],
    );
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Inbox()),
      ),
    );
    await t.pumpAndSettle();
    await container.read(controlProvider(session)).set("swipe.left", "archive");
    // Archive is a view of Chats (#242).
    await t.tap(find.byType(InboxViewSwitcher));
    await t.pumpAndSettle();
    await t.tap(find.text("Archive"));
    await t.pumpAndSettle();
    // The sample account has one archived chat.
    final Finder row = find.byKey(const ValueKey("alex"));
    check(row).findsOne();
    check(
      t
          .widget<SwipeRow>(
            find.descendant(of: row, matching: find.byType(SwipeRow)),
          )
          .archived,
    ).isTrue();

    // A mouse gets the same action as a button.
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(row));
    await t.pumpAndSettle();
    check(find.byTooltip("Unarchive")).findsOne();
    check(find.byIcon(Symbols.unarchive_rounded)).findsOne();
    check(find.byTooltip("Archive")).findsNothing();
    await mouse.removePointer();
    await t.pumpAndSettle();

    // Part way, the action shows as Unarchive.
    final TestGesture drag = await t.startGesture(t.getCenter(row));
    await drag.moveBy(const Offset(-30, 0));
    await drag.moveBy(const Offset(-30, 0));
    await t.pump();
    check(find.byTooltip("Unarchive")).findsOne();
    check(find.byIcon(Symbols.unarchive_rounded)).findsOne();
    await drag.moveBy(const Offset(-60, 0));
    await drag.up();
    await t.pumpAndSettle();

    check(row).findsNothing();
    check(find.text("Nothing archived")).findsOne();
  });
}

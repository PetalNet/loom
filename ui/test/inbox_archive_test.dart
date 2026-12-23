import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/swipe_row.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:material_ui/material_ui.dart";

void main() {
  testWidgets("the inbox's Archived row opens the archived chats", (t) async {
    final session = MockLoom();
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(home: Inbox(session: session)),
      ),
    );
    await t.pumpAndSettle();
    // The sample account has one archived chat, kept out of the inbox.
    const archived = ValueKey("alex");
    check(find.byKey(archived)).findsNothing();
    await t.tap(find.widgetWithText(ListTile, "Archived"));
    await t.pumpAndSettle();
    check(find.byKey(archived)).findsOne();
    check(find.byType(SwipeRow)).findsOne();
    check(
      t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, "Archive")).selected,
    ).isTrue();
    // The list comes first: no keyboard until the field is tapped.
    check(t.testTextInput.isVisible).isFalse();

    // Without archived chats there is no row.
    final room = session.book.contacts
        .firstWhere((p) => p.id == "alex")
        .routes
        .first
        .roomId;
    await session.setArchived(roomId: room, on: false);
    await t.tap(find.byTooltip("Back"));
    await t.pumpAndSettle();
    check(find.widgetWithText(ListTile, "Archived")).findsNothing();
  });
}

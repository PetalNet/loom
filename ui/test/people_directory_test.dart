import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/photo.dart" show AccountButton;
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/people/presentation/directory_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

void main() {
  testWidgets("directory alphabetizes mixed case and ignores search padding", (
    t,
  ) async {
    final session = MockLoom();
    session.book.contacts
      ..clear()
      ..addAll([
        for (final name in ["Zoe", "alex"])
          Contact(
            id: name,
            name: name,
            routes: [
              Endpoint(roomId: name, network: Network.matrix, handle: "@$name"),
            ],
            kind: Kind.chats,
          ),
      ]);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: DirectoryPage(title: "People", onOpen: (_, {room}) {}),
        ),
      ),
    );
    await t.pumpAndSettle();
    final Finder alex = find.text("alex");
    final Finder zoe = find.text("Zoe");
    check(t.getTopLeft(alex).dy).isLessThan(t.getTopLeft(zoe).dy);
    await t.enterText(find.byType(TextField), "   @ALEX  ");
    await t.pump();
    check(alex).findsOne();
    check(zoe).findsNothing();
    await t.enterText(find.byType(TextField), "    ");
    await t.pump();
    check(alex).findsOne();
    check(zoe).findsOne();
  });

  // Settings has one way in, the account button at the top of the inbox (#54).
  testWidgets("New chat and Contacts carry no Settings button", (t) async {
    for (final title in ["New chat", "Contacts"]) {
      await t.pumpWidget(
        ProviderScope(
          key: ValueKey(title),
          overrides: previewOverrides(MockLoom()),
          child: MaterialApp(home: DirectoryPage(title: title)),
        ),
      );
      await t.pumpAndSettle();
      check(find.widgetWithText(AppBar, title)).findsOne();
      check(find.byTooltip("Settings")).findsNothing();
      check(find.byTooltip("Account and Settings")).findsNothing();
      // Nor a second way to Contacts (#464).
      check(find.byTooltip("Contacts")).findsNothing();
    }
  });

  // Contacts have a way in of their own (#464).
  for (final width in [320.0, 384.0]) {
    testWidgets("Search has Contacts beside your picture at $width dp", (
      t,
    ) async {
      t.view
        ..physicalSize = Size(width, 832)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          overrides: previewOverrides(MockLoom()),
          child: const MaterialApp(home: Inbox()),
        ),
      );
      await t.pumpAndSettle();
      final Finder contacts = find.byTooltip("Contacts");
      check(contacts).findsNothing();
      await t.tap(find.byTooltip("Search"));
      await t.pumpAndSettle();
      check(contacts).findsOne();
      final Rect button = t.getRect(contacts);
      check(button.width).isGreaterOrEqual(48);
      check(button.height).isGreaterOrEqual(48);
      check(button.right)
          .isLessOrEqual(t.getRect(find.byType(AccountButton)).left);
      // The field still has room to type a name in, on one line.
      final Rect field = t.getRect(find.byType(TextField));
      check(field.width).isGreaterOrEqual(140);
      check(field.height).isLessOrEqual(48);
      check(field.right).isLessOrEqual(button.left);
      check(t.takeException()).isNull();

      await t.tap(contacts);
      await t.pumpAndSettle();
      check(find.widgetWithText(AppBar, "Contacts")).findsOne();
      check(find.text("New group")).findsNothing();
      final Finder page = find.byType(DirectoryPage);
      await t.enterText(
        find.descendant(of: page, matching: find.byType(TextField)),
        "milo",
      );
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: page, matching: find.text("Milo Reyes")));
      await t.pumpAndSettle();
      // Their profile, which has the way to their chat.
      check(find.widgetWithText(FilledButton, "Chat")).findsAtLeast(1);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      check(page).findsOne();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      check(page).findsNothing();
      // Search, as it was left.
      check(contacts).findsOne();
    });
  }
}

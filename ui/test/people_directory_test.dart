import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/people/application/people.dart";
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
    final IList<Contact> contacts = [
      for (final name in ["Zoe", "alex"])
        Contact(
          id: name,
          name: name,
          routes: [
            Endpoint(roomId: name, network: Network.matrix, handle: "@$name"),
          ],
          kind: Kind.chats,
        ),
    ].lock;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          contactsProvider(session).overrideWithValue(contacts),
        ],
        child: MaterialApp(
          home: DirectoryPage(
            title: "People",
            session: session,
            onOpen: (_, {room}) {},
          ),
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

  // Settings has one way in, the account button beside search (#54).
  testWidgets("New chat and Contacts carry no Settings button", (t) async {
    final session = MockLoom();
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(
          home: DirectoryPage(
            title: "New chat",
            session: session,
            onOpen: (_, {room}) {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    check(find.byTooltip("Settings")).findsNothing();
    if (find.byTooltip("Contacts").evaluate().isNotEmpty) {
      await t.tap(find.byTooltip("Contacts"));
      await t.pumpAndSettle();
      check(find.text("Contacts")).findsAny();
      check(find.byTooltip("Settings")).findsNothing();
    }
  });
}

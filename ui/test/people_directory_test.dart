import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/mock.dart";
import "package:loom_ui_shell/preview.dart";
import "package:loom_ui_shell/providers.dart";
import "package:loom_ui_shell/src/features/people/presentation/directory_page.dart";
import "package:loom_ui_shell/style.dart";

void main() {
  testWidgets("directory alphabetizes mixed case and ignores search padding", (
    t,
  ) async {
    final session = MockLoom();
    final contacts = [
      for (final name in ["Zoe", "alex"])
        (
          id: name,
          name: name,
          routes: [(roomId: name, network: Network.matrix, handle: "@$name")],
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
            onOpen: (_) {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final alex = find.text("alex");
    final zoe = find.text("Zoe");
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
}

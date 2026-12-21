import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/inbox.dart";
import "package:loom_ui_shell/mock.dart";
import "package:loom_ui_shell/preview.dart";
import "package:loom_ui_shell/style.dart";

void main() {
  testWidgets("inbox search ignores padding without rewriting the field", (
    t,
  ) async {
    final session = MockLoom();
    final person = session.book.contacts.firstWhere((p) => p.id == "ines");
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(home: Inbox(session: session, search: true)),
      ),
    );
    await t.pumpAndSettle();
    final field = find.byType(TextField);
    final padded = "    ${person.name}     ";
    await t.enterText(field, padded);
    await t.pumpAndSettle();
    check(find.byKey(ValueKey(person.id))).findsOne();
    check(find.text(padded)).findsOne();
    await t.enterText(field, "       ");
    await t.pumpAndSettle();
    check(find.text("No matches")).findsNothing();
    await t.enterText(field, "unknownzzzz");
    await t.pumpAndSettle();
    check(find.text("No matches")).findsOne();
  });
}

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

void main() {
  testWidgets("inbox search ignores padding without rewriting the field", (
    t,
  ) async {
    final session = MockLoom();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(home: Inbox(session: session, search: true)),
      ),
    );
    await t.pumpAndSettle();
    final Finder field = find.byType(TextField);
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

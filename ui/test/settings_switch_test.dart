import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/settings_rows.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/features/settings/presentation/settings_page.dart";
import "package:material_ui/material_ui.dart";

void main() {
  // SettingsRow.value is a bool?, so value() was inferred as value<bool?>
  // and an unset preference came back null instead of its default: no switch,
  // and tapping the row did nothing.
  for (final (page, title, key, initial) in [
    ("chats", "Combine networks", "combined", true),
    // #241: room changes in a chat are off until asked for.
    ("chats", "Show room events", "roomChanges", false),
    ("privacy", "Private Matrix receipts", "privateReceipts", false),
  ]) {
    testWidgets("$title has a working switch before it is ever changed", (
      t,
    ) async {
      final session = MockLoom();
      final container = ProviderContainer.test(
        overrides: previewOverrides(session),
      );
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: SettingsPage(initialPage: page)),
        ),
      );
      await t.pumpAndSettle();
      final Finder row = find.widgetWithText(SettingsRow, title);
      final Finder toggle = find.descendant(
        of: row,
        matching: find.byType(Switch),
      );
      await t.scrollUntilVisible(
        row,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      check(toggle).findsOne();
      check(t.widget<Switch>(toggle).value).equals(initial);
      await Scrollable.ensureVisible(t.element(toggle), alignment: .5);
      await t.pumpAndSettle();
      await t.tap(toggle);
      await t.pumpAndSettle();
      check(t.widget<Switch>(toggle).value).equals(!initial);
      check(container.read(controlProvider(session)).value(key, initial))
          .equals(!initial);
      if (key == "roomChanges") {
        final Finder only = find.text("Matrix chats only");
        await t.ensureVisible(only);
        await t.tap(only);
        await t.pumpAndSettle();
        check(
          container
              .read(controlProvider(session))
              .value("roomChangesMatrixOnly", false),
        ).isTrue();
        await Scrollable.ensureVisible(t.element(toggle), alignment: .5);
        await t.pumpAndSettle();
        await t.tap(toggle);
        await t.pumpAndSettle();
        check(only.hitTestable()).findsNothing();
      }
    });
  }
}

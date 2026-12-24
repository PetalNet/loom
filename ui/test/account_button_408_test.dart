import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/photo.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/settings/presentation/settings_page.dart";
import "package:material_ui/material_ui.dart";

void main() {
  testWidgets("The profile picture beside search has a ring and opens "
      "Settings", (t) async {
    final session = MockLoom();
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(home: Inbox(session: session, search: true)),
      ),
    );
    await t.pumpAndSettle();

    final Finder button = find.byType(AccountButton);
    check(button.evaluate()).length.equals(1);
    check(find.byTooltip("Account and Settings").evaluate()).length.equals(1);

    // A full circle in the theme's primary colour, clear of the photo.
    final Finder ring = find
        .descendant(of: button, matching: find.byType(Container))
        .first;
    final box = t.widget<Container>(ring).decoration! as BoxDecoration;
    final ThemeData theme = Theme.of(t.element(button));
    check(box.shape).equals(BoxShape.circle);
    check((box.border! as Border).top.color).equals(theme.colorScheme.primary);
    check((box.border! as Border).top.width).equals(2);
    final Rect outer = t.getRect(ring);
    final Rect photo = t.getRect(
      find.descendant(of: button, matching: find.byType(AccountPhoto)),
    );
    check(outer.size).equals(const Size.square(AccountButton.extent));
    check(photo.center).equals(outer.center);
    check(outer.width - photo.width).equals(8);
    // The tap target stays a full 48 dp.
    check(t.getSize(find.byType(IconButton).last).height).isGreaterOrEqual(48);

    await t.tap(button);
    await t.pumpAndSettle();
    check(find.byType(SettingsPage).evaluate()).isNotEmpty();
    // Inside Settings the photo is not a button, so it has no ring.
    check(
      find
          .descendant(
            of: find.byType(SettingsPage),
            matching: find.byType(AccountButton),
          )
          .evaluate(),
    ).isEmpty();
  });
}

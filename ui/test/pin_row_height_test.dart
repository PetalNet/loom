import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/shell.dart" show Shell;
import "package:loom_ui_shell/src/features/inbox/presentation/pin_drag.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets(
      "a row of pins is shorter once all are read, at ${scale}x text",
      (t) async {
        SharedPreferences.setMockInitialValues({});
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(1220, 850);
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.view.reset);
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        await t.pumpWidget(
          ProviderScope(
            overrides: previewOverrides(MockLoom()),
            child: const MaterialApp(home: Shell()),
          ),
        );
        await t.pumpAndSettle();
        Finder pin(String name) =>
            find.ancestor(of: find.text(name), matching: find.byType(PinDrag));
        double height(String name) => t.getSize(pin(name)).height;
        final double full = height("Theo");

        // Inés, Milo and Theo share a row, and Theo is already read.
        await t.tap(pin("Inés"));
        await t.pumpAndSettle();
        check(height("Theo")).equals(full);
        await t.tap(pin("Milo"));
        await t.pumpAndSettle();
        check(height("Theo")).isLessThan(full);
        check(height("Inés")).equals(height("Theo"));
        // June, in the next row, is still unread.
        check(height("June")).equals(full);
        check(t.takeException()).isNull();
      },
    );
  }
}

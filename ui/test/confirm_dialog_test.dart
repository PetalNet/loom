import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/components/confirm_dialog.dart";
import "package:material_ui/material_ui.dart";

void main() {
  for (final (String name, Size size, double scale) in [
    ("a phone on its side with large text", const Size(740, 340), 2),
    (
      "a small phone on its side with the largest text",
      const Size(568, 300),
      3.1,
    ),
    ("a small phone with the largest text", const Size(320, 568), 3.1),
  ]) {
    testWidgets("both buttons can be reached on $name", (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      bool? said;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () async => said = await c.confirm(
                title: "Sign out of Loom?",
                action: "Sign out",
                icon: Icons.logout,
                subject: const Text(
                  "@wren:example.org\nKey backup isn’t on for this device · "
                  "Recovery isn’t set up",
                ),
                note:
                    "You will be signed out of everything in Loom on this "
                    "device.\nText drafts not synced yet: 2\nMedia drafts: 3",
              ),
              child: const Text("Ask"),
            ),
          ),
        ),
      );
      for (final (String button, bool answer) in [
        ("Cancel", false),
        ("Sign out", true),
      ]) {
        await t.tap(find.text("Ask"));
        await t.pumpAndSettle();
        check(t.takeException()).isNull();
        final Rect at = t.getRect(find.text(button));
        check((Offset.zero & size).expandToInclude(at))
            .equals(Offset.zero & size);
        // What it is about can be read to its end.
        await t.scrollUntilVisible(
          find.textContaining("Media drafts: 3"),
          80,
          scrollable: find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(Scrollable),
          ),
        );
        await t.tap(find.text(button));
        await t.pumpAndSettle();
        check(said).equals(answer);
      }
    });
  }
}

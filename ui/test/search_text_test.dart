import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/components/search_text.dart";
import "package:material_ui/material_ui.dart";

void main() {
  for (final emoji in ["😀", "👩‍🚀"]) {
    testWidgets("a search preview never starts inside $emoji", (t) async {
      // Every place the cut can fall, from before the emoji to after it.
      for (int after = 16 - emoji.length; after <= 16; after++) {
        final rest = "${"b" * after}needle";
        final String preview = searchSnippet(
          "${"a" * 30}$emoji$rest",
          "needle",
        );
        check(preview).equals(after == 16 ? "…$rest" : "…$emoji$rest");
        await t.pumpWidget(
          MaterialApp(
            home: Text.rich(
              searchHits(preview, "needle", const TextStyle(), Colors.red),
            ),
          ),
        );
      }
    });
  }
}

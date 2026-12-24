import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/composer/presentation/emoji_panel.dart";
import "package:material_ui/material_ui.dart";

void main() {
  testWidgets("all emoji categories fit at 320 logical pixels", (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(width: 320, child: EmojiPanel(onPick: (_) {})),
        ),
      ),
    );
    check(t.takeException()).isNull();
    final Finder last = find.byTooltip("Symbols");
    check(last).findsOne();
    await t.tap(last);
    await t.pump();
    check(t.takeException()).isNull();
  });
}

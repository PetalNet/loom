import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart" hide expect;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_menu.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/select_text.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:material_ui/material_ui.dart";

void main() {
  testWidgets("text being selected keeps the size of its bubble", (t) async {
    for (final (text, emoji) in [
      ("okay", false),
      ("I can grab coffee on the way.", false),
      ("one\nlonger second line", false),
      ("Enough words to need a second line. " * 4, false),
      ("🎉", true),
      ("👩‍🚀❤️🇨🇦", true),
    ]) {
      for (final double scale in [1, 1.3, 2]) {
        final controller = TextEditingController(text: text);
        addTearDown(controller.dispose);
        await t.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: previewOverrides(MockLoom()),
            child: MaterialApp(
              theme: theme(night: true),
              home: MediaQuery(
                data: MediaQueryData(
                  size: const Size(800, 600),
                  textScaler: TextScaler.linear(scale),
                ),
                child: Material(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        PlainBubble(text, own: true, emoji: emoji),
                        SelectBubble(controller, own: true, emoji: emoji),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pump();
        final Size plain = t.getSize(find.byType(PlainBubble));
        final Size selected = t.getSize(find.byType(SelectBubble));
        check(
          because: "$text at $scale",
          selected.height,
        ).isCloseTo(plain.height, 1);
        // The field keeps a little room for its cursor.
        check(
          because: "$text at $scale",
          selected.width,
        ).isCloseTo(plain.width, 4);
      }
    }
  });
}

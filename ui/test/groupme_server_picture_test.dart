import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/components/photo.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart"
    show Network;
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

/// A GroupMe group with one topic, as the core lists it: the group's own room
/// bears the server's name and the group's photo.
const _group = "!remy-chat:example.org";
const _topic = "!nora-chat:example.org";

void main() {
  testWidgets("a GroupMe server shows its group's picture", (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(420, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(
            MockLoom(
              spaces: const {_group: "Remy Diaz", _topic: "Remy Diaz"},
              placed: const {_group: Network.groupme, _topic: Network.groupme},
              avatars: const {_group: "grass"},
            ),
          ),
        ],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();

    Finder picture(String of) => find.descendant(
      of: find.byKey(ValueKey(of)),
      matching: find.byWidgetPredicate(
        (w) => w is MatrixPhoto && w.source == "grass" && w.size >= 40,
      ),
    );
    check(picture("strip Remy Diaz"), because: "its tile").findsOne();
    check(picture("server Remy Diaz"), because: "its card").findsOne();
    // A server without a picture keeps its initials.
    check(
      find.descendant(
        of: find.byKey(const ValueKey("strip Field Notes")),
        matching: find.byType(MatrixPhoto),
      ),
    ).findsNothing();
  });
}

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/avatar.dart";
import "package:loom_ui_shell/src/components/network_mark.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:material_ui/material_ui.dart";

void main() {
  testWidgets(
    "Snapchat badges default to colour and follow both icon settings",
    (t) async {
      final session = MockLoom();
      final container = ProviderContainer.test(
        overrides: previewOverrides(session),
      );
      final Network net = networkOf("go.mau.fi/mautrix-snapchat");
      check(net).equals(Network.snapchat);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Center(
              child: Avatar(
                Contact(
                  id: "sam",
                  name: "Sam",
                  kind: Kind.chats,
                  routes: [
                    Endpoint(
                      network: net,
                      roomId: "!snap:example.test",
                      handle: "sam",
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final Finder badge = find.byWidgetPredicate(
        (w) => w is Mark && w.net == Network.snapchat,
      );
      final Finder grey = find.ancestor(
        of: badge,
        matching: find.byType(ColorFiltered),
      );
      check(badge).findsOne();
      check(grey).findsNothing();
      final Control options = container.read(controlProvider(session));
      const scope = "room:!snap:example.test";
      await options.set("colour", false, scope: scope);
      await t.pump();
      check(grey).findsOne();
      await options.set("icon", false, scope: scope);
      await t.pump();
      check(badge).findsNothing();
      check(find.byType(Avatar)).findsOne();
      await options.set("icon", true, scope: scope);
      await t.pump();
      check(grey).findsOne();
      await options.set("colour", true, scope: scope);
      await t.pump();
      check(grey).findsNothing();
      check(badge).findsOne();
    },
  );
}

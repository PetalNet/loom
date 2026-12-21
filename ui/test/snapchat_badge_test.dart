import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/providers.dart";
import "package:loom_ui_shell/style.dart";

void main() {
  testWidgets(
    "Snapchat badges default to colour and follow both icon settings",
    (t) async {
      final container = ProviderContainer.test();
      final net = networkOf("go.mau.fi/mautrix-snapchat");
      check(net).equals(Network.snapchat);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Center(
              child: Avatar((
                id: "sam",
                name: "Sam",
                kind: Kind.chats,
                routes: [
                  (network: net, roomId: "!snap:example.test", handle: "sam"),
                ],
              )),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final badge = find.byWidgetPredicate(
        (w) => w is Mark && w.net == Network.snapchat,
      );
      final grey = find.ancestor(
        of: badge,
        matching: find.byType(ColorFiltered),
      );
      check(badge).findsOne();
      check(grey).findsNothing();
      final options = container.read(networkOptionsProvider(net).notifier);
      await options.change(NetworkOption.colour, enabled: false);
      await t.pump();
      check(grey).findsOne();
      await options.change(NetworkOption.icon, enabled: false);
      await t.pump();
      check(badge).findsNothing();
      check(find.byType(Avatar)).findsOne();
      await options.change(NetworkOption.icon, enabled: true);
      await t.pump();
      check(grey).findsOne();
      await options.change(NetworkOption.colour, enabled: true);
      await t.pump();
      check(grey).findsNothing();
      check(badge).findsOne();
    },
  );
}

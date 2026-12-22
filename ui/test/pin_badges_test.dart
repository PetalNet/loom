import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/avatar.dart";
import "package:loom_ui_shell/src/components/network_mark.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

void main() {
  testWidgets(
    "a pin has three account marks, newest in front, with overflow and a filter",
    (tester) async {
      final session = MockLoom();
      final Contact contact = (
        id: "test-pin",
        kind: Kind.chats,
        name: "Lola",
        routes: [
          for (final n in [
            Network.signal,
            Network.discord,
            Network.instagram,
            Network.whatsapp,
          ])
            (roomId: n.name, network: n, handle: n.name),
        ],
      );
      Widget pin({String? only}) => ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(
          home: Scaffold(
            body: Avatar(
              contact,
              size: 64,
              active: "whatsapp",
              onlyBadge: only,
            ),
          ),
        ),
      );
      await tester.pumpWidget(pin());
      await tester.pumpAndSettle();
      Iterable<Network> marks() =>
          tester.widgetList<Mark>(find.byType(Mark)).map((m) => m.net);
      check(marks())
          .deepEquals([Network.discord, Network.signal, Network.whatsapp]);
      check(find.text("+1").evaluate().length).equals(1);
      await tester.pumpWidget(pin(only: "instagram"));
      await tester.pumpAndSettle();
      check(marks()).deepEquals([Network.instagram]);
      check(find.text("+1").evaluate()).isEmpty();
    },
  );
}

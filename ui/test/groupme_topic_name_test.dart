import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart"
    show Contact, Network;
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

const _group = "!remy-chat:example.org";
const _topic = "!nora-chat:example.org";

void main() {
  Future<void> channels(
    WidgetTester t,
    String topic, {
    Network network = Network.groupme,
  }) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(420, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final session = MockLoom(
      spaces: const {_group: "Rowing Club", _topic: "Rowing Club"},
      placed: {_group: network, _topic: network},
    );
    final List<Contact> people = session.book.contacts;
    for (final (id, name) in [("remy", "Rowing Club"), ("nora", topic)]) {
      final int i = people.indexWhere((p) => p.id == id);
      people[i] = people[i].copyWith(name: name);
    }
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
  }

  Finder row(String of, String name) => find.descendant(
    of: find.byKey(ValueKey(of)),
    matching: find.text(name, findRichText: true),
  );

  // beeper/groupme joins the two names with a slash, PetalNet's with a dot.
  for (final mark in [" / ", " · "]) {
    testWidgets("a topic in its server goes by its own name ($mark)", (
      t,
    ) async {
      final topic = "Rowing Club${mark}Regatta";
      await channels(t, topic);
      check(row("card nora", "Regatta"), because: "in All").findsOne();
      check(row("card remy", "Rowing Club"), because: "the group").findsOne();

      await t.tap(find.byTooltip("Rowing Club"));
      await t.pumpAndSettle();
      check(row("card nora", "Regatta"), because: "in its server").findsOne();

      // Away from the server's heading, the group is still named.
      await t.tap(find.byTooltip("Search"));
      await t.pumpAndSettle();
      await t.enterText(find.byType(EditableText), "Regatta");
      await t.pumpAndSettle();
      check(find.text(topic, findRichText: true)).findsAtLeast(1);
    });
  }

  testWidgets("another network's channel keeps its whole name", (t) async {
    const name = "Rowing Club / Regatta";
    await channels(t, name, network: Network.discord);
    check(row("card nora", name)).findsOne();
  });
}

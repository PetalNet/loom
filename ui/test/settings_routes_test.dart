import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/ghost/ghost_store.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/features/settings/presentation/inherited.dart";
import "package:loom_ui_shell/src/features/settings/presentation/route_settings_page.dart";
import "package:material_ui/material_ui.dart";

class _Broken extends Control {
  new() : super("user", null);
  @override
  Future<void> set(String key, Object? value, {String? scope}) async {
    if (scope == "room:fail") throw StateError("Storage unavailable");
    await super.set(key, value, scope: scope);
  }
}

void main() {
  test("bulk changes are scoped to listed rooms and skip identity and Ghost fields", () async {
    final prefs = _Broken();
    addTearDown(prefs.dispose);
    await prefs.set("typing", true);
    final rooms = ["a", "fail", "b"];
    final Future<Set<String>> outcome = applyRouteSettings(prefs, rooms, {
      "typing": false,
      "privateReceipts": true,
      "reaction.favorite": "👍",
      "name": "Other",
      "ghost": ghostForever,
      "notifications": false,
    });
    rooms.add("future");
    check(await outcome).deepEquals({"fail"});
    for (final room in ["a", "b"]) {
      check(inherited(prefs, "typing", roomScope(room)).label)
          .equals("Only this chat");
      check(prefs.local("typing", roomScope(room))).equals(false);
      check(prefs.local("reaction.favorite", roomScope(room))).equals("👍");
      check(prefs.local("name", roomScope(room))).isNull();
      check(prefs.local("ghost", roomScope(room))).isNull();
    }
    check(prefs.local("typing", roomScope("future"))).isNull();
    await applyRouteSettings(prefs, ["a"], {"typing": null});
    check(inherited(prefs, "typing", roomScope("a")).label)
        .equals("Follows Settings › Privacy & security");
    check(prefs.value("typing", false, scope: roomScope("a"))).isTrue();
  });

  testWidgets("selected route starts active and a Ghost rule disables retry", (
    t,
  ) async {
    final session = MockLoom();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.routes.length > 1,
    );
    final String id = person.routes.last.roomId;
    final container = ProviderContainer.test(
      overrides: previewOverrides(session),
    );
    final Control prefs = container.read(controlProvider(session));
    await container
        .read(ghostProvider(session))
        .setChat(person.id, ghostForever);
    prefs.record(id, "Skipped · Ghost Mode");
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: RouteSettingsPage(
            session: session,
            person: person,
            selected: id,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    // Ghost Mode is switched from the contact page and the chat menu, not here.
    check(find.text("Ghost Mode for this chat").evaluate()).isEmpty();
    check(find.textContaining("Protected ·").evaluate()).isEmpty();
    await t.scrollUntilVisible(
      find.text("Retry mark as read"),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();
    check(
      t
          .widget<ListTile>(find.widgetWithText(ListTile, "Retry mark as read"))
          .enabled,
    ).isFalse();
    check(find.textContaining("Skipped · Ghost Mode").evaluate().length)
        .equals(1);
  });
}

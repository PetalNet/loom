import "dart:ui" show Tristate;

import "package:checks/checks.dart";
import "package:flutter/semantics.dart" show SemanticsNode;
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/settings_rows.dart";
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

  /// The settings of a made-up person's last chat, with their read status.
  Future<({MockLoom session, ProviderContainer scope, String id, Contact who})>
  chat(WidgetTester t, {required bool ghost, String? attempt}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 2400);
    addTearDown(t.view.reset);
    final session = MockLoom();
    final Contact who = session.book.contacts.firstWhere(
      (p) => p.routes.length > 1,
    );
    final String id = who.routes.last.roomId;
    final scope = ProviderContainer.test(overrides: previewOverrides(session));
    final Control prefs = scope.read(controlProvider(session));
    if (ghost) {
      await scope.read(ghostProvider(session)).setChat(who.id, ghostForever);
    }
    if (attempt != null) prefs.record(id, attempt);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          home: RouteSettingsPage(person: who, selected: id),
        ),
      ),
    );
    await t.pumpAndSettle();
    return (session: session, scope: scope, id: id, who: who);
  }

  const parts = [
    "Unread messages",
    "Marked unread manually",
    "Last read attempt",
    "Last sync",
  ];

  testWidgets("chat settings has one row for read status, which opens it all "
      "and the retry", (t) async {
    final (:MockLoom session, :ProviderContainer scope, :String id, who: _) =
        await chat(t, ghost: false);
    check(find.widgetWithText(SettingsRow, "Read status")).findsOne();
    for (final part in [...parts, "Retry mark as read"]) {
      check(because: part, find.text(part)).findsNothing();
    }
    await t.tap(find.text("Read status"));
    await t.pumpAndSettle();
    for (final part in parts) {
      check(because: part, find.text(part)).findsOne();
    }
    check(find.text("No attempt this session")).findsOne();
    check(find.textContaining("Ghost Mode")).findsNothing();
    final Control prefs = scope.read(controlProvider(session));
    check(prefs.attempts[id]).isNull();
    await t.tap(find.text("Retry mark as read"));
    await t.pumpAndSettle();
    // It was sent again, and what came of it shows here.
    check(prefs.attempts[id]).isNotNull();
    check(find.text("No attempt this session")).findsNothing();
    await t.pageBack();
    await t.pumpAndSettle();
    check(find.widgetWithText(AppBar, "Chat settings")).findsOne();
  });

  testWidgets("selected route starts active and a Ghost rule hides retry and "
      "says why", (t) async {
    final (:MockLoom session, :ProviderContainer scope, id: _, :Contact who) =
        await chat(t, ghost: true, attempt: "Skipped · Ghost Mode");
    // Ghost Mode is switched from the contact page and the chat menu, not here.
    check(find.text("Ghost Mode for this chat")).findsNothing();
    check(find.textContaining("Protected ·")).findsNothing();
    // The chat asked for, the person's last, is the one selected.
    check(
      t
          .widgetList<SettingsRow>(
            find.descendant(
              of: find.byType(SettingsGroup).first,
              matching: find.byType(SettingsRow),
            ),
          )
          .map((tile) => tile.selected)
          .toList(),
    ).deepEquals([
      for (final r in who.routes) r.roomId == who.routes.last.roomId,
    ]);
    // A screen reader hears a button, and which one is chosen.
    final SemanticsHandle reader = t.ensureSemantics();
    final Finder choices = find.descendant(
      of: find.byType(SettingsGroup).first,
      matching: find.byType(SettingsRow),
    );
    for (final (i, r) in who.routes.indexed) {
      final SemanticsNode node = t.getSemantics(choices.at(i));
      check(node.flagsCollection.isButton).isTrue();
      check(node.flagsCollection.isSelected).equals(
        r.roomId == who.routes.last.roomId ? Tristate.isTrue : Tristate.isFalse,
      );
    }
    // A row that is no such choice says nothing of being chosen.
    final SemanticsNode opens = t.getSemantics(
      find.widgetWithText(SettingsRow, "Read status"),
    );
    check(opens.flagsCollection.isButton).isTrue();
    check(opens.flagsCollection.isSelected).equals(Tristate.none);
    reader.dispose();
    await t.tap(find.text("Read status"));
    await t.pumpAndSettle();
    check(find.text("Retry mark as read")).findsNothing();
    check(find.textContaining("Ghost Mode protects this chat")).findsOne();
    check(find.textContaining("Skipped · Ghost Mode")).findsOne();
    // Once Ghost Mode is off for the chat, it can be sent.
    await scope.read(ghostProvider(session)).setChat(who.id, null);
    await t.pumpAndSettle();
    check(find.text("Retry mark as read")).findsOne();
    check(find.textContaining("Ghost Mode protects this chat")).findsNothing();
  });
}

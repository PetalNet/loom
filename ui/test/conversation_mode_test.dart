import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/shell.dart" show Shell;
import "package:loom_ui_shell/src/features/composer/application/room_drafts.dart";
import "package:loom_ui_shell/src/features/conversation/application/derived.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline_row.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/ghost/ghost_store.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/features/settings/presentation/route_settings_page.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

import "chat_scope.dart";

void main() {
  testWidgets("Combined restores the draft sender and keeps it on activity", (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences store = await SharedPreferences.getInstance();
    final session = MockLoom();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    final Endpoint first = person.routes.first;
    final Endpoint last = person.routes.last;
    RoomDrafts(store, session.userId()).write(last.roomId, "unfinished", null);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          deviceSettingsProvider.overrideWithValue(store),
        ],
        child: MaterialApp(
          home: Conversation(
            session: session,
            person: person,
            initialRoom: first.roomId,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await session.sendText(roomId: first.roomId, body: "updated");
    await t.pumpAndSettle();
    check(find.byTooltip("Send via ${last.network.label}").evaluate().length)
        .equals(1);
    check(find.text("unfinished").evaluate().length).equals(1);
    final Finder label = find.byTooltip("Send via ${last.network.label}");
    await t.longPress(label);
    await t.pumpAndSettle();
    check(find.text("unfinished").evaluate().length).equals(1);
    final TestGesture gesture = await t.startGesture(t.getCenter(label));
    await t.pump(const Duration(milliseconds: 650));
    await gesture.moveBy(const Offset(0, -40));
    await t.pump();
    await gesture.up();
    await t.pumpAndSettle();
    check(find.byTooltip("Send via ${first.network.label}").evaluate().length)
        .equals(1);
    await t.pumpAndSettle();
    check(find.text("unfinished").evaluate().isEmpty).isTrue();
    check(RoomDrafts(store, session.userId()).read(last.roomId).text)
        .equals("unfinished");
  });

  testWidgets(
    "changing the route in a wide pane keeps the conversation mounted",
    (t) async {
      await t.binding.setSurfaceSize(const Size(1220, 850));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final session = MockLoom();
      final Contact person = session.book.contacts.firstWhere(
        (p) => p.id == "ines",
      );
      Future<void> show(Endpoint route) async {
        await t.pumpWidget(
          ProviderScope(
            overrides: previewOverrides(session),
            child: MaterialApp(
              home: Shell(session: session, room: route.roomId),
            ),
          ),
        );
        await t.pumpAndSettle();
        check(
          find.byTooltip("Send via ${route.network.label}").evaluate().length,
        ).equals(1);
      }

      await show(person.routes.first);
      final ProviderContainer before = chatContainer(t);
      await show(person.routes.last);
      check(identical(before, chatContainer(t))).isTrue();
    },
  );

  test(
    "copying chat defaults never opts a local route into read sharing",
    () async {
      final prefs = Control("test-user", null);
      addTearDown(prefs.dispose);
      const local = "local:imessage:example";
      final String scope = roomScope(local);
      await applyRouteSettings(
        prefs,
        [local, "!matrix:example.org"],
        {"typing": false, "privateReceipts": true, "shareAppleReads": true},
      );
      check(prefs.local("typing", scope)).equals(false);
      check(prefs.local("privateReceipts", scope)).isNull();
      check(prefs.local("shareAppleReads", scope)).isNull();
      await prefs.set("shareAppleReads", true, scope: scope);
      await applyRouteSettings(prefs, [local], {"shareAppleReads": null});
      check(prefs.local("shareAppleReads", scope)).equals(true);
    },
  );

  test("sender labels show login only for collisions and stay stable when reordered", () {
    final prefs = Control("test", null);
    addTearDown(prefs.dispose);
    const a = Endpoint(roomId: "a", network: Network.imessage, handle: "peer");
    const b = Endpoint(roomId: "b", network: Network.imessage, handle: "peer");
    const discord = Endpoint(
      roomId: "work",
      network: Network.discord,
      handle: "peer",
    );
    const personal = Endpoint(
      roomId: "personal",
      network: Network.discord,
      handle: "peer",
    );
    final all = [a, b, discord, personal];
    String? label(String room) => switch (room) {
      "a" => "+15550123456",
      "b" => "me@example.org",
      _ => null,
    };
    final Map<String, String> names = senderLabels(
      prefs,
      all,
      senderLabel: label,
    );
    check(names["a"]).equals("iMessage · +15550123456");
    check(names["b"]).equals("iMessage · me@example.org");
    // Nothing tells these two apart: counted after the name, never before.
    check(names["personal"]).equals("Discord");
    check(names["work"]).equals("Discord (2)");
    final Map<String, String> reversed = senderLabels(
      prefs,
      all.reversed.toList(),
      senderLabel: label,
    );
    for (final r in all) {
      check(reversed[r.roomId]).equals(names[r.roomId]);
    }
    check(senderLabels(prefs, [a, discord], senderLabel: label)["a"])
        .equals("iMessage");
    // One login, two chats: the number or address each goes to.
    const phone = Endpoint(
      roomId: "p",
      network: Network.messages,
      handle: "tel:+15550100",
    );
    const mail = Endpoint(
      roomId: "m",
      network: Network.messages,
      handle: "mailto:sam@example.org",
    );
    const bare = Endpoint(
      roomId: "r",
      network: Network.messages,
      handle: "!r:x",
    );
    final Map<String, String> to = senderLabels(prefs, [
      phone,
      mail,
      bare,
    ], senderLabel: (_) => "+15550199");
    check(to["p"]).equals("Google Messages · to +15550100");
    check(to["m"]).equals("Google Messages · to sam@example.org");
    // A room ID tells nobody anything.
    check(to["r"]).equals("Google Messages");
  });

  testWidgets(
    "Combined keeps one sender, Split isolates history and row neighbors",
    (t) async {
      final session = MockLoom();
      final Contact person = session.book.contacts.firstWhere(
        (p) => p.id == "ines",
      );
      final String a = person.routes.first.roomId;
      final String b = person.routes.last.roomId;
      final container = ProviderContainer.test(
        overrides: previewOverrides(session),
      );
      final Control prefs = container.read(controlProvider(session));
      check(combinedChat(prefs)).isTrue();
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Conversation(
              session: session,
              person: person,
              initialRoom: a,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await session.sendText(roomId: a, body: "first account text");
      await session.sendText(roomId: b, body: "second account text");
      await t.pumpAndSettle();
      check(find.text("first account text").evaluate().length).equals(1);
      check(find.text("second account text").evaluate().length).equals(1);
      check(
        find
            .byTooltip("Send via ${person.routes.first.network.label}")
            .evaluate()
            .length,
      ).equals(1);
      await prefs.set("combined", false);
      await t.pumpAndSettle();
      check(combinedChat(prefs)).isFalse();

      check(find.text("second account text").evaluate().isEmpty).isTrue();
      check(find.text("first account text").evaluate().length).equals(1);
      // Split shows one route, but Ghost Mode belongs to the contact: the
      // header pill follows whichever of its routes is visible.
      check(find.text("Ghost").evaluate().isEmpty).isTrue();
      await container
          .read(ghostProvider(session))
          .setChat(person.id, ghostForever);
      await t.pumpAndSettle();
      check(find.text("Ghost").evaluate().length).equals(1);
      final IMap<RowKey, TimelineRow> rows = container.read(
        timelineRowsProvider(session, person.id, room: a),
      );
      check(rows.isNotEmpty).isTrue();
      for (final TimelineRow r in rows.values) {
        check(r.merged).isFalse();
        check(r.event.roomId).equals(a);
        if (r.prev != null) check(r.prev!.roomId).equals(a);
        if (r.next != null) check(r.next!.roomId).equals(a);
      }
      check(container.read(chipOrderProvider(session, person.id)).length)
          .equals(2);
      await t.tap(find.text(person.routes.last.network.label).first);
      await t.pumpAndSettle();
      check(find.text("first account text").evaluate().isEmpty).isTrue();
      check(find.text("second account text").evaluate().length).equals(1);
      check(find.text("Ghost").evaluate().length).equals(1);
      await prefs.set("combined", null);
      await t.pumpAndSettle();
      check(find.text("first account text").evaluate().length).equals(1);
      check(find.text("second account text").evaluate().length).equals(1);
    },
  );
}

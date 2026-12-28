import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/components/settings_rows.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart"
    show roomMapProvider;
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/people/application/people.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:material_ui/material_ui.dart";

/// Inés on Google Chat and Discord, linked with Theo's Matrix chat, so that
/// one person is on three networks.
const _chat = "!ines-chat:example.org";
const _discord = "!ines-discord:example.org";
const _matrix = "!theo-matrix:example.org";

typedef _App = ({MockLoom session, Control prefs, ProviderContainer container});

/// Opens the three-network person's chat with a message on each network, and
/// [own] choices of which networks share it.
Future<_App> _open(
  WidgetTester t, {
  bool app = true,
  Map<String, bool> own = const {},
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(420, 2600);
  addTearDown(t.view.reset);
  final session = MockLoom();
  final container = ProviderContainer.test(
    overrides: previewOverrides(session),
  );
  final Control prefs = container.read(controlProvider(session));
  final AddressBook book = container.read(addressBookProvider(session));
  container.listen(contactsProvider(session), (_, _) {});
  await t.pumpAndSettle();
  Contact find(String id) => book.cards.firstWhere((p) => p.id == id);
  await book.link(find("ines"), find("theo"));
  await t.pumpAndSettle();
  final Contact person = find("ines");
  check(person.routes.map((r) => r.roomId).toSet())
      .deepEquals({_chat, _discord, _matrix});
  await prefs.set("combined", app);
  for (final MapEntry(:key, :value) in own.entries) {
    await prefs.set("combined", value, scope: roomScope(key));
  }
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Conversation(person: person, initialRoom: _chat),
      ),
    ),
  );
  await t.pumpAndSettle();
  await session.sendText(roomId: _chat, body: "see you at the fountain");
  await session.sendText(roomId: _discord, body: "bring the blue kite");
  await session.sendText(roomId: _matrix, body: "the tide is out");
  await t.pumpAndSettle();
  return (session: session, prefs: prefs, container: container);
}

/// Which of the three messages are on screen.
List<String> _shown() => [
  for (final body in [
    "see you at the fountain",
    "bring the blue kite",
    "the tide is out",
  ])
    if (find.text(body).evaluate().isNotEmpty) body.split(" ").last,
];

Future<void> _pick(WidgetTester t, String network) async {
  await t.tap(find.bySemanticsLabel(network).first);
  await t.pumpAndSettle();
}

Future<void> _openPicker(WidgetTester t) async {
  await t.tap(find.byTooltip("More options"));
  await t.pumpAndSettle();
  await t.tap(find.text("Combine networks"));
  await t.pumpAndSettle();
}

Finder _row(String title) => find.widgetWithText(SettingsRow, title);

Future<void> _tap(WidgetTester t, String title) async {
  await t.tap(_row(title));
  await t.pumpAndSettle();
}

Map<String, Object?> _saved(Control prefs) => {
  for (final id in [_chat, _discord, _matrix])
    id: prefs.local("combined", roomScope(id)),
};

void main() {
  testWidgets("a chat can combine some of its networks and keep one apart", (
    t,
  ) async {
    await _open(t, own: {_matrix: false});
    check(_shown()).deepEquals(["fountain", "kite"]);
  });

  testWidgets("a network kept apart is read on its own from its chip", (
    t,
  ) async {
    await _open(t, own: {_matrix: false});
    await _pick(t, "Matrix");
    check(_shown()).deepEquals(["out"]);
    await _pick(t, "Discord");
    check(_shown()).deepEquals(["fountain", "kite"]);
  });

  testWidgets("a chat can combine two networks while the app splits them", (
    t,
  ) async {
    await _open(t, app: false, own: {_chat: true, _discord: true});
    check(_shown()).deepEquals(["fountain", "kite"]);
  });

  testWidgets("a network kept apart stays unread until it is looked at", (
    t,
  ) async {
    final _App app = await _open(t, own: {_matrix: false});
    app.session.receive(_matrix, "low water at five", clock.now());
    await t.pumpAndSettle();
    int unread() => app.container
        .read(roomMapProvider(app.session))
        .value![_matrix]!
        .unread
        .toInt();
    check(unread()).isGreaterThan(0);
    await _pick(t, "Matrix");
    check(unread()).equals(0);
  });

  testWidgets("switching one network off saves the chat's choice and leaves "
      "the app's", (t) async {
    final _App app = await _open(t);
    await _openPicker(t);
    check(find.text("Follows Settings › Chats")).findsOne();
    await _tap(t, "Matrix");
    check(_saved(app.prefs))
        .deepEquals({_chat: true, _discord: true, _matrix: false});
    check(app.prefs.local("combined", null)).equals(true);
    check(find.text("Only this chat")).findsOne();
  });

  testWidgets("All networks switches every network at once", (t) async {
    final _App app = await _open(t, own: {_matrix: false});
    await _openPicker(t);
    await _tap(t, "All networks");
    check(_saved(app.prefs))
        .deepEquals({_chat: true, _discord: true, _matrix: true});
    await _tap(t, "All networks");
    check(_saved(app.prefs))
        .deepEquals({_chat: false, _discord: false, _matrix: false});
  });

  testWidgets("a chat's own choice can be given back up", (t) async {
    final _App app = await _open(t, own: {_matrix: false});
    await _openPicker(t);
    await _tap(t, "Use the app setting");
    check(_saved(app.prefs))
        .deepEquals({_chat: null, _discord: null, _matrix: null});
    check(find.text("Follows Settings › Chats")).findsOne();
  });

  testWidgets("the chat list's menu opens a person's Combine networks", (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(MockLoom()),
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    await t.longPress(find.text("Inés"));
    await t.pumpAndSettle();
    await t.tap(find.text("More"));
    await t.pumpAndSettle();
    await t.tap(find.text("Combine networks"));
    await t.pumpAndSettle();
    check(_row("All networks")).findsOne();
  });

  testWidgets("a chat on one network has no Combine networks in its menu", (
    t,
  ) async {
    final session = MockLoom();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.routes.length == 1,
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(
          home: Conversation(
            person: person,
            initialRoom: person.routes.single.roomId,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("More options"));
    await t.pumpAndSettle();
    check(find.text("Chat settings")).findsOne();
    check(find.text("Combine networks")).findsNothing();
  });
}

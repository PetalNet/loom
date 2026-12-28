import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/components/network_mark.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/network_chips.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/people/application/people.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_link_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:material_ui/material_ui.dart";

/// Inés on Google Chat and Discord, linked with Theo's Matrix chat.
const _chat = "!ines-chat:example.org";
const _discord = "!ines-discord:example.org";
const _matrix = "!theo-matrix:example.org";

/// Milo's chat, a second one on Discord.
const _otherDiscord = "!milo-discord:example.org";

/// The person's chat, opened with Google Chat and Matrix merged app-wide when
/// [merged], under a name of its own.
Future<Control> _open(
  WidgetTester t, {
  bool merged = true,
  bool combined = true,
  Map<String, Object> own = const {},
  String? icon,
  Widget Function(Contact person)? page,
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
  await prefs.set("combined", combined);
  if (merged) await _merge(prefs, icon: icon);
  for (final MapEntry(:key, :value) in own.entries) {
    await prefs.set("combined", value, scope: roomScope(key));
  }
  final Contact person = find("ines");
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home:
            page?.call(person) ??
            Conversation(person: person, initialRoom: _chat),
      ),
    ),
  );
  await t.pumpAndSettle();
  if (page == null) {
    await session.sendText(roomId: _chat, body: "see you at the fountain");
    await session.sendText(roomId: _discord, body: "bring the blue kite");
    await session.sendText(roomId: _matrix, body: "the tide is out");
    await t.pumpAndSettle();
  }
  return prefs;
}

Future<void> _merge(Control prefs, {String? icon}) async {
  await prefs.set("merge", 1, scope: "network:${Network.chat.name}");
  await prefs.set("merge", 1, scope: "network:${Network.matrix.name}");
  await prefs.set("name", "Texting", scope: "merge:1");
  if (icon != null) await prefs.set("iconData", icon, scope: "merge:1");
}

/// The whole app, on the preview's account.
Future<Control> _app(WidgetTester t, {bool merged = true}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(420, 1600);
  addTearDown(t.view.reset);
  final session = MockLoom();
  final container = ProviderContainer.test(
    overrides: previewOverrides(session),
  );
  final Control prefs = container.read(controlProvider(session));
  if (merged) await _merge(prefs);
  // The preview has a login for Matrix only; this is one for Google Chat.
  await prefs.set("assignment", "account:chat:work", scope: roomScope(_chat));
  await t.pumpWidget(
    UncontrolledProviderScope(container: container, child: const LoomApp()),
  );
  await t.pumpAndSettle();
  return prefs;
}

Future<void> _press(WidgetTester t, Finder what) async {
  await t.ensureVisible(what);
  await t.pumpAndSettle();
  await t.tap(what);
  await t.pumpAndSettle();
}

Finder get _buttons => find.descendant(
  of: find.byType(NetworkChips),
  matching: find.byWidgetPredicate(
    (w) => w is Semantics && (w.properties.button ?? false),
  ),
);

List<String> _chips(WidgetTester t) => [
  for (final Semantics chip in t.widgetList<Semantics>(_buttons))
    chip.properties.label!,
];

List<String> _shown() => [
  for (final body in [
    "see you at the fountain",
    "bring the blue kite",
    "the tide is out",
  ])
    if (find.text(body).evaluate().isNotEmpty) body.split(" ").last,
];

Future<void> _openMerges(WidgetTester t) async {
  await _press(t, find.byTooltip("Account and Settings"));
  await _press(t, find.text("Chats").last);
  await _press(t, find.text("Network groups"));
}

Future<void> _newGroup(WidgetTester t, List<String> networks) async {
  await _press(t, find.text("New group"));
  for (final network in networks) {
    await _press(t, find.widgetWithText(CheckboxListTile, network));
  }
  await _press(t, find.text("Create group"));
}

void main() {
  testWidgets("merged networks are one chip under the merge's name", (t) async {
    await _open(t);
    check(_chips(t)).unorderedEquals(["Texting", "Discord"]);
  });

  testWidgets("merged networks share a timeline while networks are split", (
    t,
  ) async {
    await _open(t, combined: false);
    await _press(t, _buttons.at(_chips(t).indexOf("Texting")));
    check(_shown()).deepEquals(["fountain", "out"]);
  });

  testWidgets("the send picker still names the networks in a merge", (t) async {
    await _open(t);
    await _press(t, find.byTooltip("Send via Google Chat"));
    await _press(t, find.text("Matrix").last);
    check(find.byTooltip("Send via Matrix")).findsOne();
  });

  testWidgets("a chat's own choice comes before the merges", (t) async {
    await _open(t, own: {_chat: false, _discord: true, _matrix: true});
    check([for (final c in _chips(t)) c.split(" + ").toSet()])
        .unorderedMatches([
          (it) => it.deepEquals({"Google Chat"}),
          (it) => it.deepEquals({"Discord", "Matrix"}),
        ]);
  });

  testWidgets("a merge's own icon stands for it", (t) async {
    await _open(t, icon: "emoji:💬");
    final Finder chip = _buttons.at(_chips(t).indexOf("Texting"));
    check(find.descendant(of: chip, matching: find.text("💬"))).findsOne();
    check(find.descendant(of: chip, matching: find.byType(HostedMark)))
        .findsNothing();
  });

  testWidgets("Search has one chip for a merge, narrowing to its networks", (
    t,
  ) async {
    await _app(t);
    await _press(t, find.byTooltip("Search"));
    final Finder texting = find.widgetWithText(FilterChip, "Texting");
    check(texting).findsOne();
    await _press(t, texting);
    check(t.widget<FilterChip>(texting).selected).isTrue();
    check(find.text("Inés")).findsOne();
    check(find.text("Theo")).findsOne();
  });

  testWidgets("the Combine with page filters by the merge", (t) async {
    await _open(t, page: (person) => ContactLinkPage(contact: person));
    check(find.text("Texting")).findsOne();
  });

  testWidgets("two networks are grouped from Settings", (t) async {
    final Control prefs = await _app(t, merged: false);
    await _openMerges(t);
    await _newGroup(t, ["Google Chat", "Matrix"]);
    check(prefs.local("merge", "network:chat")).equals(1);
    check(prefs.local("merge", "network:matrix")).equals(1);
  });

  testWidgets("a merge is named from Settings", (t) async {
    final Control prefs = await _app(t);
    await _openMerges(t);
    await _press(t, find.text("Name and icon"));
    await t.enterText(find.byType(TextFormField), "Phone");
    await _press(t, find.text("Save changes"));
    check(prefs.local("name", "merge:1")).equals("Phone");
  });

  testWidgets("a merge's editor offers no single network's logo", (t) async {
    await _app(t);
    await _openMerges(t);
    await _press(t, find.text("Name and icon"));
    check(find.text("Use each network’s logo")).findsOne();
  });

  testWidgets("a merge can be taken apart", (t) async {
    final Control prefs = await _app(t);
    await _openMerges(t);
    await _press(t, find.text("Ungroup"));
    check(prefs.local("merge", "network:chat")).isNull();
    check(prefs.local("merge", "network:matrix")).isNull();
    check(prefs.local("name", "merge:1")).isNull();
  });

  testWidgets("a third network joins a group and leaves it again", (t) async {
    final Control prefs = await _app(t);
    await _openMerges(t);
    await _press(t, find.text("Add network"));
    await _press(t, find.widgetWithText(CheckboxListTile, "Discord"));
    await _press(t, find.text("Add"));
    check(prefs.local("merge", "network:discord")).equals(1);
    await _press(t, find.byTooltip("Remove Discord"));
    check(prefs.local("merge", "network:discord")).isNull();
    check(prefs.local("merge", "network:chat")).equals(1);
    check(prefs.local("name", "merge:1")).equals("Texting");
  });

  testWidgets("two logins on one network of a merge keep their own chips", (
    t,
  ) async {
    final Control prefs = await _app(t, merged: false);
    await prefs.set("merge", 1, scope: "network:${Network.discord.name}");
    await prefs.set("merge", 1, scope: "network:${Network.telegram.name}");
    await prefs.set("name", "Gaming", scope: "merge:1");
    for (final (room, login) in [(_discord, "ada"), (_otherDiscord, "bo")]) {
      final account = "account:discord:$login";
      await prefs.set("assignment", account, scope: roomScope(room));
      await prefs.set("name", "Login $login", scope: account);
    }
    await t.pumpAndSettle();
    await _press(t, find.byTooltip("Search"));
    check(find.widgetWithText(FilterChip, "Login ada")).findsOne();
    check(find.widgetWithText(FilterChip, "Login bo")).findsOne();
    check(find.widgetWithText(FilterChip, "Gaming")).findsNothing();
  });

  testWidgets("a network added to a merge joins the Search filter at once", (
    t,
  ) async {
    final Control prefs = await _app(t, merged: false);
    await prefs.set("merge", 1, scope: "network:${Network.chat.name}");
    await prefs.set("merge", 1, scope: "network:${Network.discord.name}");
    await prefs.set("name", "Texting", scope: "merge:1");
    await prefs.set(
      "assignment",
      "account:discord:me",
      scope: roomScope(_otherDiscord),
    );
    await t.pumpAndSettle();
    await _press(t, find.byTooltip("Search"));
    await _press(t, find.widgetWithText(FilterChip, "Texting"));
    check(find.text("Theo")).findsNothing();
    await prefs.set("merge", 1, scope: "network:${Network.matrix.name}");
    await t.pumpAndSettle();
    check(find.text("Theo")).findsOne();
  });

  testWidgets("a group left with one network forgets its name", (t) async {
    final Control prefs = await _app(t);
    await _openMerges(t);
    await _press(t, find.byTooltip("Remove Matrix"));
    check(prefs.local("merge", "network:chat")).isNull();
    await _newGroup(t, ["Google Chat", "Matrix"]);
    check(prefs.local("merge", "network:chat")).equals(1);
    check(prefs.local("name", "merge:1")).isNull();
  });

  testWidgets("a group of one left by the last build is a network to group", (
    t,
  ) async {
    final Control prefs = await _app(t, merged: false);
    await prefs.set("merge", 1, scope: "network:${Network.discord.name}");
    await prefs.set("name", "Old", scope: "merge:1");
    await t.pumpAndSettle();
    await _openMerges(t);
    check(find.text("Ungroup")).findsNothing();
    await _newGroup(t, ["Google Chat", "Matrix"]);
    check(prefs.local("merge", "network:discord")).isNull();
    check(prefs.local("merge", "network:chat")).equals(1);
    check(prefs.local("name", "merge:1")).isNull();
  });
}

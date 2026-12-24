import "dart:convert";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/people/application/new_chat.dart";
import "package:loom_ui_shell/src/features/people/presentation/directory_page.dart";
import "package:loom_ui_shell/src/features/people/presentation/matrix_person_tile.dart";
import "package:loom_ui_shell/src/features/people/presentation/new_group_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

const _dm = "!dm-noor:example.test";
const _group = "!allotment:example.test";

/// A one-pixel PNG.
final Uint8List _png = base64Decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA"
  "60e6kgAAAABJRU5ErkJggg==",
);

/// A session that can start chats, and remembers what it was asked for.
class _Starts extends MockLoom implements RoomStarter {
  final searches = <String>[];
  final direct = <String>[];
  final groups = <({String name, List<String> invite, Uint8List? avatar})>[];
  bool refuse = false;
  bool unreachable = false;

  @override
  RoomStarter get roomStarter => this;

  @override
  Future<List<Typer>> findPeople({required String term}) async {
    searches.add(term);
    if (unreachable) throw StateError("offline");
    return [
      if (term.startsWith("@noor"))
        const Typer(userId: "@noor:far.test", name: "@noor:far.test"),
      if (term.toLowerCase().contains("ines"))
        const Typer(userId: "@ines:example.test", name: "Ines Varga"),
    ];
  }

  @override
  Future<String> startDirectChat({required String userId}) async {
    if (refuse) throw StateError("refused");
    direct.add(userId);
    return _dm;
  }

  @override
  Future<String> createGroup({
    required String name,
    required List<String> invite,
    Uint8List? avatar,
  }) async {
    groups.add((name: name, invite: invite, avatar: avatar));
    return _group;
  }
}

Contact _card(String name, String room, String handle) => Contact(
  id: name,
  name: name,
  routes: [Endpoint(roomId: room, network: Network.matrix, handle: handle)],
  kind: Kind.chats,
);

Future<void> _pump(
  WidgetTester t,
  MockLoom session, {
  required void Function(Contact, {String? room}) onOpen,
  String title = "New chat",
  Widget? home,
  List<Contact>? contacts,
}) async {
  session.book.contacts
    ..clear()
    ..addAll(
      contacts ??
          [
            _card("Noor Haddad", _dm, "@noor:far.test"),
            _card("Allotment crew", _group, "Allotment crew"),
          ],
    );
  await t.pumpWidget(
    ProviderScope(
      overrides: [...previewOverrides(session)],
      child: MaterialApp(
        home: home ?? DirectoryPage(title: title, onOpen: onOpen),
      ),
    ),
  );
  await t.pumpAndSettle();
}

/// Saves [handles] on the card of the contact called [name].
Future<void> _save(
  WidgetTester t,
  MockLoom session,
  String name,
  List<String> handles,
) async {
  final AddressBook book = ProviderScope.containerOf(
    t.element(find.byType(DirectoryPage)),
  ).read(addressBookProvider(session));
  book.store.phone(name, name, handles);
  await book.commit();
  await t.pumpAndSettle();
}

/// Lets a search wait out its typing pause and answer.
Future<void> _search(WidgetTester t, Finder field, String text) async {
  await t.enterText(field, text);
  // The frame that takes the text starts the pause; the next one ends it.
  await t.pump();
  await t.pump(const Duration(milliseconds: 350));
  await t.pumpAndSettle();
}

void main() {
  testWidgets("a typed Matrix ID is offered, and opens the chat it starts", (
    t,
  ) async {
    final session = _Starts();
    final opened = <(String, String?)>[];
    await _pump(t, session, onOpen: (p, {room}) => opened.add((p.name, room)));
    // One letter is nobody's name yet: the server isn't asked.
    await _search(t, find.byType(TextField), "@");
    check(session.searches).isEmpty();

    await _search(t, find.byType(TextField), " @noor:far.test ");
    check(session.searches).deepEquals(["@noor:far.test"]);
    check(find.text("On Matrix")).findsOne();
    // Without a display name the row is the ID itself, once.
    check(find.text("@noor:far.test")).findsOne();

    await t.tap(find.widgetWithText(ListTile, "@noor:far.test"));
    await t.pumpAndSettle();
    check(session.direct).deepEquals(["@noor:far.test"]);
    check(opened).deepEquals([("Noor Haddad", _dm)]);
  });

  testWidgets(
    "a saved Matrix ID stays offered when the contact's row opens another "
    "network's chat",
    (t) async {
      final session = _Starts();
      final opened = <(String, String?)>[];
      await _pump(
        t,
        session,
        onOpen: (p, {room}) => opened.add((p.name, room)),
        contacts: [
          const Contact(
            id: "Ines Varga",
            name: "Ines Varga",
            routes: [
              Endpoint(
                roomId: "!sms-ines:example.test",
                network: Network.messages,
                handle: "+15550100",
              ),
            ],
            kind: Kind.chats,
          ),
          _card("Noor Haddad", _dm, "@noor:far.test"),
        ],
      );
      await _save(t, session, "Ines Varga", ["@ines:example.test"]);
      await _search(t, find.byType(TextField), "ines");

      // Her own row leads to the text chat, so Matrix is still a row.
      check(find.text("On Matrix")).findsOne();
      check(find.text("Ines Varga")).findsExactly(2);
      await t.tap(find.byType(MatrixPersonTile));
      await t.pumpAndSettle();
      check(session.direct).deepEquals(["@ines:example.test"]);
      check(opened).deepEquals([("Noor Haddad", _dm)]);
    },
  );

  testWidgets("someone saved with two Matrix IDs is offered on each", (
    t,
  ) async {
    final session = _Starts();
    await _pump(
      t,
      session,
      onOpen: (_, {room}) {},
      contacts: [
        const Contact(
          id: "Ines Varga",
          name: "Ines Varga",
          routes: <Endpoint>[],
          kind: Kind.chats,
        ),
        _card("Noor Haddad", _dm, "@noor:far.test"),
      ],
    );
    await _save(t, session, "Ines Varga", [
      "@ines:example.test",
      "@ines:other.test",
    ]);
    await _search(t, find.byType(TextField), "ines");
    check(find.text("On Matrix")).findsOne();
    await t.tap(find.byType(MatrixPersonTile));
    await t.pumpAndSettle();
    check(session.direct).deepEquals(["@ines:example.test"]);
  });

  testWidgets(
    "someone saved with one Matrix ID and no chat is listed once, and their "
    "row starts it",
    (t) async {
      final session = _Starts();
      await _pump(
        t,
        session,
        onOpen: (_, {room}) {},
        contacts: [
          const Contact(
            id: "Ines Varga",
            name: "Ines Varga",
            routes: <Endpoint>[],
            kind: Kind.chats,
          ),
          _card("Noor Haddad", _dm, "@noor:far.test"),
        ],
      );
      await _save(t, session, "Ines Varga", ["@ines:example.test"]);
      await _search(t, find.byType(TextField), "ines");
      check(find.text("On Matrix")).findsNothing();
      check(find.text("Ines Varga")).findsOne();
      await t.tap(find.text("Ines Varga"));
      await t.pumpAndSettle();
      check(session.direct).deepEquals(["@ines:example.test"]);
    },
  );

  testWidgets("a named result always shows the full Matrix ID under it", (
    t,
  ) async {
    final session = _Starts();
    await _pump(t, session, onOpen: (_, {room}) {});
    await _search(t, find.byType(TextField), "ines");
    check(find.text("Ines Varga")).findsOne();
    check(find.text("@ines:example.test")).findsOne();
  });

  testWidgets("a Matrix search that failed is not told as nobody found", (
    t,
  ) async {
    await _pump(t, _Starts()..unreachable = true, onOpen: (_, {room}) {});
    await _search(t, find.byType(TextField), "zelda");
    check(find.textContaining("couldn’t search Matrix")).findsOne();
  });

  testWidgets("a Matrix search that failed drops the search before's people", (
    t,
  ) async {
    for (final Widget? home in [null, const NewGroupPage()]) {
      final session = _Starts();
      await _pump(t, session, onOpen: (_, {room}) {}, home: home);
      final Finder field = find.byType(TextField).last;
      await _search(t, field, "ines");
      check(find.text("Ines Varga")).findsOne();
      session.unreachable = true;
      await _search(t, field, "zelda");
      check(find.text("Ines Varga")).findsNothing();
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets("a chat that can't be started says so on the page", (t) async {
    final session = _Starts()..refuse = true;
    final opened = <String>[];
    await _pump(t, session, onOpen: (p, {room}) => opened.add(p.name));
    await _search(t, find.byType(TextField), "@noor:far.test");
    await t.tap(find.widgetWithText(ListTile, "@noor:far.test"));
    await t.pumpAndSettle();
    check(opened).isEmpty();
    check(find.text("Couldn’t start a chat with @noor:far.test.")).findsOne();
    check(find.byType(SnackBar)).findsNothing();
  });

  testWidgets("New group names it, invites who was picked and opens it", (
    t,
  ) async {
    final session = _Starts();
    final opened = <(String, String?)>[];
    await _pump(t, session, onOpen: (p, {room}) => opened.add((p.name, room)));
    await t.tap(find.text("New group"));
    await t.pumpAndSettle();
    // Nothing to create yet, so no Create button at all.
    check(find.text("Create")).findsNothing();
    check(find.textContaining("End-to-end encrypted")).findsOne();

    final Finder fields = find.byType(TextField);
    await t.enterText(fields.at(0), "  Allotment crew ");
    await _search(t, fields.at(1), "ines");
    await t.tap(find.text("Ines Varga"));
    await t.pumpAndSettle();
    // Picked: a chip above the list as well as the row.
    check(find.text("Ines Varga")).findsExactly(2);
    await t.tap(find.text("Create"));
    await t.pumpAndSettle();

    check(session.groups).length.equals(1);
    check(session.groups.single.name).equals("Allotment crew");
    check(session.groups.single.invite).deepEquals(["@ines:example.test"]);
    check(session.groups.single.avatar).isNull();
    check(opened).deepEquals([("Allotment crew", _group)]);
  });

  testWidgets("a group photo must be a JPEG or PNG, and is sent with it", (
    t,
  ) async {
    final session = _Starts();
    ({Uint8List? bytes, String? wrong}) next = (
      bytes: null,
      wrong: "Choose a JPEG or PNG image.",
    );
    NewGroup? made;
    await _pump(
      t,
      session,
      onOpen: (_, {room}) {},
      home: Builder(
        builder: (c) => TextButton(
          onPressed: () async => made = await c.openPage<NewGroup>(
            NewGroupPage(choosePhoto: (_) async => next),
          ),
          child: const Text("open"),
        ),
      ),
    );
    await t.tap(find.text("open"));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Add a photo"));
    await t.pumpAndSettle();
    check(find.text("Choose a JPEG or PNG image.")).findsOne();

    next = (bytes: _png, wrong: null);
    await t.tap(find.byTooltip("Add a photo"));
    await t.pumpAndSettle();
    check(find.text("Choose a JPEG or PNG image.")).findsNothing();
    check(find.byTooltip("Remove photo")).findsOne();

    await t.enterText(find.byType(TextField).at(0), "Allotment crew");
    await t.pumpAndSettle();
    await t.tap(find.text("Create"));
    await t.pumpAndSettle();
    check(session.groups.single.avatar).isNotNull().deepEquals(_png);
    check(session.groups.single.invite).isEmpty();
    check(made?.room).equals(_group);
    check(made?.contact?.name).equals("Allotment crew");
  });

  testWidgets("Contacts only lists: no New group, no Matrix search", (t) async {
    final starts = _Starts();
    await _pump(t, starts, title: "Contacts", onOpen: (_, {room}) {});
    check(find.text("New group")).findsNothing();
    await _search(t, find.byType(TextField), "@noor:far.test");
    check(starts.searches).isEmpty();
  });

  testWidgets(
    "the offline preview has nowhere to start a chat, so only lists",
    (t) async {
      await _pump(t, MockLoom(), onOpen: (_, {room}) {});
      check(find.text("New group")).findsNothing();
      check(find.text("Name, phone, email or handle")).findsOne();
    },
  );

  test("a Matrix ID is taken only when strictly written", () {
    for (final id in [
      "@noor:far.test",
      "@Noor=1/2:far.test:8448",
      "@noor:[2001:db8::1]:8448",
      "@noor:10.0.0.7",
    ]) {
      check(because: id, matrixId(" $id ")).equals(id);
    }
    for (final id in [
      "noor:far.test",
      "@no or:far.test",
      "@noor\u200b:far.test",
      "@n\u043e\u043er:far.test",
      "@noor:far.test\u202e",
      "@noor:far_test",
      "@noor:far.test:port",
      "@noor:far.test/x",
      "@:far.test",
      "@noor:",
      "@noor:far.test\n@ines:far.test",
      "@${"n" * 250}:far.test",
    ]) {
      check(because: id, matrixId(id)).isNull();
    }
  });

  testWidgets("a long Matrix ID is shown whole, never cut short", (t) async {
    // The end of an ID is its server: an ellipsis there hides who it is.
    final id = "@noor:far.test.${"a" * 120}.example";
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(MockLoom()),
        child: MaterialApp(
          home: Scaffold(
            body: MatrixPersonTile(
              person: Typer(userId: id, name: "Noor Haddad"),
              onTap: () {},
            ),
          ),
        ),
      ),
    );
    final Text shown = t.widget<Text>(find.text(id));
    check(shown.maxLines).isNull();
    check(shown.overflow).isNull();
    check(t.takeException()).isNull();
  });

  testWidgets("someone picked for a group is shown with their Matrix ID", (
    t,
  ) async {
    final session = _Starts();
    await _pump(t, session, onOpen: (_, {room}) {});
    await t.tap(find.text("New group"));
    await t.pumpAndSettle();
    final Finder fields = find.byType(TextField);
    await _search(t, fields.at(1), "ines");
    await t.tap(find.text("Ines Varga"));
    await t.pumpAndSettle();
    // The search moves on; the chip still says exactly who was picked.
    await _search(t, fields.at(1), "zz");
    check(
      find.descendant(
        of: find.byType(InputChip),
        matching: find.text("@ines:example.test"),
      ),
    ).findsOne();
  });
}

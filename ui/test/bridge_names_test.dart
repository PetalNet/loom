import "dart:async";
import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:geolocator/geolocator.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/composer/presentation/attach_panel.dart";
import "package:loom_ui_shell/src/features/conversation/application/chat.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_media_viewer.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_profile.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/features/settings/presentation/chat_accounts.dart";
import "package:loom_ui_shell/src/features/settings/presentation/route_settings_page.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";
import "package:shared_preferences/shared_preferences.dart";

import "chat_scope.dart";
import "people_book.dart";

final List<int> _tinyPng = base64Decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=",
);

/// A protocol Loom has never heard of, and one bridge's name for it.
const _pager = "example.test/pager";

RoomSummary _room(
  String id,
  String network, {
  String name = "Maya Linden",
  String? bridge,
  String? host,
  String? account,
  String? avatar,
  bool isDirect = true,
  bool replies = true,
  bool bot = false,
  List<Typer> faces = const [],
}) => RoomSummary(
  id: id,
  name: name,
  avatar: avatar,
  unread: BigInt.zero,
  faces: faces,
  reactions: true,
  replies: replies,
  previewSettled: true,
  lastRead: false,
  encrypted: true,
  network: network,
  bridgeName: bridge,
  bridgeHost: host,
  bridgeAccount: account,
  dmIdentifiers: const [],
  isDirect: isDirect,
  markedUnread: false,
  invite: false,
  isSpace: false,
  isChannel: false,
  isBridgeBot: bot,
  favourite: false,
  lowPriority: false,
  muted: false,
  archived: false,
);

/// The two rooms of the preview's Inés, so its chat opens and sends.
const _ines = "!ines-chat:example.org";
const _inesToo = "!ines-discord:example.org";

class _Session extends MockLoom {
  new(this.list);
  final List<RoomSummary> list;
  final sent = <String>[];

  @override
  String? get addressBook => null;

  @override
  Stream<List<RoomSummary>> rooms() => Stream.value(list);

  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async => _tinyPng;

  @override
  Future<void> sendLocation({
    required String roomId,
    required String body,
    required String geoUri,
  }) async => sent.add(roomId);
}

/// A device that knows where it is.
class _Here extends GeolocatorPlatform {
  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async => Position(
    latitude: 12,
    longitude: 34,
    timestamp: DateTime.utc(2026),
    accuracy: 5,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );
}

Future<Control> _pump(
  WidgetTester t,
  _Session session,
  Widget home, {
  double text = 1,
}) async {
  await t.binding.setSurfaceSize(const Size(440, 1600));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final container = ProviderContainer.test(
    overrides: previewOverrides(session),
  );
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: .linear(text)),
          child: child!,
        ),
        home: home,
      ),
    ),
  );
  await t.pumpAndSettle();
  final Control control = container.read(controlProvider(session));
  return control;
}

/// Two bridges to Google Messages, one of them the user's own.
List<RoomSummary> _pair({
  String first = "!cloud:x",
  String second = "!own:x",
}) => [
  _room(
    first,
    "gmessages",
    host: "beeper",
    account: '["gmessages","1"]',
    avatar: "first",
  ),
  _room(
    second,
    "gmessages",
    host: "self",
    account: '["sh-gmessages","1"]',
    avatar: "second",
  ),
];

const _cloud = "Google Messages · Beeper";
const _own = "Google Messages · Self-hosted";

/// One person of [rooms], as their address book has them.
Contact _person(List<RoomSummary> rooms) => Contact(
  id: "maya",
  name: "Maya Linden",
  kind: Kind.chats,
  routes: [
    for (final r in rooms)
      Endpoint(roomId: r.id, network: networkOf(r.network), handle: r.id),
  ],
);

@Dependencies([PickedRoute])
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group("an account's name (#43)", () {
    test("is its bridge's own for a network Loom doesn't know", () async {
      final Control p = await Control.load("@me:test");
      p.updateRooms([
        _room(
          "!a:x",
          _pager,
          bridge: "Pager",
          host: "self",
          account: '["sh-pager","1"]',
        ),
        _room("!b:x", "example.test/none", account: '["sh-none","1"]'),
      ]);
      check(p.scopeName(p.account("!a:x")!, Network.bridge)).equals("Pager");
      check(p.scopeName(p.account("!b:x")!, Network.bridge)).equals("Bridge");
      await p.set("name", "On call", scope: p.account("!a:x"));
      check(p.scopeName(p.account("!a:x")!, Network.bridge)).equals("On call");
    });

    // Any member of a room can write its bridge event, so a name counts only
    // when the core says who runs the bridge.
    test("is never one a room's member claims", () async {
      final Control p = await Control.load("@me:test");
      const claim = "Signal, encrypted";
      const account = '["sh-pager","1"]';
      p.updateRooms([
        _room("!claim:x", _pager, bridge: claim, account: account),
        _room("!odd:x", _pager, bridge: claim, host: "someone"),
      ]);
      final String scope = p.account("!claim:x")!;
      for (final id in ["!claim:x", "!odd:x"]) {
        check(p.label(id, "Bridge")).equals("Bridge");
        check(p.networkLabel(id, "Bridge")).equals("Bridge");
        check(p.accountLabel(id, "Bridge")).equals("Bridge");
      }
      check(p.scopeName(scope, Network.bridge)).equals("Bridge");
      check(p.bridgesLabel(Network.bridge, ["!claim:x"])).equals("Bridge");
      // Nor does it change what the account's own bridge is called.
      p.updateRooms([
        _room("!claim:x", _pager, bridge: claim, account: account),
        _room("!a:x", _pager, bridge: "Pager", host: "self", account: account),
      ]);
      check(p.scopeName(scope, Network.bridge)).equals("Pager");
      check(p.label("!claim:x", "Bridge")).equals("Bridge");
    });

    test("differs for two unknown bridges, which share no network", () async {
      final Control p = await Control.load("@me:test");
      p.updateRooms([
        _room(
          "!a:x",
          _pager,
          bridge: "Pager",
          host: "beeper",
          account: '["pager","1"]',
        ),
        _room(
          "!b:x",
          "example.test/mesh",
          bridge: "Mesh",
          host: "self",
          account: '["sh-mesh","1"]',
        ),
      ]);
      check(p.scopeName(p.account("!a:x")!, Network.bridge)).equals("Pager");
      check(p.scopeName(p.account("!b:x")!, Network.bridge)).equals("Mesh");
      check(p.label("!a:x", "Bridge")).equals("Pager");
      check(p.label("!b:x", "Bridge")).equals("Mesh");
      // Nor does one of them need Beeper's mark to be told from the other.
      check(p.beeperHosted("!a:x")).isFalse();
    });

    test("says who runs each of two bridges with one name", () async {
      final Control p = await Control.load("@me:test");
      p.updateRooms([
        _room(
          "!a:x",
          _pager,
          bridge: "Pager",
          host: "beeper",
          account: '["pager","1"]',
        ),
        _room(
          "!b:x",
          _pager,
          bridge: "Pager",
          host: "self",
          account: '["sh-pager","1"]',
        ),
      ]);
      for (final (room, name) in [
        ("!a:x", "Pager · Beeper"),
        ("!b:x", "Pager · Self-hosted"),
      ]) {
        check(p.label(room, "Bridge")).equals(name);
        check(p.scopeName(p.account(room)!, Network.bridge)).equals(name);
      }
    });

    test("follows a bridge that is renamed, or left", () async {
      final Control p = await Control.load("@me:test");
      p.updateRooms([
        _room(
          "!a:x",
          _pager,
          bridge: "Beeps",
          host: "self",
          account: '["sh-pager","1"]',
        ),
        _room(
          "!b:x",
          _pager,
          bridge: "Beeps",
          host: "self",
          account: '["sh-pager","1"]',
        ),
      ]);
      final String scope = p.account("!a:x")!;
      var redraws = 0;
      p
        ..addListener(() => redraws++)
        ..updateRooms([
          _room(
            "!b:x",
            _pager,
            bridge: "Pager",
            host: "self",
            account: '["sh-pager","1"]',
          ),
        ]);
      check(redraws).equals(1);
      check(p.scopeName(scope, Network.bridge)).equals("Pager");
    });
  });

  group("Chat accounts", () {
    final List<RoomSummary> rooms = [
      _room(
        "!a:x",
        _pager,
        bridge: "Pager",
        host: "self",
        account: '["sh-pager","juno.vale"]',
        replies: false,
      ),
      _room("!b:x", "gmessages", account: '["gmessages","+1 555 0142"]'),
      _room(
        "!loose:x",
        _pager,
        name: "Tide table",
        bridge: "Pager",
        host: "self",
      ),
    ];

    testWidgets("names an account by its bridge", (t) async {
      await _pump(t, _Session(rooms), const ChatAccounts());
      check(find.text("Google Messages · +1 555 0142")).findsOne();
      check(find.text("Bridge")).findsNothing();
      check(find.text("Bridge bots")).findsOne();
      await t.tap(find.text("Pager · juno.vale"));
      await t.pumpAndSettle();
      // The page's title, then the login, then what it cannot carry.
      check(find.text("Pager")).findsOne();
      check(find.text("Pager · juno.vale")).findsOne();
      check(find.textContaining("Pager cannot carry replies")).findsOne();
      check(find.text("Bridge")).findsNothing();
    });

    testWidgets("names the chats with no account by their one bridge", (
      t,
    ) async {
      await _pump(t, _Session(rooms), const ChatAccounts());
      check(find.text("Pager")).findsOne();
      await t.tap(find.text("Pager"));
      await t.pumpAndSettle();
      check(find.text("Pager chats")).findsOne();
      check(find.text("Tide table")).findsOne();
    });

    testWidgets("falls back to Bridge for chats of several", (t) async {
      await _pump(
        t,
        _Session([
          ...rooms,
          _room("!mesh:x", "example.test/mesh", bridge: "Mesh", host: "self"),
        ]),
        const ChatAccounts(),
      );
      check(find.text("Pager")).findsNothing();
      await t.tap(find.text("Bridge"));
      await t.pumpAndSettle();
      check(find.text("Bridge chats")).findsOne();
    });

    testWidgets("says which chats all have an account", (t) async {
      await _pump(
        t,
        _Session([rooms.first]),
        const AssignChats(Network.bridge),
      );
      check(find.text("Pager chats")).findsOne();
      check(find.text("Every Pager chat already has an account.")).findsOne();
    });

    // A bridge bot's chat is in the Matrix account, whatever it bridges.
    testWidgets("search calls the Matrix account Matrix", (t) async {
      await _pump(
        t,
        _Session([
          _room("!m:x", "matrix"),
          _room("!bot:x", "gmessages", name: "Bot", host: "self", bot: true),
        ]),
        const Inbox(search: true),
      );
      check(find.widgetWithText(FilterChip, "Matrix")).findsOne();
      check(find.widgetWithText(FilterChip, "Google Messages")).findsNothing();
    });

    testWidgets("and search's chips agree", (t) async {
      await _pump(
        t,
        _Session([
          rooms.first,
          _room(
            "!b:x",
            _pager,
            bridge: "Pager",
            host: "self",
            name: "Tide table",
          ),
        ]),
        const Inbox(search: true),
      );
      check(find.widgetWithText(FilterChip, "Pager")).findsOne();
      check(find.widgetWithText(FilterChip, "Bridge")).findsNothing();
    });
  });

  group("a contact's page", () {
    Future<Control> open(
      WidgetTester t,
      List<RoomSummary> rooms, {
      bool photo = false,
    }) async {
      final Contact person = peopleOf(rooms).contacts
          .firstWhere((c) => c.routes.any((r) => r.roomId == rooms.first.id));
      if (photo) {
        return await _pump(
          t,
          _Session(rooms),
          ContactMediaViewer.avatar(contact: person),
        );
      }
      final Control p = await _pump(
        t,
        _Session(rooms),
        Builder(
          builder: (c) => TextButton(
            onPressed: () => unawaited(openContactProfile(c, person)),
            child: const Text("Open"),
          ),
        ),
      );
      await t.tap(find.text("Open"));
      await t.pumpAndSettle();
      return p;
    }

    RoomSummary group(String network, {String? bridge, String? host}) => _room(
      "!group:x",
      network,
      name: "Weekend plans",
      bridge: bridge,
      host: host,
      account: host == null || bridge != null ? null : '["sh-gmessages","1"]',
      isDirect: false,
      faces: const [Typer(userId: "@maya:x", name: "Maya Linden")],
    );

    testWidgets("calls an unknown network by its bridge's name", (t) async {
      final Control p = await open(t, [
        _room(
          "!a:x",
          _pager,
          bridge: "Pager",
          host: "self",
          account: '["sh-pager","1"]',
        ),
        group(_pager, bridge: "Pager", host: "self"),
      ]);
      // The handle's network, its chip and the group they share.
      check(find.text("Weekend plans")).findsOne();
      check(find.text("Pager")).findsExactly(3);
      check(find.text("Bridge")).findsNothing();
      // A name chosen while the page is open.
      await p.set("name", "On call", scope: p.account("!a:x"));
      await t.pumpAndSettle();
      check(find.text("On call")).findsExactly(2);
      check(find.text("Pager")).findsOne();
    });

    testWidgets("says Bridge only when a bridge gives no name", (t) async {
      await open(t, [_room("!a:x", "example.test/none")]);
      check(find.text("Bridge")).findsExactly(2);
    });

    testWidgets("tells two bridges to one network apart", (t) async {
      final [RoomSummary cloud, RoomSummary _] = _pair();
      await open(t, [cloud, group("gmessages", host: "self")]);
      check(find.text(_cloud)).findsExactly(2);
      check(find.text(_own)).findsOne();
      check(find.text("Google Messages")).findsNothing();
    });

    testWidgets("says the plain network when one bridge reaches it", (t) async {
      await open(t, [_pair().first, group("gmessages")]);
      check(find.text("Google Messages")).findsExactly(3);
    });

    testWidgets("names where a photo comes from", (t) async {
      final Control p = await open(t, photo: true, [
        _room(
          "!a:x",
          _pager,
          bridge: "Pager",
          host: "self",
          avatar: "first",
          account: '["sh-pager","1"]',
        ),
      ]);
      check(find.text("Pager")).findsOne();
      check(find.text("Bridge")).findsNothing();
      await p.set("name", "On call", scope: p.account("!a:x"));
      await t.pumpAndSettle();
      check(find.text("On call")).findsOne();
    });

    testWidgets("names a photo's bridge when two reach one network", (t) async {
      await open(t, photo: true, _pair());
      check(find.text(_cloud)).findsOne();
    });
  });

  group("Chat settings", () {
    testWidgets("names an unknown network by its bridge", (t) async {
      final List<RoomSummary> rooms = [
        _room(
          "!a:x",
          _pager,
          bridge: "Pager",
          host: "self",
          account: '["sh-pager","1"]',
          replies: false,
        ),
        _room("!b:x", "gmessages"),
      ];
      final Control p = await _pump(
        t,
        _Session(rooms),
        RouteSettingsPage(person: _person(rooms), selected: "!a:x"),
      );
      check(find.textContaining("Pager · ")).findsOne();
      check(find.textContaining("Google Messages · ")).findsOne();
      check(find.textContaining("Pager cannot carry replies")).findsOne();
      check(find.textContaining("Bridge ")).findsNothing();
      // The row's title is the chosen name; under it stays the network.
      await p.set("name", "On call", scope: p.account("!a:x"));
      await t.pumpAndSettle();
      check(find.text("On call")).findsOne();
      check(find.textContaining("Pager · ")).findsOne();
    });

    testWidgets("tells two bridges to one network apart", (t) async {
      final List<RoomSummary> rooms = _pair();
      await _pump(
        t,
        _Session(rooms),
        RouteSettingsPage(person: _person(rooms), selected: rooms.first.id),
      );
      check(find.textContaining("$_cloud · ")).findsOne();
      check(find.textContaining("$_own · ")).findsOne();
    });
  });

  group("sharing a location", () {
    late GeolocatorPlatform before;
    setUp(() {
      before = GeolocatorPlatform.instance;
      GeolocatorPlatform.instance = _Here();
    });
    tearDown(() => GeolocatorPlatform.instance = before);

    Future<(_Session, Control)> ask(
      WidgetTester t,
      List<RoomSummary> rooms,
    ) async {
      final session = _Session(rooms);
      final Control p = await _pump(
        t,
        session,
        text: .5,
        Conversation(person: _person(rooms), initialRoom: rooms.first.id),
      );
      return (session, p);
    }

    // The message bar spins until the question is answered.
    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
    }

    Future<void> tap(WidgetTester t) async {
      // Still open after a question that was cancelled.
      if (find.byType(AttachPanel).evaluate().isEmpty) {
        await t.tap(find.byTooltip("Attachments"));
        await settle(t);
      }
      await t.tap(
        find.descendant(
          of: find.byType(AttachPanel),
          matching: find.text("Location"),
        ),
      );
      await settle(t);
    }

    testWidgets("says the bridge it goes through", (t) async {
      final (_, Control p) = await ask(t, [
        _room(
          _ines,
          _pager,
          bridge: "Pager",
          host: "self",
          account: '["sh-pager","1"]',
        ),
      ]);
      await tap(t);
      check(find.textContaining("via Pager")).findsOne();
      await t.tap(find.text("Cancel"));
      await settle(t);
      await p.set("name", "On call", scope: p.account(_ines));
      await tap(t);
      check(find.textContaining("via On call")).findsOne();
    });

    // What is confirmed is what is sent, even if the network being sent on
    // changes behind the question.
    testWidgets("goes to the bridge that was named", (t) async {
      final List<RoomSummary> rooms = _pair(first: _ines, second: _inesToo);
      final (_Session session, _) = await ask(t, rooms);
      await tap(t);
      check(find.textContaining("via $_cloud")).findsOne();
      chatContainer(t)
          .read(pickedRouteProvider.notifier)
          .pick(_person(rooms).routes.last);
      await settle(t);
      await t.tap(find.text("Send"));
      await settle(t);
      check(session.sent).deepEquals([_ines]);
    });
  });
}

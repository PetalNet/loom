import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/avatar.dart";
import "package:loom_ui_shell/src/components/network_mark.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/push/application/notice_policy.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

const _asListed = "as listed";

RoomSummary _room(
  String id, {
  String network = "matrix",
  String? partner,

  // The room's one other member, where its membership and this account's
  // list of direct chats agree: the partner unless a test says otherwise.
  String? member = _asListed,
  String name = "Wren",
  bool direct = true,
  bool bot = false,
  bool loomPeer = false,
}) => RoomSummary(
  id: id,
  name: name,
  unread: BigInt.zero,
  faces: const [],
  reactions: true,
  previewSettled: true,
  lastRead: false,
  encrypted: true,
  network: network,
  dmIdentifiers: const [],
  dmUser: partner,
  directMember: member == _asListed ? partner : member,
  isDirect: direct,
  markedUnread: false,
  invite: false,
  isSpace: false,
  isChannel: false,
  isBridgeBot: bot,
  favourite: false,
  lowPriority: false,
  muted: false,
  archived: false,
  loomPeer: loomPeer,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group("who gets a Beeper badge", () {
    test("someone whose address is on beeper.com, in a Matrix direct chat", () {
      check(matrixAppOf(_room("!a:x", partner: "@wren:beeper.com")))
          .equals(MatrixApp.beeper);
    });

    test("a discovered Loom peer wins over Beeper and plain Matrix", () {
      check(
        matrixAppOf(
          _room("!a:x", partner: "@wren:example.org", loomPeer: true),
        ),
      ).equals(MatrixApp.loom);
      check(
        matrixAppOf(
          _room("!b:x", partner: "@wren:beeper.com", loomPeer: true),
        ),
      ).equals(MatrixApp.loom);
      // Still requires a direct Matrix chat with a verified directMember.
      check(
        matrixAppOf(
          _room("!c:x", partner: "@wren:example.org", member: null, loomPeer: true),
        ),
      ).isNull();
      check(
        matrixAppOf(
          _room("!d:x", network: "signal", partner: "@wren:example.org", loomPeer: true),
        ),
      ).isNull();
    });

    test("only on the word of who is in the room, not who was listed", () {
      // The list of direct chats still names Wren, who left the room to
      // someone else, or whose room has more people in it: no one member
      // is vouched for.
      check(
        matrixAppOf(_room("!a:x", partner: "@wren:beeper.com", member: null)),
      ).isNull();
      check(
        matrixAppOf(
          _room(
            "!a:x",
            partner: "@wren:beeper.com",
            member: "@otto:example.org",
          ),
        ),
      ).isNull();
      // And the other way round: the member is what counts.
      check(
        matrixAppOf(
          _room(
            "!a:x",
            partner: "@otto:example.org",
            member: "@wren:beeper.com",
          ),
        ),
      ).equals(MatrixApp.beeper);
    });

    test("nobody on another server, however the address is dressed up", () {
      for (final String? partner in [
        "@wren:example.org",
        "@beeper.com:example.org",
        "@wren:beeper.com.example.org",
        "@wren:notbeeper.com",
        "@wren:beeper.com:8448",
        // A server name is taken to the letter.
        "@wren:Beeper.com",
        "@wren:beeper.com.",
        "@wren:beeper.com ",
        "@signal_41:beeper.local",
        "wren:beeper.com",
        null,
      ]) {
        check(
          because: "$partner",
          matrixAppOf(_room("!a:x", partner: partner)),
        ).isNull();
      }
    });

    test("only a person's own Matrix chat, never a bridge, bot or group", () {
      const partner = "@wren:beeper.com";
      check(matrixAppOf(_room("!a:x", network: "signal", partner: partner)))
          .isNull();
      check(matrixAppOf(_room("!a:x", partner: partner, bot: true))).isNull();
      check(matrixAppOf(_room("!a:x", partner: partner, direct: false)))
          .isNull();
      // A name is not evidence.
      check(
        matrixAppOf(
          _room("!a:x", partner: "@wren:example.org", name: "Beeper"),
        ),
      ).isNull();
    });
  });

  test("their Matrix chip says Beeper and wears Beeper's mark", () async {
    final Control p = await Control.load("@me:test");
    p.updateRooms([
      _room("!beeper:x", partner: "@wren:beeper.com"),
      _room("!plain:x", partner: "@otto:example.org"),
    ]);
    final String matrix = Network.matrix.label;
    check(p.label("!beeper:x", matrix)).equals("Beeper");
    check(p.mark("!beeper:x")).equals("app:beeper");
    check(p.label("!plain:x", matrix)).equals("Matrix");
    check(p.mark("!plain:x")).isEmpty();
    // The chat still belongs to the Matrix account.
    check(p.account("!beeper:x")).equals(p.account("!plain:x"));
    check(p.accountLabel("!beeper:x", matrix)).equals("Matrix");
  });

  test("a notification names only an account the user named", () async {
    final session = MockLoom();
    final Control p = await Control.load(session.userId());
    final RoomSummary beeper = _room("!beeper:x", partner: "@wren:beeper.com");
    final RoomSummary plain = _room("!plain:x", partner: "@otto:example.org");
    p.updateRooms([beeper, plain]);
    // Beeper is the chat's badge, not the account's name.
    for (final room in [beeper, plain]) {
      final NoticePolicy notice = await NoticePolicy.load(
        session,
        room.id,
        snapshot: p,
      );
      check(because: room.id, notice.preview).equals(NoticePreview.full);
      check(because: room.id, notice.label).isNull();
    }
    await p.set("name", "Home", scope: p.account(beeper.id));
    check((await NoticePolicy.load(session, beeper.id, snapshot: p)).label)
        .equals("Home");
  });

  test("a name and icon chosen for the Matrix account still win", () async {
    final Control p = await Control.load("@me:test");
    p.updateRooms([_room("!beeper:x", partner: "@wren:beeper.com")]);
    final String account = p.account("!beeper:x")!;
    await p.set("name", "Home", scope: account);
    await p.set("iconData", "emoji:🌿", scope: account);
    check(p.label("!beeper:x", Network.matrix.label)).equals("Home");
    check(p.mark("!beeper:x")).equals("emoji:🌿");
  });

  test("the badge follows the room list", () async {
    final Control p = await Control.load("@me:test");
    var redraws = 0;
    p
      ..addListener(() => redraws++)
      ..updateRooms([_room("!a:x", partner: "@wren:beeper.com")]);
    check(redraws).equals(1);
    p.updateRooms([_room("!a:x", partner: "@wren:beeper.com")]);
    check(redraws).equals(1);
    p.updateRooms([_room("!a:x", partner: "@wren:example.org")]);
    check(redraws).equals(2);
    check(p.mark("!a:x")).isEmpty();
  });

  testWidgets("the photo's badge is Beeper's, named for a screen reader", (
    t,
  ) async {
    final session = MockLoom();
    final container = ProviderContainer.test(
      overrides: previewOverrides(session),
    );
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Center(
            child: Avatar(
              Contact(
                id: "wren",
                name: "Wren",
                kind: Kind.chats,
                routes: [
                  Endpoint(
                    network: Network.matrix,
                    roomId: "!wren:x",
                    handle: "wren",
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final Finder mark = find.byWidgetPredicate(
      (w) => w is Mark && w.app == MatrixApp.beeper,
    );
    check(mark).findsNothing();
    container.read(controlProvider(session)).updateRooms([
      _room("!wren:x", partner: "@wren:beeper.com"),
    ]);
    await t.pumpAndSettle();
    check(mark).findsOne();
  });

  testWidgets("Beeper's mark is named for a screen reader", (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: Center(child: Mark(Network.matrix, app: MatrixApp.beeper)),
      ),
    );
    check(find.bySemanticsLabel("Beeper")).findsOne();
    check(find.bySemanticsLabel("Matrix")).findsNothing();
  });

  testWidgets("Loom's mark is named for a screen reader", (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: Center(child: Mark(Network.matrix, app: MatrixApp.loom)),
      ),
    );
    check(find.bySemanticsLabel("Loom")).findsOne();
    check(find.bySemanticsLabel("Matrix")).findsNothing();
  });

  test("Loom client discovery pushes mode changes to the session", () async {
    final session = _DiscoverySession();
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final control = Control(session.userId(), prefs, session: session);
    addTearDown(control.dispose);
    check(control.loomDiscovery).equals(LoomDiscovery.verified);
    check(session.modes).deepEquals(["verified"]);
    await control.set(loomDiscoveryKey, LoomDiscovery.off.name);
    check(control.loomDiscovery).equals(LoomDiscovery.off);
    check(session.modes).deepEquals(["verified", "off"]);
    await control.set(loomDiscoveryKey, LoomDiscovery.direct.name);
    check(control.loomDiscovery).equals(LoomDiscovery.direct);
    check(session.modes).deepEquals(["verified", "off", "direct"]);
  });
}

class _DiscoverySession extends MockLoom implements ClientDiscovery {
  final List<String> modes = [];

  @override
  Future<void> setLoomDiscovery(String mode) async {
    modes.add(mode);
  }
}

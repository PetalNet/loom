import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:shared_preferences/shared_preferences.dart";

import "people_book.dart";

RoomSummary _room(
  String id,
  String network, {
  String? host,
  String? account,
  String name = "Sam",
  bool bot = false,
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
  bridgeAccount: account,
  bridgeHost: host,
  dmIdentifiers: const [],
  isDirect: true,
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // #43: a Beeper cloud bridge and a self-hosted one both said
  // "Google Messages".
  test("two bridges to one network say who runs each", () async {
    final Control p = await Control.load("@me:test");
    p.updateRooms([
      _room("!a:x", "gmessages", host: "beeper", account: '["gmessages","1"]'),
      _room("!b:x", "gmessages", host: "self", account: '["sh-gmessages","1"]'),
      _room("!c:x", "whatsapp", host: "beeper", account: '["whatsapp","2"]'),
      _room("!d:x", "matrix"),
    ]);
    final String label = Network.messages.label;
    check(p.label("!a:x", label)).equals("Google Messages · Beeper");
    check(p.label("!b:x", label)).equals("Google Messages · Self-hosted");
    check(p.scopeName(p.account("!a:x")!, Network.messages))
        .equals("Google Messages · Beeper");
    check(p.scopeName(p.account("!b:x")!, Network.messages))
        .equals("Google Messages · Self-hosted");
    // One bridge needs no explaining.
    check(p.label("!c:x", Network.whatsapp.label)).equals("WhatsApp");
    check(p.scopeName(p.account("!c:x")!, Network.whatsapp)).equals("WhatsApp");
    check(p.label("!d:x", Network.matrix.label)).equals("Matrix");

    // A notification asks for a chosen name alone, and gets no stray host.
    check(p.accountLabel("!b:x", "")).isEmpty();

    // A name chosen for the account still wins.
    await p.set("name", "Work phone", scope: p.account("!b:x"));
    check(p.label("!b:x", label)).equals("Work phone");
    check(p.scopeName(p.account("!b:x")!, Network.messages))
        .equals("Work phone");
  });

  // #427: the two chats' marks are the same picture, so the Beeper-hosted
  // one carries Beeper's own; one bridge alone needs no explaining.
  test("Beeper's mark is for a network two bridges reach", () async {
    final Control p = await Control.load("@me:test");
    final RoomSummary cloud = _room(
      "!a:x",
      "gmessages",
      host: "beeper",
      account: '["gmessages","1"]',
    );
    p.updateRooms([
      cloud,
      _room("!b:x", "gmessages", host: "self", account: '["sh-gmessages","1"]'),
      _room("!c:x", "whatsapp", host: "beeper", account: '["whatsapp","2"]'),
      _room("!d:x", "matrix"),
    ]);
    check(p.beeperHosted("!a:x")).isTrue();
    check(p.beeperHosted("!b:x")).isFalse();
    check(p.beeperHosted("!c:x")).isFalse();
    check(p.beeperHosted("!d:x")).isFalse();
    check(p.beeperHosted("!nowhere:x")).isFalse();
    check(p.scopeBeeperHosted(p.account("!a:x")!)).isTrue();
    check(p.scopeBeeperHosted(p.account("!b:x")!)).isFalse();
    check(p.scopeBeeperHosted(p.account("!c:x")!)).isFalse();
    // The self-hosted bridge is removed: the mark goes with the label.
    p.updateRooms([cloud]);
    check(p.beeperHosted("!a:x")).isFalse();
    check(p.scopeBeeperHosted(p.account("!a:x")!)).isFalse();
  });

  // What a room calls itself or its bridge is no say in who hosts it: only
  // the core's `bridgeHost` is.
  test("a name that says Beeper earns no Beeper mark", () async {
    final Control p = await Control.load("@me:test");
    p.updateRooms([
      _room("!a:x", "gmessages", name: "Beeper", account: '["beeper","1"]'),
      _room("!b:x", "gmessages", host: "self", account: '["sh-gmessages","1"]'),
      _room("!c:x", "gmessages", host: "local", name: "Hosted by Beeper"),
    ]);
    check(p.beeperHosted("!a:x")).isFalse();
    check(p.beeperHosted("!c:x")).isFalse();
    check(p.scopeBeeperHosted(p.account("!a:x")!)).isFalse();
  });

  test("the plain name returns when only one bridge is left", () async {
    final Control p = await Control.load("@me:test");
    var redraws = 0;
    p.addListener(() => redraws++);
    final RoomSummary cloud = _room("!a:x", "gmessages", host: "beeper");
    p.updateRooms([cloud, _room("!b:x", "gmessages", host: "local")]);
    check(p.label("!b:x", "Google Messages"))
        .equals("Google Messages · On-device");
    check(redraws).equals(1);
    p.updateRooms([cloud, _room("!b:x", "whatsapp", host: "local")]);
    check(p.label("!a:x", "Google Messages")).equals("Google Messages");
    check(redraws).equals(2);
    // A management chat alone doesn't make its network look shared.
    p.updateRooms([_room("!e:x", "gmessages", host: "self", bot: true)]);
    check(p.label("!a:x", "Google Messages")).equals("Google Messages");
  });

  test("a bridge that is removed stops counting", () async {
    final Control p = await Control.load("@me:test");
    final RoomSummary cloud = _room("!a:x", "gmessages", host: "beeper");
    p.updateRooms([cloud, _room("!b:x", "gmessages", host: "self")]);
    check(p.label("!a:x", "Google Messages"))
        .equals("Google Messages · Beeper");
    var redraws = 0;
    p
      ..addListener(() => redraws++)
      // The self-hosted bridge is deleted and its rooms are left.
      ..updateRooms([cloud]);
    check(p.label("!a:x", "Google Messages")).equals("Google Messages");
    check(redraws).equals(1);
  });

  test("two bridges with one host go by their own names", () async {
    final Control p = await Control.load("@me:test");
    p.updateRooms([
      _room("!a:x", "gmessages", host: "self", account: '["sh-gmessages","1"]'),
      _room(
        "!b:x",
        "gmessages",
        host: "self",
        account: '["sh-gmessages2","7"]',
      ),
      // The same bridge again, in a room that names no account.
      _room("!c:x", "gmessages", host: "self"),
      _room("!d:x", "whatsapp", host: "self", account: '["sh-whatsapp","2"]'),
    ]);
    const label = "Google Messages";
    check(p.label("!a:x", label))
        .equals("Google Messages · Self-hosted (sh-gmessages)");
    check(p.label("!b:x", label))
        .equals("Google Messages · Self-hosted (sh-gmessages2)");
    check(p.label("!c:x", label)).equals("Google Messages · Self-hosted");
    check(p.scopeName(p.account("!b:x")!, Network.messages))
        .equals("Google Messages · Self-hosted (sh-gmessages2)");
    check(p.label("!d:x", "WhatsApp")).equals("WhatsApp");
    // One bridge with two logins is still one bridge.
    p.updateRooms([
      _room("!a:x", "gmessages", host: "self", account: '["sh-gmessages","1"]'),
      _room("!b:x", "gmessages", host: "self", account: '["sh-gmessages","7"]'),
    ]);
    check(p.label("!b:x", label)).equals("Google Messages");
  });

  // A management chat has no bridge account. It was listed under
  // "Unassigned chats" once the core named the network its bot bridges.
  test("a bridge bot's chat stays in the Matrix account", () async {
    final Control p = await Control.load("@me:test");
    p.updateRooms([
      _room("!a:x", "whatsapp", name: "WhatsApp bridge bot", bot: true),
      _room("!b:x", "gmessages", host: "self", bot: true),
      _room("!c:x", "gmessages", host: "beeper"),
      // It says which bridge its bot is, and no login.
      _room(
        "!d:x",
        "gmessages",
        host: "self",
        bot: true,
        account: '["sh-gmessages2"]',
      ),
    ]);
    check(p.account("!a:x")).equals("account:matrix:home");
    check(p.account("!b:x")).equals("account:matrix:home");
    check(p.account("!d:x")).equals("account:matrix:home");
    check(p.service("!a:x")).equals("matrix");
    check(p.scopeNetwork("account:matrix:home")).equals(Network.matrix);
    // A portal that names no account is still one to assign.
    check(p.account("!c:x")).isNull();
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(
      prefs.getString(
        prefs.getKeys().singleWhere((k) => k.endsWith(".registry")),
      )!,
    ) as Map;
    check(saved["!a:x"] as List).deepEquals(["matrix", "account:matrix:home"]);
  });

  test("a bridge bot's chat is named for the network it bridges", () {
    List<String> names(List<RoomSummary> rooms) => [
      for (final c in peopleOf(rooms).contacts) c.name,
    ];
    check(
      names([
        _room("!a:x", "whatsapp", name: "WhatsApp bridge bot", bot: true),
        _room("!b:x", "gmessages", name: "sh-gmessagesbot", bot: true),
        // Loom can't name this one, so the bot's name stays.
        _room("!c:x", "mystery", name: "Mystery bridge bot", bot: true),
        _room("!d:x", "matrix", name: "Helper bot", bot: true),
        _room("!e:x", "whatsapp", host: "beeper"),
      ]),
    ).deepEquals([
      "WhatsApp bridge",
      "Google Messages bridge",
      "Mystery bridge bot",
      "Helper bot",
      "Sam",
    ]);
    // Two bridges for one network: each chat says whose it is.
    check(
      names([
        _room("!a:x", "gmessages", host: "beeper", bot: true),
        _room("!b:x", "gmessages", host: "self", bot: true),
        _room("!c:x", "signal", host: "self", bot: true),
      ]),
    ).deepEquals([
      "Google Messages bridge · Beeper",
      "Google Messages bridge · Self-hosted",
      "Signal bridge",
    ]);
    // Two of them with one host (#102): the bridge's own name tells them
    // apart, as it does their chats.
    check(
      names([
        _room("!a:x", "gmessages", host: "beeper", bot: true),
        _room(
          "!b:x",
          "gmessages",
          host: "self",
          bot: true,
          account: '["sh-gmessages"]',
        ),
        _room(
          "!c:x",
          "gmessages",
          host: "self",
          bot: true,
          account: '["sh-gmessages2"]',
        ),
      ]),
    ).deepEquals([
      "Google Messages bridge · Beeper",
      "Google Messages bridge · Self-hosted (sh-gmessages)",
      "Google Messages bridge · Self-hosted (sh-gmessages2)",
    ]);
    // Two chats with one bot are one bridge.
    check(
      names([
        for (final id in ["!a:x", "!b:x"])
          _room(
            id,
            "gmessages",
            host: "self",
            bot: true,
            account: '["sh-gmessages2"]',
          ),
      ]),
    ).deepEquals(["Google Messages bridge", "Google Messages bridge"]);
  });
}

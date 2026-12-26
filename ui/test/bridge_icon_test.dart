import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/avatar.dart";
import "package:loom_ui_shell/src/components/network_mark.dart";
import "package:loom_ui_shell/src/components/photo.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

RoomSummary _room(
  String network, {
  String? name,
  String? icon,
  String? host,
  String? account,
  String? login,
  String? id,
}) => RoomSummary(
  id: id ?? "!$network:server",
  name: "Sam",
  unread: BigInt.zero,
  faces: const [],
  reactions: true,
  previewSettled: true,
  lastRead: false,
  encrypted: true,
  network: network,
  bridgeName: name,
  bridgeIcon: icon,
  bridgeHost: host,
  bridgeAccount: account,
  loginNetwork: login,
  dmIdentifiers: const [],
  isDirect: true,
  markedUnread: false,
  invite: false,
  isSpace: false,
  isChannel: false,
  isBridgeBot: false,
  favourite: false,
  lowPriority: false,
  muted: false,
  archived: false,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    "only networks without a logo take the bridge's name and icon",
    () async {
      final Control p = await Control.load("@me:test");
      p.updateRooms([
        _room("pager", name: "Pager", icon: "a", host: "self"),
        _room("twilio", name: "Twilio bridge", icon: "b", host: "self"),
        _room("instagramgo", name: "Insta", icon: "c"),
        _room("mystery"),
      ]);
      check(p.mark("!pager:server")).equals("media:a");
      check(p.label("!pager:server", Network.bridge.label)).equals("Pager");
      check(p.mark("!twilio:server")).equals("media:b");
      check(p.label("!twilio:server", Network.twilio.label)).equals("Twilio");
      check(p.mark("!instagramgo:server")).isEmpty();
      check(p.label("!instagramgo:server", Network.instagram.label))
          .equals("Instagram");
      check(p.mark("!mystery:server")).isEmpty();
      check(p.label("!mystery:server", Network.bridge.label)).equals("Bridge");
    },
  );

  // Any member can write the bridge event an icon comes from, and could
  // choose another network's logo.
  test("an icon is shown only when the account's own bridge gave it", () async {
    final Control p = await Control.load("@me:test");
    p.updateRooms([
      _room("pager", icon: "claim", account: "1"),
      _room("twilio", icon: "claim"),
      _room("signal", icon: "claim"),
    ]);
    for (final n in ["pager", "twilio", "signal"]) {
      check(because: n, p.mark("!$n:server")).isEmpty();
    }
    final String scope = p.account("!pager:server")!;
    check(p.scopeMark(scope)).isEmpty();
    // Nor does it stand for the account beside the bridge's own.
    p.updateRooms([
      _room("pager", icon: "claim", account: "1"),
      _room("pager", id: "!own:server", icon: "a", host: "self", account: "1"),
    ]);
    check(p.scopeMark(scope)).equals("media:a");
  });

  test("an icon and name chosen for the account win", () async {
    final Control p = await Control.load("@me:test");
    p.updateRooms([
      _room("pager", name: "Pager", icon: "a", host: "self", account: "1"),
    ]);
    final String account = p.account("!pager:server")!;
    check(p.scopeMark(account)).equals("media:a");
    await p.set("iconData", "emoji:🌿", scope: account);
    await p.set("name", "Family", scope: account);
    check(p.mark("!pager:server")).equals("emoji:🌿");
    check(p.scopeMark(account)).equals("emoji:🌿");
    check(p.label("!pager:server", Network.bridge.label)).equals("Family");
    // Notifications draw only chosen icons, never a media source.
    await p.set("iconData", null, scope: account);
    check(p.icon("!pager:server")).isNull();
  });

  test(
    "an account keeps its name and icon when Loom learns its network",
    () async {
      // Saved by a version that knew Zalo only as a "Bridge".
      final prefix =
          "loom.controls.${base64Url.encode(utf8.encode("@me:test"))}.";
      SharedPreferences.setMockInitialValues({
        "${prefix}registry": jsonEncode({
          "!zalo:server": ["bridge", "account:bridge:1"],
          "!aunt:server": ["bridge", ""],
          "!mystery:server": ["bridge", "account:bridge:2"],
        }),
        "${prefix}account:bridge:1": jsonEncode({
          "name": "Family",
          "iconData": "emoji:🌿",
        }),
        "${prefix}account:bridge:2": jsonEncode({"name": "Work"}),
        "${prefix}room:!aunt:server": jsonEncode({
          "assignment": "account:bridge:1",
        }),
      });
      final Control p = await Control.load("@me:test");
      p.updateRooms([
        _room("zalo", id: "!aunt:server"),
        _room("zalo", host: "self", account: "1"),
        _room("mystery", host: "self", account: "2"),
      ]);
      check(p.account("!zalo:server")).equals("account:zalo:1");
      check(p.label("!zalo:server", Network.zalo.label)).equals("Family");
      check(p.mark("!zalo:server")).equals("emoji:🌿");
      // The chat assigned to it by hand follows.
      check(p.account("!aunt:server")).equals("account:zalo:1");
      check(p.label("!aunt:server", Network.zalo.label)).equals("Family");
      // A bridge Loom still can't name is left alone.
      check(p.account("!mystery:server")).equals("account:bridge:2");
      check(p.savedAccounts)
          .unorderedEquals(["account:zalo:1", "account:bridge:2"]);

      // And it is saved that way.
      final Control again = await Control.load("@me:test");
      again.updateRooms([_room("zalo", account: "1")]);
      check(again.label("!zalo:server", Network.zalo.label)).equals("Family");
      check(again.savedAccounts)
          .unorderedEquals(["account:zalo:1", "account:bridge:2"]);
    },
  );

  // Whoever may write state in a room can claim one network, then another.
  test("a room nobody vouches for never moves an account's settings", () async {
    const id = '["whatsapp","1"]';
    const real = "account:whatsapp:$id";
    const bogus = "account:bridge:$id";
    final Control p = await Control.load("@me:test");
    p.updateRooms([
      _room("whatsapp", host: "beeper", account: id),
      _room("whatsapp", id: "!evil:x", account: id),
    ]);
    await p.set("name", "Family", scope: real);
    await p.set("iconData", "emoji:🌿", scope: real);
    p
      ..updateRooms([
        _room("whatsapp", host: "beeper", account: id),
        _room("pager", id: "!evil:x", account: id),
      ])
      ..observe(_room("pager", id: "!evil:x", account: id));
    check(p.savedAccounts).deepEquals([real]);
    check(p.label("!whatsapp:server", "WhatsApp")).equals("Family");
    check(p.scopeMark(real)).equals("emoji:🌿");
    final Control again = await Control.load("@me:test");
    check(again.scopeName(real, Network.whatsapp)).equals("Family");
    check(again.savedAccounts).deepEquals([real]);

    // What such a room moved in an earlier version comes back.
    SharedPreferences.setMockInitialValues({
      "loom.controls.${base64Url.encode(utf8.encode("@me:test"))}.$bogus":
          jsonEncode({"name": "Family"}),
    });
    final Control moved = await Control.load("@me:test");
    moved.updateRooms([_room("whatsapp", host: "beeper", account: id)]);
    check(moved.scopeName(real, Network.whatsapp)).equals("Family");
    check(moved.savedAccounts).deepEquals([real]);
  });

  test("settings follow a renamed account once its bridge is known", () async {
    const id = '["sh-zalo","1"]';
    final Control p = await Control.load("@me:test");
    p.updateRooms([_room("mystery", id: "!a:x", host: "self", account: id)]);
    await p.set("name", "Family", scope: p.account("!a:x"));
    // A list saved before the bridge was known comes first.
    p.updateRooms([_room("zalo", id: "!a:x", account: id)]);
    check(p.savedAccounts).deepEquals(["account:bridge:$id"]);
    p.updateRooms([_room("zalo", id: "!a:x", host: "self", account: id)]);
    check(p.savedAccounts).deepEquals(["account:zalo:$id"]);
    check(p.label("!a:x", "Zalo")).equals("Family");
  });

  test("they follow one whose own bridge names its network, though nothing "
      "says who runs it", () async {
    const id = '["sh-zalo","1"]';
    final Control p = await Control.load("@me:test");
    p.updateRooms([
      _room("mystery", id: "!a:x", account: id, login: "mystery"),
    ]);
    await p.set("name", "Family", scope: p.account("!a:x"));
    // Someone else in the room says it is another network's.
    p.updateRooms([_room("whatsapp", id: "!a:x", account: id, login: "zalo")]);
    check(p.savedAccounts).deepEquals(["account:bridge:$id"]);
    p.updateRooms([_room("zalo", id: "!a:x", account: id, login: "zalo")]);
    check(p.savedAccounts).deepEquals(["account:zalo:$id"]);
    check(p.label("!a:x", "Zalo")).equals("Family");
  });

  testWidgets(
    "the badge shows the bridge's icon, and the generic mark until it "
    "loads",
    (t) async {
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
                  id: "sam",
                  name: "Sam",
                  kind: Kind.chats,
                  routes: [
                    Endpoint(
                      network: Network.bridge,
                      roomId: "!pager:server",
                      handle: "sam",
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final Finder generic = find.byWidgetPredicate(
        (w) => w is Mark && w.net == Network.bridge,
      );
      final Finder icon = find.descendant(
        of: find.byType(MatrixPhoto),
        matching: find.byType(Image),
      );
      check(generic).findsOne();
      check(icon).findsNothing();

      container.read(controlProvider(session)).updateRooms([
        _room("pager", name: "Pager", icon: "brick", host: "self"),
      ]);
      await t.pump();
      check(find.byType(MatrixPhoto)).findsOne();
      check(generic).findsOne();
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await t.pumpAndSettle();
      check(icon).findsOne();
      check(generic).findsNothing();
    },
  );
}

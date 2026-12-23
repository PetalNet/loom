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
  String? account,
}) => RoomSummary(
  id: "!$network:server",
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
  bridgeAccount: account,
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
      final p = await Control.load("@me:test");
      p.updateRooms([
        _room("pager", name: "Pager", icon: "a"),
        _room("twilio", name: "Twilio bridge", icon: "b"),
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

  test("an icon and name chosen for the account win", () async {
    final p = await Control.load("@me:test");
    p.updateRooms([_room("pager", name: "Pager", icon: "a", account: "1")]);
    final account = p.account("!pager:server")!;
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
              child: Avatar((
                id: "sam",
                name: "Sam",
                kind: Kind.chats,
                routes: [
                  (
                    network: Network.bridge,
                    roomId: "!pager:server",
                    handle: "sam",
                  ),
                ],
              )),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final generic = find.byWidgetPredicate(
        (w) => w is Mark && w.net == Network.bridge,
      );
      final icon = find.descendant(
        of: find.byType(MatrixPhoto),
        matching: find.byType(Image),
      );
      check(generic).findsOne();
      check(icon).findsNothing();

      container.read(controlProvider(session)).updateRooms([
        _room("pager", name: "Pager", icon: "brick"),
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

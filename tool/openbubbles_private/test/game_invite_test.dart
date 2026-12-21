import "package:flutter_test/flutter_test.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_engine_generated.dart"
    as native;
import "package:loom_openbubbles_private/game_invite.dart";

native.ExtensionApp invite({
  String bundle = "com.apple.messages.MSMessageExtensionBalloonPlugin:EWFNLB79LQ:com.gamerdelights.gamepigeon.ext",
  int id = 1124197642,
  String url = "data:opaque",
  String session = "test",
}) => native.ExtensionApp(
  name: "untrusted display name",
  bundleId: bundle,
  appId: id,
  balloon: native.Balloon(
    url: url,
    session: session,
    isLive: true,
    ldText: "untrusted caption",
  ),
);

void main() {
  test(
    "matches both extension identifiers and retains only inert game state",
    () {
      expect(gameInvite(invite()), {
        "session": "test",
        "url": "data:opaque",
        "isLive": true,
      });
      expect(gameInvite(null), isNull);
      expect(gameInvite(invite(bundle: "other")), isNull);
      expect(gameInvite(invite(id: 123)), isNull);
      expect(gameInvite(invite(session: "x" * 129)), isNull);
      expect(gameInvite(invite(url: "x" * 8193)), isNull);
      expect(gameInvite(invite(url: "")), isNull);
    },
  );
}

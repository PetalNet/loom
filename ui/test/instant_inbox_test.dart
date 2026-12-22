import "dart:convert";
import "dart:io";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/providers.dart";
import "package:loom_ui_shell/src/features/session/data/live_session.dart";
import "package:loom_ui_shell/src/features/session/data/saved_identity.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  const user = "@sam:example.org";
  test(
    "absent, malformed and incomplete native records do not select a cache",
    () async {
      final dir = await Directory.systemTemp.createTemp("loom-identity-");
      addTearDown(() => dir.delete(recursive: true));
      final file = File("${dir.path}/session.json");
      check(await hasSavedSession(dir.path)).isFalse();
      check(await readSavedIdentity(dir.path)).isNull();
      for (final raw in [
        "{",
        "{}",
        jsonEncode({"user_id": user, "device_id": "phone"}),
      ]) {
        await file.writeAsString(raw);
        check(await hasSavedSession(dir.path)).isTrue();
        check(await readSavedIdentity(dir.path)).isNull();
      }
      await file.writeAsString(
        jsonEncode({
          "user_id": user,
          "device_id": "phone",
          "homeserver": "https://example.org",
          "access_token": "fixture",
        }),
      );
      check(await readSavedIdentity(dir.path))
          .equals((user: user, device: "phone"));
    },
  );

  test(
    "offline launch reads only this user's rooms before sync or native restore",
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await PrefsStorage(prefs).write(
        "rooms.$user",
        jsonEncode([
          {
            "id": "!one:example.org",
            "name": "Weekend",
            "unread": 1,
            "e2ee": true,
            "body": "hello",
            "ts": 1000,
            "dm": true,
          },
        ]),
        offlineCache,
      );
      var calls = 0;
      final session = LiveSession.restoring(user, "phone", () async {
        calls++;
        return null;
      });
      final other = LiveSession.restoring(
        "@another:example.org",
        "other",
        () async => null,
      );
      final container = ProviderContainer.test(
        overrides: [
          deviceSettingsProvider.overrideWithValue(prefs),
          accountProvider.overrideWithBuild((_, _) async => session),
        ],
      );
      final inbox = container.listen(inboxRowsProvider(session), (_, _) {});
      final stale = container.listen(inboxRowsProvider(other), (_, _) {});
      await container.pump();
      check(inbox.read().requireValue.single.contact.name).equals("Weekend");
      check(stale.read().hasValue).isFalse();
      check(calls).equals(0);
    },
  );

  test(
    "restore starts once after paint and rejects a vanished account",
    () async {
      var calls = 0;
      final s = LiveSession.restoring(user, "phone", () async {
        calls++;
        return null;
      });
      check(calls).equals(0);
      s
        ..resumeAfterPaint()
        ..resumeAfterPaint();
      await check(s.ready).throws<StateError>();
      check(calls).equals(1);
    },
  );
}

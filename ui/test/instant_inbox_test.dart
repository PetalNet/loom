import "dart:convert";
import "dart:io";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/inbox/application/inbox_rows.dart";
import "package:loom_ui_shell/src/features/inbox/data/room_list.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/data/live_session.dart";
import "package:loom_ui_shell/src/features/session/data/saved_identity.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const user = "@sam:example.org";
  test(
    "absent, malformed and incomplete native records do not select a cache",
    () async {
      final Directory dir = await Directory.systemTemp.createTemp(
        "loom-identity-",
      );
      addTearDown(() => dir.delete(recursive: true));
      final file = File("${dir.path}/session.json");
      check(await hasSavedSession(dir.path)).isFalse();
      check(await readSavedIdentity(dir.path)).isNull();
      for (final String raw in [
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
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await PrefsStorage(prefs).write(
        roomCacheKey(user),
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
      final ProviderSubscription<AsyncValue<IList<ThreadRow>>> inbox = container
          .listen(inboxRowsProvider(session), (_, _) {});
      final ProviderSubscription<AsyncValue<IList<ThreadRow>>> stale = container
          .listen(inboxRowsProvider(other), (_, _) {});
      await container.pump();
      check(inbox.read().requireValue.single.contact.name).equals("Weekend");
      check(stale.read().hasValue).isFalse();
      check(calls).equals(0);
    },
  );

  test("a saved room list is marked as saved, and one from before the "
      "key had a version is not read", () async {
    Map<String, Object?> row(String id, String name) => {
      "id": id,
      "name": name,
      "unread": 0,
      "e2ee": true,
      "net": "signal",
      "host": "local",
      "dm": true,
    };
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    // An older build wrote this, and called the room's bridge the user's
    // own on the shape of its ID.
    await PrefsStorage(prefs).write(
      "rooms.$user",
      jsonEncode([row("!old:ba_x.local-signal.localhost", "Before")]),
      offlineCache,
    );
    Future<(IList<RoomSummary>?, bool)> launch() async {
      final session = LiveSession.restoring(user, "phone", () async => null);
      final container = ProviderContainer.test(
        overrides: [
          deviceSettingsProvider.overrideWithValue(prefs),
          accountProvider.overrideWithBuild((_, _) async => session),
        ],
      );
      final ProviderSubscription<AsyncValue<IList<RoomSummary>>> rooms =
          container.listen(roomListProvider(session), (_, _) {});
      final ProviderSubscription<bool> saved = container.listen(
        roomsFromCacheProvider(session),
        (_, _) {},
      );
      await container.pump();
      await pumpEventQueue();
      return (rooms.read().value, saved.read());
    }

    check(await launch()).equals((null, false));
    check(PrefsStorage(prefs).read("rooms.$user")).isNull();

    await PrefsStorage(prefs).write(
      roomCacheKey(user),
      jsonEncode([row("!new:beeper.local", "After")]),
      offlineCache,
    );
    final (IList<RoomSummary>? rooms, bool saved) = await launch();
    check(rooms!.single.name).equals("After");
    check(saved).isTrue();
  });

  test(
    "an account filter isolates cached previews, counts and actions",
    () async {
      SharedPreferences.setMockInitialValues({});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await PrefsStorage(prefs).write(
        roomCacheKey(user),
        jsonEncode([
          for (final work in [false, true])
            {
              "id": work ? "!work" : "!personal",
              "name": work ? "Colleague" : "Friend",
              "net": work ? "discord" : "signal",
              "account": work ? "work" : "personal",
              "ids": ["tel:+14155550100"],
              "unread": work ? 1 : 8,
              "e2ee": true,
              "body": work ? "Meeting" : "Dinner",
              "ts": work ? 1000 : 2000,
              "dm": true,
              "fav": !work,
              "mute": work,
            },
        ]),
        offlineCache,
      );
      final session = LiveSession.restoring(user, "phone", () async => null);
      final container = ProviderContainer.test(
        overrides: [
          deviceSettingsProvider.overrideWithValue(prefs),
          accountProvider.overrideWithBuild((_, _) async => session),
        ],
      );
      final ProviderSubscription<AsyncValue<IList<ThreadRow>>> all = container
          .listen(inboxRowsProvider(session), (_, _) {});
      final ProviderSubscription<AsyncValue<IList<ThreadRow>>> work = container
          .listen(
            inboxRowsProvider(session, account: "account:discord:work"),
            (_, _) {},
          );
      await container.pump();
      // Cross-account chats are distinct until the user combines them.
      final IList<ThreadRow> separate = all.read().requireValue;
      check(separate).length.equals(2);
      await container
          .read(addressBookProvider(session))
          .link(
            separate.singleWhere((r) => r.latest.roomId == "!personal").contact,
            separate.singleWhere((r) => r.latest.roomId == "!work").contact,
          );
      await container.pump();
      check(all.read().requireValue.single.unread).equals(9);
      final ThreadRow row = work.read().requireValue.single;
      check(row.latest.body).equals("Meeting");
      // Filtering narrows the route without replacing the person's identity.
      final Contact person = all.read().requireValue.single.contact;
      check(row.contact.id).equals(person.id);
      check(row.contact.name).equals(person.name);
      check(person.name).equals("Friend");
      check(row.contact.routes.single.roomId).equals("!work");
      check(row.unread).equals(1);
      check(row.pinned).isFalse();
      check(row.muted).isTrue();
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

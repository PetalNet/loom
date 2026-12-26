import "dart:async";
import "dart:convert";

import "package:checks/checks.dart";
import "package:crypto/crypto.dart";
import "package:flutter/foundation.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/composer/application/room_drafts.dart";
import "package:loom_ui_shell/src/features/media/data/media_drafts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/rooms.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/backup.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:shared_preferences/shared_preferences.dart";

import "imessage_fake.dart";

BackupChat _chat(String id, String title, List<BackupMessage> messages) =>
    BackupChat(id: id, title: title, messages: messages);

BackupMessage _saved(
  String id,
  String text, {
  bool mine = false,
  bool files = false,
  String? replyTo,
}) => BackupMessage(
  id: id,
  sender: "Robin",
  text: text,
  mine: mine,
  time: DateTime.fromMillisecondsSinceEpoch(5000),
  hasAttachments: files,
  replyTo: replyTo,
);

/// What carries iMessage's news to the core and its questions back. No
/// worker, server or Apple is behind any of it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ApplePhone phone;
  late DeviceLoom core;
  late OpenBubblesNetwork network;
  late SharedPreferences store;
  late Control prefs;
  late ImessageRooms rooms;
  final String room = localRoomId(robin, login);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
    phone = ApplePhone();
    core = DeviceLoom();
    network = OpenBubblesNetwork();
    addTearDown(network.dispose);
    prefs = Control(core.userId(), store);
    addTearDown(prefs.dispose);
  });

  /// Has the chats kept as the app starts, with [backup] saved on the phone.
  Future<void> start([Backup? backup]) async {
    await network.loadHistory();
    network.backup = backup;
    rooms = ImessageRooms(core, core, network, prefs);
    addTearDown(rooms.dispose);
    await rooms.start();
    await pumpEventQueue();
  }

  Future<void> hear([String type = "poll"]) async {
    await network.request(type);
    await pumpEventQueue();
  }

  group("news", () {
    test("opens the chats first, and is told in the order it came", () async {
      final open = Completer<void>();
      core.opening = open.future;
      await start();
      phone.rows = [appleRow("one", "Tea?")];
      await hear("restore");
      phone.rows = [appleRow("two", "Or coffee?")];
      await hear();
      check(core.asked).deepEquals(["open"]);
      open.complete();
      await pumpEventQueue();
      check(core.asked.take(3)).deepEquals(["open", "news", "news"]);
      check(core.key!).deepEquals(List.filled(32, 7));
      check([
        for (final news in core.news)
          for (final Object? row in news["messages"]! as List)
            (row! as Map)["id"],
      ]).deepEquals(["one", "two"]);
      check(core.news.first["connected"]).equals(true);
      check(core.news.first["historyScope"]).equals(login);
    });

    test("opens nothing where there is no iMessage", () async {
      phone.connected = false;
      await start();
      await hear("restore");
      check(core.asked).isEmpty();
    });

    test("of the latest messages waits for all of them", () async {
      await start();
      phone
        ..all = false
        ..rows = [appleRow("two", "Or coffee?", time: 2000)];
      await hear();
      check(core.news.last["messages"]! as List).isEmpty();
      phone.rows = [
        appleRow("one", "Tea?"),
        appleRow("two", "Or coffee?", time: 2000),
      ];
      await hear("restore");
      check(core.news.last["messages"]! as List).length.equals(2);
      phone.rows = [appleRow("three", "Anyone?", time: 3000)];
      await hear();
      check(core.news.last["messages"]! as List).length.equals(1);
    });

    test("isn't needed to read what an earlier run saved", () async {
      phone.saved = true;
      await start();
      check(core.asked).deepEquals(["open"]);
      check(phone.asked).deepEquals(["repeat"]);
    });

    test("says when the connection goes, and who is typing", () async {
      phone.typing = [
        {"sender": robin.sender, "peer": robin.peer},
      ];
      await start();
      await hear("restore");
      check(core.news.last["typing"]! as List).length.equals(1);
      phone
        ..connected = false
        ..typing = [];
      await hear("stop");
      check(core.news.last["connected"]).equals(false);
      check(core.news.last["messages"]! as List).isEmpty();
    });

    test("finds in the backup what a reply answers", () async {
      await start(
        Backup(
          skipped: 0,
          chats: [
            _chat("one", "Robin", [
              _saved("ASKED", "Tea?"),
              _saved("LOST", "Yes", replyTo: "ASKED"),
              _saved("KNOWN", "No", replyTo: "ASKED"),
            ]),
          ],
        ),
      );
      phone.rows = [
        appleRow("lost", "Yes"),
        appleRow("known", "No", replyTo: "other"),
        appleRow("none", "Hello"),
      ];
      await hear("restore");
      final Wire news = core.news.lastWhere((n) => n["archives"] == null);
      check([
        for (final Object? row in news["messages"]! as List)
          (row! as Map)["replyTo"],
      ]).deepEquals(["asked", "other", null]);
    });

    test("that was not taken is asked for again, once", () async {
      await start();
      phone.asked.clear();
      core.deaf = true;
      await hear("restore");
      phone.rows = [appleRow("one", "Tea?")];
      await hear();
      phone.rows = [appleRow("two", "Or coffee?")];
      await hear();
      check(phone.asked.where((a) => a == "repeat")).length.equals(1);
      // Taken again, what was missed is still to come, and the next failure
      // is a new one.
      core.deaf = false;
      phone.rows = [appleRow("three", "Anyone?")];
      await hear();
      core.deaf = true;
      phone.rows = [appleRow("four", "Never mind")];
      await hear();
      check(phone.asked.where((a) => a == "repeat")).length.equals(3);
    });

    test("isn't asked for over and over because a draft can't move", () async {
      core.full = true;
      await RoomDrafts(store, core.userId()).eraseLocal();
      await MediaDrafts.save(
        "local:imessage:text",
        "local:imessage:${localRoomHash(room)}",
        [
          (
            id: null,
            name: "",
            mime: "text/plain",
            bytes: Uint8List(0),
            caption: "Still typing",
            voiceMs: null,
            voiceBars: null,
          ),
        ],
      );
      await start();
      phone.asked.clear();
      for (var i = 0; i < 4; i++) {
        phone.rows = [appleRow("$i", "Message $i")];
        await hear(i == 0 ? "restore" : "poll");
      }
      check(phone.asked.where((a) => a == "repeat")).isEmpty();
    });

    test("stops with the session", () async {
      await start();
      await hear("restore");
      core.asked.clear();
      rooms.dispose();
      phone.rows = [appleRow("one", "Tea?")];
      await hear();
      check(core.asked).isEmpty();
    });
  });

  group("the settings kept before", () {
    test("go to the room once it is there, and only once", () async {
      final String scope = roomScope(room);
      for (final MapEntry(:key, :value) in <String, Object>{
        "muted": true,
        "lowPriority": true,
        "archived": true,
        "archiveThrough": 1000,
        "markedUnread": true,
        "readThrough": 900,
        "hidden.old": true,
        "wallpaper": "dunes",
      }.entries) {
        await prefs.set(key, value, scope: scope);
      }
      await start();
      phone.rows = [appleRow("one", "Tea?")];
      await hear("restore");
      check(core.news.first["readThrough"]! as Map)
          .deepEquals({localRoomHash(room): 900});
      check(core.asked.where((a) => a.contains(room)).toSet()).deepEquals({
        "hide $room old",
        "muted $room true",
        "low $room true",
        "archived $room true",
        "unread $room",
      });
      // What is still a setting of the app's own stays.
      check(prefs.localRooms.single.$2).deepEquals({"wallpaper": "dunes"});

      core.asked.clear();
      phone.rows = [appleRow("two", "Or coffee?")];
      await hear();
      check(core.asked).deepEquals(["news"]);
      check(core.news.last["readThrough"]! as Map).isEmpty();
    });

    test("don't archive a chat with something new in it", () async {
      final String scope = roomScope(room);
      await prefs.set("archived", true, scope: scope);
      await prefs.set("archiveThrough", 1000, scope: scope);
      await start();
      phone.rows = [
        appleRow("one", "Tea?"),
        appleRow("two", "Anyone?", time: 1001),
      ];
      await hear("restore");
      check(core.asked).not((it) => it.contains("archived $room true"));
      check(prefs.localRooms).isEmpty();
    });

    test("of a chat that can't have them hold up no other", () async {
      final String other = localRoomId(lena, login);
      await prefs.set("muted", true, scope: roomScope(room));
      await prefs.set("muted", true, scope: roomScope(other));
      core.refusing.add(room);
      await start();
      phone.rows = [
        appleRow("one", "Tea?"),
        appleRow("two", "Hello", route: lena),
      ];
      await hear("restore");
      check(core.asked).contains("muted $other true");
      // It is as quiet as before until it has them.
      prefs.updateRooms([appleRoom(robin), appleRoom(lena, muted: true)]);
      check(prefs.mutedAppleRooms!)
          .unorderedEquals([localRoomHash(room)!, localRoomHash(other)!]);
      core.refusing.clear();
      phone.rows = [appleRow("three", "Anyone?")];
      await hear();
      check(core.asked).contains("muted $room true");
      check(prefs.localRooms).isEmpty();
    });

    test("wait while their chat has said nothing", () async {
      await prefs.set("muted", true, scope: roomScope(room));
      await start();
      phone.rows = [appleRow("one", "Hello", route: lena)];
      await hear("restore");
      check(core.asked).not((it) => it.contains("muted $room true"));
      check(prefs.local("muted", roomScope(room))).equals(true);
    });
  });

  group("the drafts kept before", () {
    Future<void> typed(Direct route, String text) => MediaDrafts.save(
      "local:imessage:text",
      "local:imessage:${localRoomHash(localRoomId(route, login))}",
      [
        (
          id: null,
          name: "",
          mime: "text/plain",
          bytes: Uint8List(0),
          caption: text,
          voiceMs: null,
          voiceBars: null,
        ),
      ],
    );
    String draft(Direct route) =>
        RoomDrafts(store, core.userId()).read(localRoomId(route, login)).text;

    test("wait until every chat is known", () async {
      await typed(robin, "On my way");
      await typed(lena, "See you");
      phone.torn = true;
      await start();
      phone.rows = [appleRow("one", "Tea?")];
      await hear("restore");
      await hear();
      check(draft(robin)).isEmpty();
      phone
        ..torn = false
        ..rows = [
          appleRow("one", "Tea?"),
          appleRow("two", "Hello", route: lena),
        ];
      await hear("restore");
      check(draft(robin)).equals("On my way");
      check(draft(lena)).equals("See you");
      check(prefs.local("imessageDrafts", null)).equals(login);
    });

    test("move also when a setting can't", () async {
      await typed(robin, "On my way");
      await prefs.set("muted", true, scope: roomScope(room));
      core.refusing.add(room);
      await start();
      phone.rows = [appleRow("one", "Tea?")];
      await hear("restore");
      check(draft(robin)).equals("On my way");
    });
  });

  group("a question of the core", () {
    Wire send(String type, [Wire more = const {}]) => {
      "type": type,
      "id": "ask-1",
      "login": login,
      "sender": robin.sender,
      "recipient": robin.peer,
      ...more,
    };

    /// Asks as the core does.
    Future<(Wire, Uint8List)?> ask(Wire question, [List<int>? file]) async {
      final ({String answer, Uint8List file})? said = await core.engine!(
        jsonEncode(question),
        Uint8List.fromList(file ?? []),
      );
      return said == null ? null : (jsonDecode(said.answer) as Wire, said.file);
    }

    Future<Object?> code(Wire question, [List<int>? file]) async {
      final (Wire, Uint8List)? said = await ask(question, file);
      check(said).isNotNull();
      return said!.$1["errorCode"];
    }

    setUp(() async {
      await start();
      await hear("restore");
      phone
        ..requests.clear()
        ..asked.clear();
    });

    test("goes to the worker once, without the login's mark", () async {
      check(await code(send("send", {"text": "Tea"}))).isNull();
      check(phone.requests.single).deepEquals({
        "type": "send",
        "id": "ask-1",
        "sender": robin.sender,
        "recipient": robin.peer,
        "text": "Tea",
      });
    });

    test("is not for another login or handle, and waits offline", () async {
      check(await code({...send("send"), "login": "b" * 32}))
          .equals("not_this_login");
      check(await code({...send("send"), "login": null}))
          .equals("not_this_login");
      check(await code({...send("send"), "sender": "mailto:old@example.org"}))
          .equals("not_this_login");
      phone.connected = false;
      await hear();
      check(await code(send("send"))).equals("offline");
      check(await code(send("sendMedia"), [1])).equals("offline");
      check(phone.requests).isEmpty();
    });

    test("is answered with what the worker says is wrong", () async {
      phone.code = "invalid_target";
      check(await code(send("edit", {"targetId": "one", "text": "Tea"})))
          .equals("invalid_target");
    });

    test("nobody can vouch for has no answer, and isn't repeated", () async {
      phone.gone = true;
      check(await ask(send("send", {"text": "Tea"}))).isNull();
      phone.gone = false;
      await hear("restore");
      await hear();
      check(phone.requests.where((r) => r["type"] == "send")).length.equals(1);
    });

    test("waits for the one before it", () async {
      final gate = Completer<void>();
      phone.hold = gate.future;
      final Future<Object?> first = code(send("send", {"text": "One"}));
      final Future<Object?> second = code(send("send", {"text": "Two"}));
      await pumpEventQueue();
      check(phone.requests.map((r) => r["text"])).deepEquals(["One"]);
      gate.complete();
      check(await first).isNull();
      check(await second).isNull();
      check(phone.requests.map((r) => r["text"])).deepEquals(["One", "Two"]);
    });

    test("that waited never reaches another login", () async {
      final gate = Completer<void>();
      phone.hold = gate.future;
      final Future<Object?> first = code(send("send", {"text": "One"}));
      final Future<Object?> second = code(send("send", {"text": "Two"}));
      await pumpEventQueue();
      phone.scope = "b" * 32;
      gate.complete();
      check(await first).isNull();
      check(await second).equals("not_this_login");
      check(phone.requests).length.equals(1);
    });

    test("that waited ends as iMessage is signed out", () async {
      final gate = Completer<void>();
      phone.hold = gate.future;
      final Future<Object?> first = ask(send("send", {"text": "One"}));
      final Future<Object?> second = code(send("send", {"text": "Two"}));
      await pumpEventQueue();
      final Future<void> gone = network.signOut();
      await pumpEventQueue();
      check(await code(send("send", {"text": "Three"}))).equals("offline");
      gate.complete();
      // Nobody knows whether the first one went.
      check(await first).isNull();
      check(await second).equals("offline");
      await gone;
      check(phone.requests).length.equals(1);
    });

    test("has its file copied before it is sent", () async {
      final List<int> file = List.generate(90001, (i) => i % 251);
      check(await code(send("sendMedia", {"name": "dog.png"}), file)).isNull();
      check(phone.asked).deepEquals(["stage", "stage", "stage", "sendMedia"]);
      final List<Wire> parts = phone.requests.take(3).toList();
      check([
        for (final part in parts) ...base64Decode(part["data"]! as String),
      ]).deepEquals(file);
      check(parts.map((p) => p["ticket"]).toSet()).deepEquals({"ask-1"});
      check(parts.map((p) => p["scope"]).toSet()).deepEquals({login});
      check(phone.requests.last["sha256"]).equals("${sha256.convert(file)}");
      check(phone.requests.last["name"]).equals("dog.png");
    });

    test("isn't sent when its file can't be copied", () async {
      phone.stuck = true;
      check(await code(send("sendMedia"), [1, 2])).equals("invalid_send");
      check(phone.asked).deepEquals(["stage"]);
    });

    test("about typing or reading waits for nothing", () async {
      final gate = Completer<void>();
      phone.hold = gate.future;
      final Future<Object?> busy = code(send("send", {"text": "One"}));
      await pumpEventQueue();
      final Future<Object?> typing = code(send("typing", {"active": true}));
      final Future<Object?> read = code(send("read", {"targetId": "one"}));
      await pumpEventQueue();
      check(phone.asked).deepEquals(["send", "typing", "read"]);
      check(phone.requests[1])
        ..has((r) => r["active"], "active").equals(true)
        ..has((r) => r["share"], "share").equals(true);
      check(phone.requests[2]["targetId"]).equals("one");
      gate.complete();
      check(await Future.wait([busy, typing, read]))
          .deepEquals([null, null, null]);
      // Nor is it kept for later.
      phone.connected = false;
      await hear();
      phone.requests.clear();
      check(await code(send("typing", {"active": true}))).isNull();
      check(phone.requests).isEmpty();
    });
  });

  group("imported chats", () {
    final BackupChat hike = _chat("one", "The hike", [
      _saved("a", "Boots?"),
      _saved("b", "", files: true, replyTo: "a"),
      _saved("c", "Packed", mine: true),
    ]);
    final BackupChat empty = _chat("two", "Nothing", []);

    test("are told of with their messages, but for empty ones", () async {
      await start(Backup(skipped: 0, chats: [hike, empty]));
      check(core.asked).deepEquals(["open", "news"]);
      final archives = core.news.single["archives"]! as List<Object?>;
      check(archives.single! as Wire).deepEquals({
        "id": archiveId(hike),
        "title": "The hike",
        "messages": [
          {
            "id": "a",
            "sender": "Robin",
            "text": "Boots?",
            "mine": false,
            "time": 5000,
          },
          {
            "id": "b",
            "sender": "Robin",
            "text": "Attachment unavailable",
            "mine": false,
            "time": 5000,
            "replyTo": "a",
          },
          {
            "id": "c",
            "sender": "Robin",
            "text": "Packed",
            "mine": true,
            "time": 5000,
          },
        ],
      });
    });

    test("are told of again only when they changed", () async {
      Iterable<Wire> told() =>
          core.news.where((news) => news.containsKey("archives"));
      await start(Backup(skipped: 0, chats: [hike]));
      check(told()).length.equals(1);
      await hear("restore");
      check(told()).length.equals(1);
      // The next run of the app has the same ones.
      rooms.dispose();
      await start(Backup(skipped: 0, chats: [hike]));
      check(told()).length.equals(1);
      await network.replaceBackup(
        Backup(
          skipped: 0,
          chats: [
            _chat("one", "The hike", [...hike.messages, _saved("d", "Home")]),
          ],
        ),
        login: network.login,
      );
      await pumpEventQueue();
      check(told()).length.equals(2);
      await network.replaceBackup(null, login: network.login);
      await pumpEventQueue();
      check(told()).length.equals(3);
      check(told().last["archives"]! as List).isEmpty();
    });

    test("that can't be read are not taken away", () async {
      await start(Backup(skipped: 0, chats: [hike]));
      rooms.dispose();
      core.asked.clear();
      network.historyFailed = true;
      rooms = ImessageRooms(core, core, network..backup = null, prefs);
      addTearDown(rooms.dispose);
      await rooms.start();
      await pumpEventQueue();
      check(core.asked).isEmpty();
    });

    test("in their thousands are told of all the same", () async {
      final BackupChat long = _chat("one", "The hike", [
        for (var i = 0; i < 2500; i++) _saved("$i", "Message $i"),
      ]);
      await start(Backup(skipped: 0, chats: [long]));
      for (var i = 0; i < 100 && core.news.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final archives = core.news.single["archives"]! as List<Object?>;
      check((archives.single! as Wire)["messages"]! as List).length
          .equals(2500);
    });

    test("whose settings can't be set are told of again", () async {
      final String id = archiveRoomId(hike);
      await prefs.set("muted", true, scope: roomScope(id));
      core.refusing.add(id);
      await start(Backup(skipped: 0, chats: [hike]));
      rooms.dispose();
      core.refusing.clear();
      core.asked.clear();
      await start(Backup(skipped: 0, chats: [hike]));
      check(core.asked).contains("muted $id true");
      check(prefs.localRooms).isEmpty();
    });

    test("get the settings they had", () async {
      final String id = archiveRoomId(hike);
      await prefs.set("muted", true, scope: roomScope(id));
      await prefs.set("archived", true, scope: roomScope(id));
      await start(Backup(skipped: 0, chats: [hike]));
      check(core.asked)
          .deepEquals(["open", "news", "muted $id true", "archived $id true"]);
      check(prefs.localRooms).isEmpty();
    });
  });

  group("clearing the history", () {
    test("erases the chats, and opens them again for what comes", () async {
      await start();
      phone.rows = [appleRow("one", "Tea?")];
      await hear("restore");
      core.asked.clear();
      phone.rows = [];
      await hear("clearHistory");
      check(core.asked.take(3)).deepEquals(["erase", "open", "news"]);
      check(core.news.last["messages"]! as List).isEmpty();
    });

    test("that failed erases nothing", () async {
      await start();
      await hear("restore");
      phone.code = "history_unavailable";
      await hear("clearHistory");
      check(core.asked).not((it) => it.contains("erase"));
    });

    test("leaves imported chats, and which ones are muted", () async {
      final BackupChat hike = _chat("one", "The hike", [_saved("a", "Boots?")]);
      await start(Backup(skipped: 0, chats: [hike]));
      await hear("restore");
      prefs.updateRooms([appleRoom(robin, muted: true)]);
      final int told = core.news.where((n) => n["archives"] != null).length;
      await hear("clearHistory");
      check(core.news.where((n) => n["archives"] != null)).length
          .equals(told + 1);
      check(prefs.local("muted", roomScope(room))).equals(true);
      phone.rows = [appleRow("two", "Back again")];
      await hear();
      check(core.asked.last).equals("muted $room true");
    });
  });

  group("signing out", () {
    test(
      "erases the chats before the phone's, and what is kept of them",
      () async {
        await start();
        await hear("restore");
        core.asked.clear();
        phone.asked.clear();
        final drafts = RoomDrafts(store, core.userId())
          ..write(room, "Still typing", null)
          ..write("!lena:example.org", "Hello", null);
        await prefs.set("wallpaper", "dunes", scope: roomScope(room));
        await prefs.set(
          "wallpaper",
          "sea",
          scope: roomScope("!lena:example.org"),
        );
        await network.signOut();
        check(core.asked).deepEquals(["erase"]);
        check(phone.asked).deepEquals(["signOut"]);
        check(drafts.read(room).text).isEmpty();
        check(drafts.read("!lena:example.org").text).equals("Hello");
        check(prefs.localRooms).isEmpty();
        check(prefs.local("wallpaper", roomScope("!lena:example.org")))
            .equals("sea");
        check(store.getKeys().where((k) => k.contains("loom.localhost")))
            .isEmpty();
        check(prefs.local("imessageDrafts", null)).isNull();
      },
    );
  });

  group("a new chat", () {
    test("is made by the core, under the login there is", () async {
      await start();
      check(await rooms.begin(robin)).isNull();
      await hear("restore");
      check(await rooms.begin(robin)).equals(room);
      check(core.asked.last).equals("chat ${robin.peer}");
      core.asked.clear();
      for (final Direct bad in [
        (sender: "mailto:other@example.org", peer: robin.peer),
        (sender: robin.sender, peer: "Robin"),
        (sender: robin.sender, peer: "mailto:ME@example.org"),
      ]) {
        check(await rooms.begin(bad)).isNull();
      }
      check(core.asked).isEmpty();
      core.full = true;
      check(await rooms.begin(robin)).isNull();
    });

    test("is let go of, unless something was written in it", () async {
      await start();
      await hear("restore");
      final String made = (await rooms.begin(robin))!;
      final drafts = RoomDrafts(store, core.userId())
        ..write(made, "Hello", null);
      core.asked.clear();
      await rooms.release(made);
      check(core.asked).isEmpty();
      drafts.write(made, "", null);
      await rooms.release(made);
      check(core.asked).deepEquals(["drop $made"]);
    });

    test("with a file waiting in it stays", () async {
      await start();
      await hear("restore");
      final String made = (await rooms.begin(robin))!;
      await MediaDrafts.save(core.userId(), made, [
        (
          id: "a",
          name: "a.pdf",
          mime: "application/pdf",
          bytes: Uint8List(2),
          caption: "",
          voiceMs: null,
          voiceBars: null,
        ),
      ]);
      core.asked.clear();
      await rooms.release(made);
      check(core.asked).isEmpty();
    });
  });

  group("the rooms of a session", () {
    ProviderContainer app({bool local = true}) => ProviderContainer.test(
      overrides: [
        deviceSettingsProvider.overrideWithValue(store),
        localIMessageProvider.overrideWithValue(local),
        openBubblesProvider.overrideWithValue(network),
      ],
    );

    test("are kept where it can hold them and this phone has some", () async {
      final LoomSession other = MockLoom();
      check(app().read(imessageRoomsProvider(other))).isNull();
      check(app(local: false).read(imessageRoomsProvider(core))).isNull();
      final ProviderContainer c = app()
        ..listen(imessageRoomsProvider(core), (_, _) {});
      check(c.read(imessageRoomsProvider(core))).isNotNull();
      await pumpEventQueue();
      await network.loadHistory();
      await hear("restore");
      check(core.asked).deepEquals(["open", "news"]);
    });
  });
}

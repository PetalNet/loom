import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/foundation.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/composer/application/room_drafts.dart";
import "package:loom_ui_shell/src/features/media/data/media_drafts.dart";
import "package:loom_ui_shell/src/features/media/data/staged_drafts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/moved_drafts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:shared_preferences/shared_preferences.dart";

import "imessage_fake.dart";

const _user = "@avery:example.org";

DraftItem _file(
  String id, {
  String caption = "",
  int? voiceMs,
  Uint8List? bars,
}) => (
  id: id,
  name: "$id.pdf",
  mime: voiceMs == null ? "application/pdf" : "audio/mp4",
  bytes: utf8.encode(id),
  caption: caption,
  voiceMs: voiceMs,
  voiceBars: bars,
);

DraftItem _json(Object value) => (
  id: null,
  name: "",
  mime: "application/json",
  bytes: utf8.encode(jsonEncode(value)),
  caption: "",
  voiceMs: null,
  voiceBars: null,
);

/// What was typed in iMessage chats before they were Matrix rooms, and what
/// the app was closed on before it was sent (#447), as that app saved them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ApplePhone phone;
  late RoomDrafts drafts;
  final String room = localRoomId(robin, login);
  late List<Direct> opened;
  late bool closed;

  /// The messages the worker has, and the rows the core was told of instead.
  late Set<Object?> known;
  late List<Wire> told;

  String old(Direct route) =>
      "local:imessage:${localRoomHash(localRoomId(route, login))}";

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    phone = ApplePhone();
    drafts = RoomDrafts(await SharedPreferences.getInstance(), _user);
    opened = [];
    closed = false;
    known = {"1"};
    told = [];
  });

  Future<void> words(
    Direct route,
    String text, [
    String? id,
    String reply = "",
  ]) => MediaDrafts.save("local:imessage:text", old(route), [
    (
      id: id,
      name: reply,
      mime: "text/plain",
      bytes: Uint8List(0),
      caption: text,
      voiceMs: null,
      voiceBars: null,
    ),
  ]);

  Future<void> staged(Direct route, List<DraftItem> files) =>
      MediaDrafts.save("local:imessage", old(route), files);

  /// Messages on their way as the app was closed, with their [files].
  Future<void> unsent(
    Direct route,
    List<Map<String, Object?>> items, [
    Map<String, DraftItem> files = const {},
  ]) async {
    await MediaDrafts.save("local:imessage:unsent", old(route), [_json(items)]);
    for (final MapEntry(:key, :value) in files.entries) {
      await MediaDrafts.save("local:imessage:unsent", "${old(route)}:$key", [
        value,
      ]);
    }
  }

  /// The chats listed for what is in them, as the worker may have none.
  Future<void> listed(Map<Direct, String> chats) =>
      MediaDrafts.save("local:imessage:unsent", "local:imessage:rooms", [
        _json({
          for (final MapEntry(key: route, value: scope) in chats.entries)
            old(route): [scope, route.sender, route.peer, 5],
        }),
      ]);

  Future<void> move([List<Direct> routes = const [robin]]) => moveAppleDrafts(
    scope: login,
    routes: routes,
    user: _user,
    drafts: drafts,
    known: known,
    lost: (rows) async {
      if (closed) throw StateError("The core is closed");
      told.addAll(rows);
    },
    open: (route) async {
      if (closed) throw StateError("The core is closed");
      opened.add(route);
      return localRoomId(route, login);
    },
  );

  Future<List<(String, String)>> files([String? id]) async => [
    for (final item in (await StagedDrafts.load(_user, id ?? room)).items)
      (item.file.name, item.caption),
  ];

  /// The keys of the stores there were.
  Iterable<String> left() =>
      phone.drafts.keys.where((key) => key.contains("local:imessage"));

  test("what nobody knows went is shown as that, and not sent", () async {
    known = {"2"};
    await unsent(robin, [
      {"id": "1", "text": "One", "time": 1, "handed": true, "reply": "0"},
      {"id": "2", "text": "Two", "time": 2, "handed": true},
      {"id": "3", "text": "", "time": 3, "handed": true, "file": "a.pdf"},
    ]);
    closed = true;
    await check(move()).throws<StateError>();
    check(left()).isNotEmpty();
    closed = false;
    await move();
    check(told.map((r) => (r["id"], r["text"], r["replyTo"])))
        .deepEquals([("1", "One", "0"), ("3", "a.pdf", null)]);
    for (final row in told) {
      check(row["status"]).equals("uncertain");
      check(row["mine"]).equals(true);
      check(row["sender"]).equals(robin.sender);
      check(row["recipient"]).equals(robin.peer);
    }
    check(drafts.read(room).text).isEmpty();
    check(left()).isEmpty();
  });

  test("a draft still answers what it did", () async {
    await words(robin, "Yes", null, "asked");
    await move();
    check(drafts.read(room).text).equals("Yes");
    check(drafts.read(room).reply?.eventId).equals(localEventId(room, "asked"));
  });

  test("what was sent from the bar is not a draft again", () async {
    await unsent(robin, [
      {"id": "1", "text": "On my way", "time": 1, "handed": true, "bar": "b"},
    ]);
    await words(robin, "On my way", "b");
    await move();
    check(drafts.read(room).text).equals("");
    check(left()).isEmpty();
  });

  test("the same words typed again since are kept", () async {
    await unsent(robin, [
      {"id": "1", "text": "Ha", "time": 1, "handed": true, "bar": "b"},
    ]);
    await words(robin, "Ha", "c");
    await move();
    check(drafts.read(room).text).equals("Ha");
  });

  test("a message half put back in the bar is there once", () async {
    await unsent(robin, [
      {
        "id": "1",
        "text": "One",
        "time": 1,
        "refused": true,
        "back": ["d", "One\nTwo", null],
      },
      {"id": "2", "text": "Two", "time": 2},
    ]);
    await words(robin, "One\nTwo ", "d");
    await move();
    check(drafts.read(room).text.trim()).equals("One\nTwo");
  });

  test("what never went out comes before what was typed since", () async {
    await unsent(robin, [
      {"id": "1", "text": "One", "time": 1, "handed": true},
      {"id": "2", "text": "Two", "time": 2},
      {"id": "3", "text": "Three", "time": 3},
    ]);
    await words(robin, "Typed since");
    await move();
    check(drafts.read(room).text).equals("Two\nThree\nTyped since");
    check(await files()).isEmpty();
    check(left()).isEmpty();
  });

  test("what the worker was given is no draft", () async {
    await unsent(
      robin,
      [
        {"id": "1", "text": "One", "time": 1, "handed": true},
        {"id": "2", "text": "", "time": 2, "handed": true, "file": "a.pdf"},
      ],
      {"2": _file("a")},
    );
    await move();
    check(opened).isEmpty();
    check(drafts.read(room).text).isEmpty();
    check(await files()).isEmpty();
    check(left()).isEmpty();
  });

  test("words go with the files, in the order they were sent", () async {
    await unsent(
      robin,
      [
        {"id": "1", "text": "One", "time": 1},
        {"id": "2", "text": "The beds", "time": 2, "file": "a", "fileId": "a"},
        {"id": "3", "text": "", "time": 3, "file": "b", "fileId": "b"},
      ],
      {"2": _file("a"), "3": _file("b")},
    );
    await words(robin, "Typed since");
    await move();
    check(await files())
        .deepEquals([("a.pdf", "One\nThe beds\nTyped since"), ("b.pdf", "")]);
    check(drafts.read(room).text).isEmpty();
    check(left()).isEmpty();
  });

  test("staged files keep their captions, once each", () async {
    await staged(robin, [
      _file("a", caption: "The lease"),
      _file("b", caption: "The keys"),
    ]);
    await move();
    check(await files())
        .deepEquals([("a.pdf", "The lease"), ("b.pdf", "The keys")]);
    check(left()).isEmpty();
  });

  test("a caption is said once behind a file that never went out", () async {
    await unsent(
      robin,
      [
        {"id": "1", "text": "The beds", "time": 1, "file": "a", "fileId": "a"},
      ],
      {"1": _file("a")},
    );
    await staged(robin, [_file("b", caption: "The lease")]);
    await move();
    final List<(String, String)> all = await files();
    check(all.map((f) => f.$1)).deepEquals(["a.pdf", "b.pdf"]);
    check("The lease".allMatches(all.map((f) => f.$2).join("\n"))).length
        .equals(1);
  });

  test("a file still staged as it waited to go comes back once", () async {
    await unsent(
      robin,
      [
        {"id": "1", "text": "The lease", "time": 1, "file": "a", "fileId": "a"},
      ],
      {"1": _file("a")},
    );
    await staged(robin, [_file("a", caption: "The lease"), _file("b")]);
    await move();
    check(await files()).deepEquals([("a.pdf", "The lease"), ("b.pdf", "")]);
    check(left()).isEmpty();
  });

  test("a file the worker has is not staged again", () async {
    // The app was closed before the draft let go of it.
    await unsent(robin, [
      {
        "id": "1",
        "text": "The lease",
        "time": 1,
        "file": "a",
        "fileId": "a",
        "handed": true,
      },
    ]);
    await staged(robin, [_file("a", caption: "The lease"), _file("b")]);
    await move();
    check(await files()).deepEquals([("b.pdf", "")]);
  });

  test("a voice note is still one", () async {
    await staged(robin, [
      _file("note", voiceMs: 4000, bars: Uint8List.fromList([0, 255])),
    ]);
    await move();
    final DraftItem saved = (await MediaDrafts.load(_user, room)).single;
    check(saved.voiceMs).equals(4000);
    check(saved.voiceBars).isNotNull().deepEquals([0, 255]);
  });

  test(
    "words written for a second try are kept, and its file is not",
    () async {
      await unsent(robin, [
        for (final (id, text, handed) in [
          ("1", "The lease", true),
          ("2", "The lease", false),
          ("3", "The new lease", false),
        ])
          {
            "id": id,
            "text": text,
            "time": 1,
            "file": "a",
            "fileId": "a",
            if (handed) "handed": true,
          },
      ]);
      await move();
      check(await files()).isEmpty();
      check(drafts.read(room).text).equals("The new lease");
    },
  );

  test("a chat only its list knows of is found", () async {
    await words(lena, "Hello");
    await listed({lena: login});
    await move();
    check(opened).deepEquals([lena]);
    check(drafts.read(localRoomId(lena, login)).text).equals("Hello");
    check(left()).isEmpty();
  });

  test("another login's wait for it", () async {
    await words(robin, "Mine");
    await listed({robin: login, lena: "b" * 32});
    await move();
    check(opened).deepEquals([robin]);
    final [DraftItem list] = await MediaDrafts.load(
      "local:imessage:unsent",
      "local:imessage:rooms",
    );
    check(jsonDecode(utf8.decode(list.bytes)) as Map).deepEquals({
      old(lena): ["b" * 32, lena.sender, lena.peer, 5],
    });
  });

  test("a chat with nothing in it is not opened", () async {
    await move([robin, lena]);
    check(opened).isEmpty();
  });

  test("nothing is lost when a room can't be made", () async {
    await unsent(
      robin,
      [
        {"id": "1", "text": "One", "time": 1, "file": "a", "fileId": "a"},
      ],
      {"1": _file("a")},
    );
    await words(robin, "Typed since");
    await listed({robin: login});
    final Map<String, Uint8List> before = Map.of(phone.drafts);
    closed = true;
    await check(move([])).throws<StateError>();
    check(phone.drafts.keys).unorderedEquals(before.keys);
    closed = false;
    await move([]);
    check(await files()).deepEquals([("a.pdf", "One\nTyped since")]);
    check(left()).isEmpty();
  });

  test("nothing is lost when the draft can't be saved", () async {
    await staged(robin, [_file("a", caption: "The lease")]);
    phone.refuses = (key) => key.contains(room);
    await check(move()).throws<Object>();
    check(left()).length.equals(1);
    phone.refuses = (_) => false;
    await move();
    check(await files()).deepEquals([("a.pdf", "The lease")]);
    check(left()).isEmpty();
  });

  test("closed between the draft and its old copy, it is there once", () async {
    await staged(robin, [_file("a", caption: "The lease")]);
    await words(lena, "Hello");
    phone.refuses = (key) => key.contains("local:imessage");
    await check(move([robin, lena])).throws<Object>();
    check(await files()).deepEquals([("a.pdf", "The lease")]);
    phone.refuses = (_) => false;
    await move([robin, lena]);
    check(await files()).deepEquals([("a.pdf", "The lease")]);
    check(drafts.read(localRoomId(lena, login)).text).equals("Hello");
    check(left()).isEmpty();
  });

  test("more than one draft can hold keeps no other chat's back", () async {
    await unsent(
      robin,
      [
        {"id": "1", "text": "One", "time": 1, "file": "a", "fileId": "a"},
      ],
      {"1": _file("a")},
    );
    await staged(robin, [for (var i = 0; i < draftItemLimit; i++) _file("$i")]);
    await words(lena, "Hello");
    try {
      await move([robin, lena]);
    } on Object {
      // Whether it says so is its own affair.
    }
    check(drafts.read(localRoomId(lena, login)).text).equals("Hello");
    // Wherever they are now, none is gone.
    check(
      phone.drafts.values
          .map(latin1.decode)
          .where((draft) => draft.contains("99.pdf")),
    ).isNotEmpty();
    check(
      phone.drafts.values
          .map(latin1.decode)
          .where((draft) => draft.contains("a.pdf")),
    ).isNotEmpty();
  });

  test("a store that can never be read holds up no other", () async {
    await words(robin, "Typed since");
    await listed({lena: login});
    await words(lena, "Hello");
    for (final String key in phone.drafts.keys.toList()) {
      if (key.contains(old(robin)) || key.contains("rooms")) {
        phone.drafts[key] = Uint8List.fromList([0]);
      }
    }
    await move([robin, lena]);
    check(drafts.read(room).text).isEmpty();
    check(drafts.read(localRoomId(lena, login)).text).equals("Hello");
  });
}

import "dart:convert";

import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_bridge.dart";
import "package:loom_openbubbles_private/adapter.dart";
import "package:loom_openbubbles_private/history_journal.dart";
import "package:loom_openbubbles_private/history_reader.dart";

const scope = "0123456789abcdef0123456789abcdef";
const mine = "mailto:me@example.test";
const peer = "tel:+15555550000";
const id = "88997A50-662E-432F-A36C-CBD1410990A1";

class _Cloud implements OpenBubblesCloudBackend {
  bool trusted = true;
  int closed = 0;
  final fetches = <String>[];

  @override
  Future<bool> inClique() async => trusted;
  @override
  Future<OpenBubblesCloudPage> fetch(String section, String? cursor) async {
    fetches.add(section);
    if (section != "messages") return const OpenBubblesCloudPage("", true, []);
    Json event(String key, Json changes) => {
      "sourceRecordId": key,
      "outcome": {
        "kind": "record",
        "fields": {
          "guid": id,
          "chat": "iMessage;-;+15555550000",
          "handle": peer,
          "isFromMe": false,
          "dateCreated": 100,
          "text": "hello",
          ...changes,
        },
      },
    };
    return OpenBubblesCloudPage("", true, [
      event("one", {}),
      event("two", {"handle": "tel:+15555551111"}),
      event("three", {"chat": "iMessage;+;chat1"}),
      event("four", {"associatedMessageType": "like"}),
      {
        "sourceRecordId": "other",
        "outcome": {"kind": "tombstone"},
      },
    ]);
  }

  @override
  void dispose() => closed++;
  @override
  Future<List<OpenBubblesCloudDevice>> devices() =>
      throw UnsupportedError("devices");
  @override
  Future<void> join(String device, String password, String localPassword) =>
      throw UnsupportedError("join");
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel("dev.petalcat.loom/openbubbles");
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final pages = <String, Map<Object?, Object?>>{};
  late _Cloud cloud;
  late List<String> handles;
  late HistoryOperations operations;
  var active = true;
  setUp(() {
    pages.clear();
    handles = [mine];
    active = true;
    cloud = _Cloud();
    messenger.setMockMethodCallHandler(channel, (call) async {
      final data = call.arguments as Map;
      expect(data["scope"], scope);
      switch (call.method) {
        case "historyHead":
          return pages[data["section"]];
        case "historyCommit":
          pages[data["section"] as String] = {...data, "pages": 1};
          return null;
        case "historyPage":
          return pages[data["section"]]!["bytes"];
        case "historyClear":
          pages.clear();
          return null;
        default:
          throw StateError(call.method);
      }
    });
    bool current(String s) => s == scope && active;
    late OpenBubblesCloudHistory owner;
    operations = HistoryOperations(
      scope: scope,
      isCurrent: current,
      handles: () => handles,
      journal: EncryptedHistoryJournal(scope: scope, isCurrent: current),
      open: () async => owner = OpenBubblesCloudHistory(cloud),
      release: () => owner.close(),
    );
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  Future<Json> run(String action, [Json args = const {}]) =>
      operations.dispatch({
        "type": "cloud.$action",
        "confirmed": true,
        "historyScope": scope,
        ...args,
      });

  test(
    "only consented trusted reads on the active account can advance",
    () async {
      expect((await run("preview", {"confirmed": false}))["section"], "chats");
      await expectLater(
        run("next", {"confirmed": false}),
        throwsA(HistoryFailure.inactive),
      );
      await expectLater(
        run("discard", {"historyScope": "other"}),
        throwsA(HistoryFailure.inactive),
      );
      await expectLater(
        run("apply", {"offset": 0}),
        throwsA(HistoryFailure.inactive),
      );
      expect(cloud.closed, 0);
      cloud.trusted = false;
      expect((await run("trust"))["trusted"], false);
      await expectLater(run("next"), throwsA(HistoryFailure.trustRequired));
      expect(cloud.closed, 2);
      expect(cloud.fetches, isEmpty);
      expect(pages, isEmpty);
      active = false;
      await expectLater(run("preview"), throwsA(HistoryFailure.inactive));
    },
  );

  test(
    "preview, resume and apply only validated read-only direct rows",
    () async {
      expect((await run("next"))["section"], "attachments");
      expect((await run("next"))["section"], "messages");
      await run("next");
      final preview = await run("next");
      expect(preview["complete"], true);
      expect(preview["messages"], 4);
      expect(preview["skipped"], 1);
      expect(jsonEncode(preview), isNot(contains("hello")));
      expect(cloud.fetches, ["chats", "attachments", "messages"]);
      handles.add("tel:+15555551212");
      await expectLater(
        run("apply", {"offset": 0}),
        throwsA(HistoryFailure.inactive),
      );
      await expectLater(
        run("apply", {"offset": 0, "sender": peer}),
        throwsA(HistoryFailure.inactive),
      );
      final result = await run("apply", {"offset": 0, "sender": mine});
      expect(result["unresolved"], 3);
      expect(result["nextOffset"], isNull);
      final row = (result["rows"] as List<Json>).single;
      expect(row["id"], id.toLowerCase());
      expect(row["sender"], peer);
      expect(row["recipient"], mine);
      expect(row["actionable"], false);
      expect(row["restored"], true);
      expect(cloud.closed, 3);
      expect((await run("discard"))["complete"], false);
      expect(pages, isEmpty);
    },
  );
}

import "dart:convert";

import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_openbubbles_private/history_journal.dart";
import "package:loom_openbubbles_private/history_reader.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const scope = "0123456789abcdef0123456789abcdef";
  const channel = MethodChannel("dev.petalcat.loom/openbubbles");
  const section = HistorySection.messages;
  const checkpoint = HistoryCheckpoint(
    scope: scope,
    section: section,
    cursor: "YQ==",
    complete: false,
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late EncryptedHistoryJournal journal;
  final calls = <String>[];
  var active = true;
  setUp(() {
    calls.clear();
    active = true;
    journal = EncryptedHistoryJournal(
      scope: scope,
      isCurrent: (s) => s == scope && active,
    );
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    "load committed state, seek across empty pages and stop on scope change",
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        expect(args["scope"], scope);
        expect(args["section"], section.name);
        final index = args["index"] as int?;
        calls.add("${call.method}-$index");
        return switch (call.method) {
          "historyHead" => {
            "cursor": "YQ==",
            "complete": false,
            "count": 5,
            "skipped": 1,
            "pages": 3,
          },
          "historyEnd" => [2, 2, 5][index!],
          "historyPage" => utf8.encode(
            jsonEncode([
              for (var i = 2; i < 5; i++)
                {
                  "sourceId": "$i",
                  "outcome": "record",
                  "fields": {"guid": "$i"},
                },
            ]),
          ),
          _ => throw StateError("unexpected method"),
        };
      });
      expect((await journal.load(scope, section))!.cursor, checkpoint.cursor);
      expect(await journal.count(section), 5);
      expect(await journal.skipped(section), 1);
      final rows = await journal.records(section, offset: 3).toList();
      expect(rows.map((r) => r["sourceId"]), ["3", "4"]);
      expect(calls.where((s) => s.startsWith("historyPage")), [
        "historyPage-2",
      ]);
      await expectLater(
        journal.records(section, offset: 2).map((row) {
          active = false;
          return row;
        }).toList(),
        throwsA(HistoryFailure.inactive),
      );
    },
  );
  test("commit checks prior cursor, sends one transaction and rejects inactive scope", () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      final args = call.arguments as Map;
      if (call.method == "historyCommit") {
        expect(args["previous"], checkpoint.cursor);
        expect(args["complete"], isTrue);
        expect(utf8.decode(args["bytes"] as Uint8List), "[]");
      }
      return null;
    });
    await journal.commit(
      previous: checkpoint,
      next: const HistoryCheckpoint(
        scope: scope,
        section: section,
        cursor: "",
        complete: true,
      ),
      records: [],
    );
    await journal.clear();
    active = false;
    await expectLater(
      journal.commit(previous: null, next: checkpoint, records: []),
      throwsA(HistoryFailure.inactive),
    );
    expect(calls, ["historyCommit", "historyClear"]);
  });
}

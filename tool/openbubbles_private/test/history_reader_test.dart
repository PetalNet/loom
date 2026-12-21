import "dart:async";

import "package:flutter_test/flutter_test.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_bridge.dart";
import "package:loom_openbubbles_private/history_reader.dart";

const _scope = "0123456789abcdef0123456789abcdef";
const _section = HistorySection.messages;
const _row = <String, Object?>{
  "sourceRecordId": "first",
  "outcome": {
    "kind": "record",
    "fields": {"guid": "a", "text": "hello", "cloudPayloadBase64": "omit"},
  },
};

class _Backend implements OpenBubblesCloudBackend {
  bool trusted = true;
  int disposed = 0;
  final cursors = <String?>[];
  OpenBubblesCloudPage page = const OpenBubblesCloudPage("YQ==", false, [_row]);
  Completer<OpenBubblesCloudPage>? waiting;
  final started = Completer<void>();
  @override
  Future<bool> inClique() async => trusted;
  @override
  Future<OpenBubblesCloudPage> fetch(String section, String? cursor) async {
    cursors.add(cursor);
    if (!started.isCompleted) started.complete();
    if (waiting != null) return await waiting!.future;
    return page;
  }

  @override
  void dispose() => disposed++;
  @override
  Future<List<OpenBubblesCloudDevice>> devices() =>
      throw UnsupportedError("devices");
  @override
  Future<void> join(String device, String password, String localPassword) =>
      throw UnsupportedError("join");
}

class _Journal implements HistoryJournal {
  bool fail = false;
  HistoryCheckpoint? checkpoint;
  List<HistoryEntry> rows = [];
  @override
  Future<HistoryCheckpoint?> load(String scope, HistorySection section) async =>
      checkpoint;
  @override
  Future<void> commit({
    required HistoryCheckpoint? previous,
    required HistoryCheckpoint next,
    required List<HistoryEntry> records,
  }) async {
    if (fail || previous != checkpoint) throw StateError("private error");
    rows = records;
    checkpoint = next;
  }
}

void main() {
  late _Backend backend;
  late _Journal journal;
  late HistoryReader reader;
  late bool current;
  setUp(() {
    backend = _Backend();
    journal = _Journal();
    current = true;
    final owner = OpenBubblesCloudHistory(backend);
    reader = HistoryReader(
      scope: _scope,
      isCurrent: (s) => current && s == _scope,
      journal: journal,
      open: () async => owner,
      release: owner.close,
    );
  });
  tearDown(() => reader.close());

  test(
    "failed commit repeats the cursor; terminal pages do not refetch",
    () async {
      journal.fail = true;
      await expectLater(
        reader.readNext(_section),
        throwsA(HistoryFailure.commit),
      );
      expect(journal.checkpoint, isNull);
      journal.fail = false;
      expect(await reader.readNext(_section), isFalse);
      expect(journal.rows.single.fields, {"guid": "a", "text": "hello"});
      backend.page = const OpenBubblesCloudPage("", true, [
        {
          "sourceRecordId": "a",
          "outcome": {
            "kind": "rejected",
            "sourceBytes": [1],
          },
        },
        {
          "sourceRecordId": "b",
          "outcome": {"kind": "tombstone"},
        },
      ]);
      expect(await reader.readNext(_section), isTrue);
      expect(journal.rows.map((r) => r.outcome), [
        HistoryOutcome.rejected,
        HistoryOutcome.tombstone,
      ]);
      expect(journal.rows.first.fields, isEmpty);
      expect(await reader.readNext(_section), isTrue);
      expect(backend.cursors, [null, null, "YQ=="]);
    },
  );

  test("requires existing trust and a matching account", () async {
    backend.trusted = false;
    await expectLater(
      reader.readNext(_section),
      throwsA(HistoryFailure.trustRequired),
    );
    backend.trusted = true;
    current = false;
    await expectLater(
      reader.readNext(_section),
      throwsA(HistoryFailure.inactive),
    );
    expect(backend.cursors, isEmpty);
  });

  test(
    "rejects oversized, duplicate and stalled pages without committing",
    () async {
      for (final p in [
        OpenBubblesCloudPage("YQ==", false, List.filled(513, _row)),
        const OpenBubblesCloudPage("YQ==", false, [_row, _row]),
        const OpenBubblesCloudPage("", false, []),
        const OpenBubblesCloudPage("invalid cursor", false, []),
        OpenBubblesCloudPage("YQ==", false, [
          {..._row, "oversized": "x" * 262145},
        ]),
      ]) {
        backend.page = p;
        await expectLater(
          reader.readNext(_section),
          throwsA(HistoryFailure.invalidPage),
        );
        expect(journal.checkpoint, isNull);
      }
      backend.page = const OpenBubblesCloudPage("YQ==", false, [_row]);
      await reader.readNext(_section);
      await expectLater(
        reader.readNext(_section),
        throwsA(HistoryFailure.invalidPage),
      );
    },
  );

  test(
    "closing fences outstanding work and releases once after the fetch",
    () async {
      final wait = backend.waiting = Completer<OpenBubblesCloudPage>();
      final pending = expectLater(
        reader.readNext(_section),
        throwsA(HistoryFailure.inactive),
      );
      await backend.started.future;
      await expectLater(
        reader.readNext(_section),
        throwsA(HistoryFailure.busy),
      );
      final closing = reader.close();
      expect(backend.disposed, 0);
      wait.complete(backend.page);
      await pending;
      await closing;
      await reader.close();
      expect(backend.disposed, 1);
      expect(journal.checkpoint, isNull);
    },
  );
}

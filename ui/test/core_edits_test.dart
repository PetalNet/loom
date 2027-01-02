import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_spike/src/rust/api/loom.dart" as rust;
import "package:loom_spike/src/rust/frb_generated.dart";
import "package:loom_ui_shell/src/features/session/data/live_session.dart";

rust.TimelineEntry _entry(String id) => rust.TimelineEntry(
  id: id,
  sender: "@sam:x",
  body: id,
  ts: BigInt.one,
  isOwn: false,
  kind: "text",
  edited: false,
  reactions: const {},
  myReactions: const [],
  reactionStates: const {},
  reactionBridge: const {},
  tapbacks: const {},
  readBy: const [],
  readReceipts: const [],
);

class _Stop extends Fake implements rust.SubscriptionCancellation {
  @override
  Future<void> cancel() async {}
}

class _Api extends Fake implements RustLibApi {
  @override
  Future<rust.SubscriptionCancellation>
  crateApiLoomSubscriptionCancellationCreate() async => _Stop();
}

class _Core extends Fake implements rust.LoomSession {
  @override
  Stream<rust.TimelineEdit> timeline({
    required String roomId,
    required rust.SubscriptionCancellation cancellation,
    String? thread,
  }) => Stream.fromIterable([
    const rust.TimelineEdit(start: 0, remove: 0, insert: []),
    rust.TimelineEdit(start: 0, remove: 0, insert: [_entry("a"), _entry("b")]),
    rust.TimelineEdit(start: 2, remove: 0, insert: [_entry("c")]),
    // One message gives way to two in the middle, then an older page.
    rust.TimelineEdit(start: 1, remove: 1, insert: [_entry("x"), _entry("y")]),
    rust.TimelineEdit(start: 0, remove: 0, insert: [_entry("z")]),
    const rust.TimelineEdit(start: 1, remove: 3, insert: []),
  ]);
}

void main() {
  setUpAll(() => RustLib.initMock(api: _Api()));
  test(
    "an open chat replaces a gapped edit stream with a fresh snapshot",
    () async {
      final core = _Gap();
      final List<List<rust.TimelineEntry>> lists =
          await LiveSession(core, "@me:x")
              .timeline(roomId: "!r:x")
              .take(2)
              .toList()
              .timeout(const Duration(seconds: 5));
      check([for (final l in lists) l.map((e) => e.id).join()])
          .deepEquals(["a", "abcd"]);
      check(core.opens).equals(2);
    },
  );
  test("a timeline follows the edits the core sends", () async {
    final List<List<rust.TimelineEntry>> lists = await LiveSession(
      _Core(),
      "@me:x",
    ).timeline(roomId: "!r:x").take(6).toList();
    check([for (final l in lists) l.map((e) => e.id).join()])
        .deepEquals(["", "ab", "abc", "axyc", "zaxyc", "zc"]);
    // What an edit doesn't touch is the same object, so nothing maps it again.
    check(identical(lists.last.last, lists[2].last)).isTrue();
  });
}

class _Gap extends _Core {
  int opens = 0;

  @override
  Stream<rust.TimelineEdit> timeline({
    required String roomId,
    required rust.SubscriptionCancellation cancellation,
    String? thread,
  }) async* {
    opens++;
    if (opens == 1) {
      yield rust.TimelineEdit(start: 0, remove: 0, insert: [_entry("a")]);
      // The append of b never arrived. Applying c as the second item would
      // leave this open chat permanently out of step with its inbox preview.
      yield rust.TimelineEdit(start: 2, remove: 0, insert: [_entry("c")]);
      yield rust.TimelineEdit(start: 3, remove: 0, insert: [_entry("d")]);
    } else {
      yield rust.TimelineEdit(
        start: 0,
        remove: 0,
        insert: [_entry("a"), _entry("b"), _entry("c"), _entry("d")],
      );
    }
  }
}

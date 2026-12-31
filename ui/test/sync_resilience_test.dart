import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/inbox/application/inbox_rows.dart";
import "package:loom_ui_shell/src/features/inbox/application/warm_chats.dart";
import "package:loom_ui_shell/src/features/inbox/data/room_list.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/data/resilient_stream.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

typedef _Edit = ({int start, int remove, List<String> insert});

List<String> _applyEdit(List<String> list, _Edit e) => [
  ...list.take(e.start),
  ...e.insert,
  ...list.skip(e.start + e.remove),
];

/// A session whose sync status is controlled by the test and whose rooms()
/// and timeline() can fail on demand.
class _FlakySession extends MockLoom {
  final statuses = StreamController<String>.broadcast();
  bool failRooms = false;
  bool failTimeline = false;
  int roomSubscriptions = 0;
  int timelineSubscriptions = 0;

  @override
  Stream<String> startSync() => statuses.stream;

  @override
  Stream<List<RoomSummary>> rooms() {
    roomSubscriptions++;
    if (failRooms) return Stream.error(StateError("transient room list error"));
    return super.rooms();
  }

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) {
    timelineSubscriptions++;
    if (failTimeline) {
      return Stream.error(StateError("transient timeline error"));
    }
    return super.timeline(roomId: roomId);
  }
}

void main() {
  test(
    "RoomList loads immediately even when sync starts offline or errored",
    () async {
      final session = _FlakySession();
      addTearDown(session.statuses.close);
      final container = ProviderContainer.test(
        overrides: previewOverrides(session),
      );

      final ProviderSubscription<AsyncValue<IList<RoomSummary>>> rooms =
          container.listen(roomListProvider(session), (_, _) {});
      final ProviderSubscription<AsyncValue<IList<ThreadRow>>> inbox = container
          .listen(inboxRowsProvider(session), (_, _) {});

      session.statuses.add("error: offline");
      final IList<RoomSummary> loaded = await container.read(
        roomListProvider(session).future,
      );
      await pumpEventQueue();

      check(session.roomSubscriptions).equals(1);
      check(loaded).isNotEmpty();
      check(rooms.read().hasValue).isTrue();
      check(inbox.read().hasValue).isTrue();
    },
  );

  test(
    "errored RoomList invalidates and recovers when sync returns to synced",
    () async {
      final session = _FlakySession()..failRooms = true;
      addTearDown(session.statuses.close);
      final container = ProviderContainer.test(
        overrides: previewOverrides(session),
      );

      final ProviderSubscription<AsyncValue<IList<RoomSummary>>> rooms =
          container.listen(roomListProvider(session), (_, _) {});

      session.statuses.add("error: offline");
      await pumpEventQueue();
      check(rooms.read().hasError).isTrue();
      check(session.roomSubscriptions).equals(1);

      // Still errored while offline: does not retry yet.
      session.statuses.add("error: still offline");
      await pumpEventQueue();
      check(session.roomSubscriptions).equals(1);

      // Sync comes back: RoomList invalidates and reloads.
      session.failRooms = false;
      session.statuses.add("synced");
      await pumpEventQueue();
      check(rooms.read().hasError).isFalse();
      check(rooms.read().requireValue).isNotEmpty();
      check(session.roomSubscriptions).equals(2);
    },
  );

  testWidgets(
    "resilientEditedStream recovers from unexpected onDone with bounded backoff "
    "and resets list edits cleanly",
    (t) async {
      await t.pumpWidget(const SizedBox());
      final sources = <StreamController<_Edit>>[];
      var cancels = 0;

      final snapshots = <List<String>>[];
      final StreamSubscription<List<String>> sub =
          resilientEditedStream<String, _Edit>(
            subscribe: () async {
              final c = StreamController<_Edit>();
              sources.add(c);
              return (
                stream: c.stream,
                cancel: () async {
                  cancels++;
                },
              );
            },
            apply: _applyEdit,
          ).listen(snapshots.add);

      await t.pump();
      check(sources).length.equals(1);

      // Initial snapshot + incremental edit.
      sources.last
        ..add((start: 0, remove: 0, insert: ["alpha", "beta"]))
        ..add((start: 2, remove: 0, insert: ["gamma"]));
      await t.pump();
      check(snapshots.last).deepEquals(["alpha", "beta", "gamma"]);

      // Stream dies unexpectedly with onDone across bounded backoff delays.
      for (final wait in [1, 2, 4, 8, 16, 30, 30]) {
        final int count = sources.length;
        unawaited(sources.last.close());
        await t.pump();
        await t.pump(Duration(seconds: wait - 1));
        check(sources).length.equals(count);
        await t.pump(const Duration(seconds: 1));
        check(sources).length.equals(count + 1);
      }
      check(cancels).equals(7);

      // New subscription sends a fresh full snapshot (start: 0, remove: 0).
      // Because local state was reset on resubscribe, items are replaced
      // cleanly rather than concatenated onto ["alpha", "beta", "gamma"].
      sources.last.add((start: 0, remove: 0, insert: ["fresh-1", "fresh-2"]));
      await t.pump();
      check(snapshots.last).deepEquals(["fresh-1", "fresh-2"]);

      // Receiving an edit resets backoff back to 1s.
      unawaited(sources.last.close());
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      check(sources).length.equals(9);

      // Cancelling the consumer stops further reconnects and cancels core.
      unawaited(sub.cancel());
      await t.pump();
      final int afterCancel = sources.length;
      await t.pump(const Duration(seconds: 60));
      check(sources).length.equals(afterCancel);
      check(cancels).equals(9);
    },
  );

  testWidgets(
    "resilientEditedStream retries transient errors then surfaces persistent "
    "or fatal CoreWorkerCrashed errors",
    (t) async {
      await t.pumpWidget(const SizedBox());
      final sources = <StreamController<_Edit>>[];
      final snapshots = <List<String>>[];
      final errors = <Object>[];

      final StreamSubscription<List<String>> sub =
          resilientEditedStream<String, _Edit>(
            subscribe: () async {
              final c = StreamController<_Edit>();
              sources.add(c);
              return (stream: c.stream, cancel: () async {});
            },
            apply: _applyEdit,
            maxConsecutiveErrors: 2,
          ).listen(snapshots.add, onError: errors.add);

      await t.pump();
      // First transient error retries after 1s and recovers cleanly.
      sources.last.addError(StateError("transient glitch"));
      await t.pump();
      check(errors).isEmpty();
      await t.pump(const Duration(seconds: 1));
      check(sources).length.equals(2);
      sources.last.add((start: 0, remove: 0, insert: ["recovered"]));
      await t.pump();
      check(snapshots.last).deepEquals(["recovered"]);

      // Exceeding maxConsecutiveErrors surfaces the error to the consumer.
      sources.last.addError(StateError("fail-1"));
      await t.pump(const Duration(seconds: 1));
      sources.last.addError(StateError("fail-2"));
      await t.pump(const Duration(seconds: 2));
      check(errors).isEmpty();
      sources.last.addError(StateError("fail-3"));
      await t.pump();
      check(errors).length.equals(1);
      check(errors.single.toString()).contains("fail-3");
      unawaited(sub.cancel());
      await t.pump();

      // CoreWorkerCrashed surfaces immediately without waiting for backoff.
      final fatalErrors = <Object>[];
      var fatalSubscribes = 0;
      final StreamSubscription<List<String>> fatalSub =
          resilientEditedStream<String, _Edit>(
            subscribe: () async {
              fatalSubscribes++;
              throw StateError("CoreWorkerCrashed: unreachable");
            },
            apply: _applyEdit,
          ).listen((_) {}, onError: fatalErrors.add);
      await t.pump();
      check(fatalSubscribes).equals(1);
      check(fatalErrors).length.equals(1);
      check(fatalErrors.single.toString()).contains("CoreWorkerCrashed");
      unawaited(fatalSub.cancel());
      await t.pump();
    },
  );

  testWidgets(
    "WarmChats does not pin an errored timeline once sync reconnects",
    (t) async {
      await t.pumpWidget(const SizedBox());
      final session = _FlakySession()..failTimeline = true;
      addTearDown(session.statuses.close);
      final container = ProviderContainer.test(
        overrides: previewOverrides(session),
      );

      final String room = session.book.contacts.first.routes.first.roomId;
      container.listen(warmChatsProvider(session), (_, _) {});
      final ProviderSubscription<AsyncValue<IList<Event>>> timeline = container
          .listen(timelineProvider(session, room), (_, _) {});

      session.statuses.add("error: offline");
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      check(timeline.read().hasError).isTrue();

      session.failTimeline = false;
      session.statuses.add("synced");
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      check(timeline.read().hasError).isFalse();
      check(timeline.read().requireValue).isNotEmpty();
    },
  );
}

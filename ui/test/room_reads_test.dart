import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/inbox/application/inbox_rows.dart";
import "package:loom_ui_shell/src/features/inbox/application/room_reads.dart";
import "package:loom_ui_shell/src/features/inbox/data/room_list.dart";
import "package:loom_ui_shell/src/features/people/domain/people_book.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

const _id = "!dm:test";

class _DelayedReads extends MockLoom {
  final updates = StreamController<List<RoomSummary>>();
  final receipt = Completer<void>();

  @override
  PeopleBook get book => PeopleBook([], {}, {}, fromRooms: true);

  @override
  Stream<List<RoomSummary>> rooms() => updates.stream;

  @override
  Future<void> markRead({required String roomId, bool private = false}) =>
      receipt.future;

  void update(int timestamp) {
    updates.add([
      RoomSummary(
        id: _id,
        name: "Person",
        lastSender: "@person:test",
        lastMessage: "hello",
        lastTs: BigInt.from(timestamp),
        unread: BigInt.one,
        faces: const [],
        reactions: true,
        previewSettled: true,
        lastRead: false,
        encrypted: true,
        network: "matrix",
        dmIdentifiers: const [],
        isDirect: true,
        markedUnread: false,
        invite: false,
        isSpace: false,
        isChannel: false,
        isBridgeBot: false,
        favourite: false,
        lowPriority: false,
        muted: false,
        archived: false,
      ),
    ]);
  }
}

void main() {
  late _DelayedReads session;
  late ProviderContainer container;

  int badge() =>
      container.read(inboxRowsProvider(session)).requireValue.single.unread;
  Future<void> mark() =>
      container.read(roomReadsProvider(session).notifier).mark(_id);

  setUp(() async {
    session = _DelayedReads()..update(1);
    addTearDown(session.updates.close);
    container = ProviderContainer.test(overrides: previewOverrides(session))
      ..listen(inboxRowsProvider(session), (_, _) {});
    await container.read(roomListProvider(session).future);
    check(badge()).equals(1);
  });

  test(
    "a pending receipt hides the badge immediately without mutating the room",
    () async {
      final pending = mark();
      check(badge()).equals(0);
      check(
        container.read(roomListProvider(session)).requireValue.single.unread,
      ).equals(BigInt.one);
      session.receipt.complete();
      await pending;
      check(badge()).equals(0);
    },
  );

  test("a failed receipt restores the unread badge", () async {
    final pending = mark();
    check(badge()).equals(0);
    session.receipt.completeError(StateError("offline"));
    await check(pending).throws<StateError>();
    check(badge()).equals(1);
  });

  test("a newer message survives completion of an older receipt", () async {
    final pending = mark();
    check(badge()).equals(0);
    final changed = Completer<void>();
    container.listen(roomListProvider(session), (_, next) {
      if (next.value?.single.lastTs == BigInt.two && !changed.isCompleted) {
        changed.complete();
      }
    });
    // Same text, sender and count. Only the timestamp distinguishes this message.
    session.update(2);
    await changed.future;
    check(badge()).equals(1);
    session.receipt.complete();
    await pending;
    check(badge()).equals(1);
  });
}

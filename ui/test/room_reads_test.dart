import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/ghost/ghost_store.dart";
import "package:loom_ui_shell/src/features/inbox/application/inbox_rows.dart";
import "package:loom_ui_shell/src/features/inbox/application/room_reads.dart";
import "package:loom_ui_shell/src/features/inbox/data/room_list.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/people/application/people.dart";
import "package:loom_ui_shell/src/features/people/domain/people_book.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:shared_preferences/shared_preferences.dart";

const _id = "!dm:test";

class _DelayedReads extends MockLoom {
  final updates = StreamController<List<RoomSummary>>();
  final receipt = Completer<void>();

  @override
  PeopleBook get book => PeopleBook([], {}, {}, fromRooms: true);

  @override
  Stream<List<RoomSummary>> rooms() => updates.stream;

  @override
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  }) => receipt.future;

  void update(int timestamp) => updates.add([_room(timestamp)]);
}

RoomSummary _room(int timestamp, {int unread = 1, bool marked = false}) =>
    RoomSummary(
      id: _id,
      name: "Person",
      lastSender: "@person:test",
      lastMessage: "hello",
      lastTs: BigInt.from(timestamp),
      unread: BigInt.from(unread),
      faces: const [],
      reactions: true,
      previewSettled: true,
      lastRead: false,
      encrypted: true,
      network: "matrix",
      dmIdentifiers: const [],
      isDirect: true,
      markedUnread: marked,
      invite: false,
      isSpace: false,
      isChannel: false,
      isBridgeBot: false,
      favourite: false,
      lowPriority: false,
      muted: false,
      archived: false,
    );

void main() {
  group("offline", _offline);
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
      final Future<void> pending = mark();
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
    final Future<void> pending = mark();
    check(badge()).equals(0);
    session.receipt.completeError(StateError("offline"));
    await check(pending).throws<StateError>();
    check(badge()).equals(1);
  });

  test("a newer message survives completion of an older receipt", () async {
    final Future<void> pending = mark();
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

/// A session whose connection comes and goes. It keeps what reaches the
/// server.
class _Offline extends MockLoom {
  final status = StreamController<String>.broadcast();
  final updates = StreamController<List<RoomSummary>>();
  final sent = <({String? upTo, bool private})>[];
  Exception? failure;
  String newest = r"$1";

  @override
  PeopleBook get book => PeopleBook([], {}, {}, fromRooms: true);
  @override
  Stream<String> startSync() async* {
    yield "running";
    yield* status.stream;
  }

  @override
  Stream<List<RoomSummary>> rooms() => updates.stream;
  @override
  Future<String?> newestEvent({required String roomId}) async => newest;
  @override
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  }) async {
    if (failure case final failure?) throw failure;
    sent.add((upTo: upTo, private: private));
  }

  void update(int timestamp, {int unread = 1, bool marked = false}) =>
      updates.add([_room(timestamp, unread: unread, marked: marked)]);
}

void _offline() {
  late _Offline session;
  late ProviderContainer container;
  late SharedPreferences prefs;

  void open() {
    session = _Offline();
    container = ProviderContainer.test(
      overrides: [
        accountProvider.overrideWithBuild((_, _) => session),
        offlinePreviewProvider.overrideWithValue(true),
        localIMessageProvider.overrideWithValue(false),
        peopleSourceProvider.overrideWith((_) => session.book),
        deviceSettingsProvider.overrideWithValue(prefs),
      ],
    )..listen(inboxRowsProvider(session), (_, _) {});
  }

  int badge() =>
      container.read(inboxRowsProvider(session)).requireValue.single.unread;
  PendingRead? pending() => container.read(roomReadsProvider(session))[_id];
  Future<void> mark() =>
      container.read(roomReadsProvider(session).notifier).mark(_id);

  /// Lets streams and providers catch up.
  Future<void> turn(WidgetTester t) async {
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 1));
    }
  }

  void run(String name, Future<void> Function(WidgetTester t) body) =>
      testWidgets(name, (t) async {
        SharedPreferences.setMockInitialValues({});
        prefs = await SharedPreferences.getInstance();
        open();
        await turn(t);
        session.update(1);
        await turn(t);
        check(badge()).equals(1);
        session.status.add("error: offline");
        await turn(t);
        await body(t);
        container.dispose();
      });

  Future<void> reconnect(WidgetTester t) async {
    session.status.add("synced");
    await turn(t);
    await t.pump(const Duration(seconds: 2));
  }

  run("a chat read offline stays read, says so, and is sent on reconnect", (
    t,
  ) async {
    unawaited(mark());
    check(badge()).equals(0);
    await t.pump(const Duration(minutes: 20));
    check(badge()).equals(0);
    check(pending()).equals(PendingRead.waiting);
    check(session.sent).isEmpty();

    unawaited(
      container.read(controlProvider(session)).set("privateReceipts", true),
    );
    await reconnect(t);
    check(session.sent).deepEquals([(upTo: r"$1", private: true)]);
    check(pending()).equals(PendingRead.sending);
    session.update(1, unread: 0);
    await t.pump(const Duration(minutes: 1));
    check(pending()).isNull();
    check(badge()).equals(0);
  });

  run("it survives a restart", (t) async {
    unawaited(mark());
    await turn(t);
    container.dispose();
    open();
    await turn(t);
    session
      ..newest = r"$2"
      ..update(1);
    await turn(t);
    check(badge()).equals(0);
    await reconnect(t);
    check(session.sent).deepEquals([(upTo: r"$1", private: false)]);
  });

  run("a message that came meanwhile is unread, and the read stops before it", (
    t,
  ) async {
    unawaited(mark());
    await turn(t);
    session
      ..newest = r"$2"
      ..update(2, unread: 2)
      ..status.add("synced");
    await turn(t);
    check(badge()).equals(2);
    await t.pump(const Duration(seconds: 2));
    check(session.sent).deepEquals([(upTo: r"$1", private: false)]);
    session.update(2);
    await t.pump(const Duration(minutes: 1));
    check(badge()).equals(1);
  });

  run("Ghost Mode turned on meanwhile keeps it from being sent", (t) async {
    unawaited(mark());
    await turn(t);
    unawaited(container.read(ghostProvider(session)).setGlobal(ghostForever));
    await reconnect(t);
    unawaited(container.read(ghostProvider(session)).setGlobal(null));
    await t.pump(const Duration(minutes: 5));
    check(session.sent).isEmpty();
    check(badge()).equals(1);
  });

  run("a chat marked unread on another device stays unread", (t) async {
    unawaited(mark());
    await turn(t);
    session.update(1, marked: true);
    await reconnect(t);
    check(session.sent).isEmpty();
    check(badge()).equals(1);
  });

  run("a connection lost during the request keeps the read, and a refusal "
      "gives the badge back", (t) async {
    await reconnect(t);
    session.failure = const ServerUnreachable();
    unawaited(mark());
    await t.pump(const Duration(seconds: 25));
    check(badge()).equals(0);
    check(pending()).equals(PendingRead.waiting);
    session.failure = Exception("forbidden");
    await t.pump(const Duration(seconds: 10));
    check(badge()).equals(1);
    session.failure = null;
    await t.pump(const Duration(minutes: 5));
    check(session.sent).isEmpty();
  });
}

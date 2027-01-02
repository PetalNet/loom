import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/inbox/application/inbox_actions.dart";
import "package:loom_ui_shell/src/features/inbox/application/inbox_rows.dart";
import "package:loom_ui_shell/src/features/inbox/application/inbox_view.dart";
import "package:loom_ui_shell/src/features/inbox/data/room_list.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:riverpod_annotation/experimental/scope.dart";

const _id = "!dm:test";

/// What the server has of the one chat.
typedef _Flags = ({bool muted, bool low, bool archived, bool marked});

const _Flags _none = (muted: false, low: false, archived: false, marked: false);

/// A server that answers each change when the test says, and a sync that
/// brings the room list only when the test says.
class _Server extends MockLoom {
  final updates = StreamController<List<RoomSummary>>();

  /// The changes asked for and not yet answered, oldest first.
  final asked = <(String, Completer<void>)>[];
  final log = <String>[];

  @override
  String? get addressBook => null;

  @override
  Stream<List<RoomSummary>> rooms() => updates.stream;

  Future<void> _ask(String what) {
    log.add(what);
    final done = Completer<void>();
    asked.add((what, done));
    return done.future;
  }

  void accept() => asked.removeAt(0).$2.complete();
  void refuse() => asked.removeAt(0).$2.completeError(StateError("refused"));

  void sync(_Flags flags) => updates.add([_room(flags)]);

  @override
  Future<void> setMuted({required String roomId, required bool on}) =>
      _ask("mute $on");

  @override
  Future<void> setLowPriority({required String roomId, required bool on}) =>
      _ask("low $on");

  @override
  Future<void> setArchived({required String roomId, required bool on}) =>
      _ask("archive $on");

  @override
  Future<void> markUnread({required String roomId}) => _ask("unread");

  @override
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  }) => _ask("read");
}

RoomSummary _room(_Flags flags) => RoomSummary(
  id: _id,
  name: "Person",
  lastSender: "@person:test",
  lastMessage: "hello",
  lastTs: BigInt.one,
  unread: BigInt.zero,
  faces: const [],
  reactions: true,
  previewSettled: true,
  lastRead: false,
  encrypted: true,
  network: "matrix",
  dmIdentifiers: const [],
  isDirect: true,
  markedUnread: flags.marked,
  invite: false,
  isSpace: false,
  isChannel: false,
  isBridgeBot: false,
  favourite: false,
  lowPriority: flags.low,
  muted: flags.muted,
  archived: flags.archived,
);

@Dependencies([InboxActions])
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Server server;
  late ProviderContainer container;

  ThreadRow row() =>
      container.read(inboxRowsProvider(server)).requireValue.single;
  @Dependencies([InboxActions])
  InboxActions actions() => container.read(inboxActionsProvider.notifier);
  @Dependencies([InboxActions])
  String? failed() => container.read(inboxActionsProvider);
  @Dependencies([InboxActions])
  Future<bool> apply(ChatAction action) =>
      actions().apply(InboxEntry(row: row(), full: row()), action);
  Future<void> sync(_Flags flags) async {
    server.sync(flags);
    await pumpEventQueue();
  }

  setUp(() async {
    server = _Server()..sync(_none);
    addTearDown(server.updates.close);
    container = ProviderContainer.test(overrides: previewOverrides(server))
      ..listen(inboxRowsProvider(server), (_, _) {})
      ..listen(inboxActionsProvider, (_, _) {});
    await container.read(roomListProvider(server).future);
  });

  final cases =
      <(ChatAction, String, Object Function(ThreadRow), Object, _Flags)>[
        (
          ChatAction.mute,
          "mute true",
          (r) => r.muted,
          true,
          (muted: true, low: false, archived: false, marked: false),
        ),
        (
          ChatAction.low,
          "low true",
          (r) => r.folder,
          Folder.low,
          (muted: false, low: true, archived: false, marked: false),
        ),
        (
          ChatAction.archive,
          "archive true",
          (r) => r.folder,
          Folder.archive,
          (muted: false, low: false, archived: true, marked: false),
        ),
        (
          ChatAction.read,
          "unread",
          (r) => r.unread,
          1,
          (muted: false, low: false, archived: false, marked: true),
        ),
      ];

  for (final (action, sent, of, after, flags) in cases) {
    group(sent, () {
      test("the row changes before the server answers", () async {
        final Object before = of(row());
        unawaited(apply(action));
        check(of(row())).equals(after);
        check(of(row())).not((it) => it.equals(before));
        await pumpEventQueue();
        check(server.log).deepEquals([sent]);
      });

      test("a refusal puts the row back and says so on it", () async {
        final Object before = of(row());
        final Future<bool> done = apply(action);
        await pumpEventQueue();
        server.refuse();
        check(await done).isFalse();
        check(of(row())).equals(before);
        check(failed()).equals(row().contact.id);
      });

      test("an accepted change holds until sync brings it", () async {
        final Future<bool> done = apply(action);
        await pumpEventQueue();
        server.accept();
        check(await done).isTrue();
        // A sync from before the change says nothing new about it.
        await sync(_none);
        check(of(row())).equals(after);
        await sync(flags);
        check(of(row())).equals(after);
        // Now the server is believed again.
        await sync(_none);
        check(of(row())).not((it) => it.equals(after));
      });
    });
  }

  test("undone before the server answers, it stays undone", () async {
    final Future<bool> on = apply(ChatAction.mute);
    final Future<bool> off = apply(ChatAction.mute);
    check(row().muted).isFalse();
    await pumpEventQueue();
    // One at a time, so the server ends on the last.
    check(server.log).deepEquals(["mute true"]);
    server.accept();
    check(await on).isTrue();
    await pumpEventQueue();
    check(server.log).deepEquals(["mute true", "mute false"]);
    await sync((muted: true, low: false, archived: false, marked: false));
    check(row().muted).isFalse();
    server.accept();
    check(await off).isTrue();
    check(row().muted).isFalse();
    await sync(_none);
    check(row().muted).isFalse();
  });

  test("a refused undo leaves what the server took", () async {
    final Future<bool> on = apply(ChatAction.mute);
    final Future<bool> off = apply(ChatAction.mute);
    await pumpEventQueue();
    server.accept();
    check(await on).isTrue();
    await pumpEventQueue();
    server.refuse();
    check(await off).isFalse();
    check(row().muted).isTrue();
  });

  test("read again at once, the receipt follows the unread flag", () async {
    unawaited(apply(ChatAction.read));
    await pumpEventQueue();
    final Future<bool> read = apply(ChatAction.read);
    check(row().unread).equals(0);
    await pumpEventQueue();
    check(server.log).deepEquals(["unread"]);
    server.accept();
    await pumpEventQueue();
    check(server.log).deepEquals(["unread", "read"]);
    server.accept();
    check(await read).isTrue();
    check(row().unread).equals(0);
  });

  test("a selection changes all at once", () async {
    final Future<void> done = actions().applyToAll(
      [InboxEntry(row: row(), full: row())].lock,
      ChatAction.archive,
      on: true,
    );
    check(row().folder).equals(Folder.archive);
    await pumpEventQueue();
    server.accept();
    await done;
    check(failed()).isNull();
  });
}

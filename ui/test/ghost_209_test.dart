import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/control.dart";
import "package:loom_ui_shell/conversation.dart";
import "package:loom_ui_shell/mock.dart";
import "package:loom_ui_shell/preview.dart";
import "package:loom_ui_shell/style.dart";

class _Session extends MockLoom implements PresenceControl {
  final reads = <(String, bool)>[];
  final typingSignals = <(String, bool)>[];
  final offline = <bool>[];
  final updates = StreamController<List<TimelineEntry>>.broadcast();
  bool fail = false;

  @override
  Future<void> setGhostPresence({required bool offline}) async {
    this.offline.add(offline);
  }

  @override
  Future<void> markRead({required String roomId, bool private = false}) async {
    reads.add((roomId, private));
    if (fail) throw StateError("not synced yet");
  }

  @override
  Future<void> sendTyping({
    required String roomId,
    required bool typing,
  }) async {
    typingSignals.add((roomId, typing));
  }

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) async* {
    yield [_event("old-$roomId", 1700000000000)];
    yield* updates.stream;
  }
}

TimelineEntry _event(String id, int time, {bool own = false}) => TimelineEntry(
  id: id,
  sender: own ? "@me:example.org" : "@alex:example.org",
  body: "A message $id",
  ts: BigInt.from(time),
  isOwn: own,
  kind: "text",
  edited: false,
  reactions: {},
  myReactions: [],
  reactionStates: {},
  reactionBridge: {},
  tapbacks: {},
  readBy: [],
  readReceipts: [],
);

class _Chat {
  final session = _Session();
  late final container = ProviderContainer.test(
    overrides: previewOverrides(session),
  );
  late final Control prefs = container.read(controlProvider(session));
  late final Contact person = session.book.contacts.firstWhere(
    (p) => p.id == "theo",
  );
  late final String room = person.routes.first.roomId;

  Future<void> open(WidgetTester t, {Contact? contact}) async {
    final target = contact ?? person;
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Conversation(
            session: session,
            person: target,
            initialRoom: target.routes.first.roomId,
            tick: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> resume(WidgetTester t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump(const Duration(seconds: 2));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
  }

  Future<void> close(WidgetTester t) async {
    // Keep the container's scope mounted so its auto-dispose pass still runs,
    // then outlast the chat's grace period so its streams are cancelled.
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const SizedBox.shrink(),
      ),
    );
    await t.pump(const Duration(minutes: 1));
    await session.updates.close();
  }
}

void main() {
  testWidgets(
    "Ghost Mode blocks public and private reads on resume until a genuinely new incoming message",
    (t) async {
      final chat = _Chat();
      await chat.prefs.set("privateReceipts", true);
      await chat.prefs.ghost(null, Control.forever);
      await chat.open(t);
      check(find.text("Ghost Mode")).findsOne();
      await chat.resume(t);
      check(chat.session.reads).isEmpty();
      await chat.prefs.ghost(null, 0);
      await chat.resume(t);
      check(chat.session.reads).isEmpty();
      final next = DateTime.now().millisecondsSinceEpoch + 1000;
      chat.session.updates.add([
        _event("different-old-event", 1701000000000),
        _event("my-send", next, own: true),
      ]);
      await t.pumpAndSettle();
      await chat.resume(t);
      check(chat.session.reads).isEmpty();
      chat.session.updates.add([_event("incoming", next + 1)]);
      await t.pumpAndSettle();
      await chat.resume(t);
      check(chat.session.reads).deepEquals([(chat.room, true)]);
      check(chat.session.offline).deepEquals([true, false]);
      await chat.close(t);
    },
  );

  testWidgets(
    "enabling Ghost Mode during a scheduled retry stops it without replay on exit",
    (t) async {
      final chat = _Chat();
      chat.session.fail = true;
      await chat.open(t);
      check(chat.session.reads).length.equals(1);
      await chat.prefs.toggleRow([chat.room]);
      await t.pump(const Duration(seconds: 8));
      chat.session.fail = false;
      await chat.resume(t);
      await chat.prefs.toggleRow([chat.room]);
      await chat.resume(t);
      check(chat.session.reads).length.equals(1);
      await chat.close(t);
    },
  );

  testWidgets("typing stops immediately when a rule covers the active room", (
    t,
  ) async {
    final chat = _Chat();
    await chat.open(t);
    await t.enterText(find.byType(EditableText).last, "hello");
    await t.pump();
    check(chat.session.typingSignals).deepEquals([(chat.room, true)]);
    await chat.prefs.ghost(roomScope(chat.room), Control.forever);
    await t.pump();
    await t.enterText(find.byType(EditableText).last, "hello again");
    await t.pump(const Duration(seconds: 5));
    check(chat.session.typingSignals)
        .deepEquals([(chat.room, true), (chat.room, false)]);
    await chat.close(t);
  });

  testWidgets(
    "merged chat reads only unprotected routes and ending swipe leaves broader rule intact",
    (t) async {
      final chat = _Chat();
      final person = chat.session.book.contacts.firstWhere(
        (p) => p.id == "ines",
      );
      final first = person.routes.first.roomId;
      final second = person.routes.last.roomId;
      await chat.prefs.ghost(roomScope(first), Control.forever);
      await chat.open(t, contact: person);
      check(chat.session.reads).deepEquals([(second, false)]);
      await chat.prefs.toggleRow([first, second]);
      await chat.prefs.toggleRow([first, second]);
      await chat.resume(t);
      check(chat.prefs.protected(first)).isTrue();
      check(chat.prefs.protected(second)).isFalse();
      check(chat.session.reads).deepEquals([(second, false)]);
      await chat.close(t);
    },
  );
}

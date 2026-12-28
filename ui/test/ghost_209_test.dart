import "dart:async";
import "dart:convert";

import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart" hide test, testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/ghost/ghost_ui.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/people/application/people.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

import "fixed_clock.dart";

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
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  }) async {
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
  late final GhostController ghost = container
      .listen(ghostProvider(session), (_, _) {})
      .read();
  late final Contact person = session.book.contacts.firstWhere(
    (p) => p.id == "theo",
  );
  late final String room = person.routes.first.roomId;

  Future<void> open(WidgetTester t, {Contact? contact}) async {
    final Contact target = contact ?? person;
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Conversation(
            person: target,
            initialRoom: target.routes.first.roomId,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  /// Leaves the chat; the container (and its Ghost state) stays.
  Future<void> leave(WidgetTester t) async {
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const SizedBox.shrink(),
      ),
    );
    await t.pump();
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
    await leave(t);
    await t.pump(const Duration(minutes: 1));
    await session.updates.close();
  }
}

Future<ProviderContainer> _inbox(WidgetTester t) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [...previewOverrides(MockLoom())],
      child: const LoomApp(),
    ),
  );
  await t.pumpAndSettle();
  return ProviderScope.containerOf(t.element(find.byType(Inbox)));
}

void main() {
  testWidgets(
    "Everywhere blocks reads; turning it off sends nothing retroactively",
    (t) async {
      final chat = _Chat();
      await chat.prefs.set("privateReceipts", true);
      await chat.ghost.setGlobal(ghostForever);
      await chat.open(t);
      check(find.text("Ghost · Everywhere")).findsOne();
      await chat.resume(t);
      check(chat.session.reads).isEmpty();
      await chat.ghost.setGlobal(null);
      await t.pumpAndSettle();
      check(find.text("Ghost · Everywhere")).findsNothing();
      // No receipt for what was looked at while ghosted, on turn-off or on
      // the next resume, and not for an own send.
      await chat.resume(t);
      check(chat.session.reads).isEmpty();
      final int next = clock.now().millisecondsSinceEpoch + 1000;
      final TimelineEntry old = _event("old-${chat.room}", 1700000000000);
      final TimelineEntry mine = _event("my-send", next, own: true);
      chat.session.updates.add([old, mine]);
      await t.pumpAndSettle();
      await chat.resume(t);
      check(chat.session.reads).isEmpty();
      // A new incoming message while the chat is open reads normally.
      chat.session.updates.add([old, mine, _event("incoming", next + 1)]);
      await t.pumpAndSettle();
      check(chat.session.reads).deepEquals([(chat.room, true)]);
      check(chat.session.offline).deepEquals([true, false]);
      await chat.close(t);
    },
  );

  testWidgets("reopening a chat after Ghost Mode marks it read normally", (
    t,
  ) async {
    final chat = _Chat();
    await chat.ghost.toggleChat(chat.person.id);
    await chat.open(t);
    check(find.text("Ghost")).findsOne();
    check(chat.session.reads).isEmpty();
    await chat.leave(t);
    await chat.ghost.toggleChat(chat.person.id);
    check(chat.session.reads).isEmpty();
    await chat.open(t);
    check(chat.session.reads).deepEquals([(chat.room, false)]);
    await chat.close(t);
  });

  testWidgets(
    "ghosting a chat during a scheduled retry stops it without replay on exit",
    (t) async {
      final chat = _Chat();
      chat.session.fail = true;
      await chat.open(t);
      check(chat.session.reads).length.equals(1);
      await chat.ghost.toggleChat(chat.person.id);
      await t.pump(const Duration(seconds: 8));
      chat.session.fail = false;
      await chat.resume(t);
      await chat.ghost.toggleChat(chat.person.id);
      await chat.resume(t);
      check(chat.session.reads).length.equals(1);
      await chat.close(t);
    },
  );

  testWidgets("typing stops immediately when the open chat is ghosted", (
    t,
  ) async {
    final chat = _Chat();
    await chat.open(t);
    await t.enterText(find.byType(EditableText).last, "hello");
    await t.pump();
    check(chat.session.typingSignals).deepEquals([(chat.room, true)]);
    await chat.ghost.setChat(chat.person.id, ghostForever);
    await t.pump();
    await t.enterText(find.byType(EditableText).last, "hello again");
    await t.pump(const Duration(seconds: 5));
    check(chat.session.typingSignals)
        .deepEquals([(chat.room, true), (chat.room, false)]);
    await chat.close(t);
  });

  testWidgets("a merged contact's one flag covers every linked route", (
    t,
  ) async {
    final chat = _Chat();
    final Contact person = chat.session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    check(person.routes.length).isGreaterThan(1);
    await chat.ghost.setChat(person.id, ghostForever);
    // The rooms and the people in them load first.
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 1));
    }
    for (final Endpoint route in person.routes) {
      check(chat.ghost.isRoomProtected(route.roomId)).isTrue();
    }
    await chat.open(t, contact: person);
    check(chat.session.reads).isEmpty();
    check(chat.session.offline).deepEquals([true]);
    await chat.close(t);
  });

  testWidgets("the header pill turns off the flag a swipe or menu set", (
    t,
  ) async {
    final chat = _Chat();
    // What the inbox swipe and chat menu call.
    await chat.ghost.toggleChat(
      chat.person.id,
      rooms: [for (final r in chat.person.routes) r.roomId],
    );
    await chat.open(t);
    await t.tap(find.text("Ghost"));
    await t.pumpAndSettle();
    check(find.byType(BottomSheet)).findsNothing();
    check(find.text("15m")).findsOne();
    check(find.text("Tomorrow")).findsOne();
    await t.tap(find.text("Turn off"));
    await t.pumpAndSettle();
    check(chat.ghost.isChatActive(chat.person.id)).isFalse();
    check(chat.ghost.anyActive).isFalse();
    // Everywhere offers its own switch and a way to ghost just this chat.
    await chat.ghost.setGlobal(ghostForever);
    await t.pumpAndSettle();
    await t.tapAt(const Offset(4, 300));
    await t.pumpAndSettle();
    await t.tap(find.text("Ghost · Everywhere"));
    await t.pumpAndSettle();
    check(find.text("Ghost Mode is on everywhere")).findsOne();
    await t.tap(find.text("Also ghost just this chat"));
    await t.pumpAndSettle();
    check(chat.ghost.isChatActive(chat.person.id)).isTrue();
    await t.tap(find.text("Turn off everywhere"));
    await t.pumpAndSettle();
    check(chat.ghost.isGlobalActive).isFalse();
    check(chat.ghost.isChatActive(chat.person.id)).isTrue();
    await chat.ghost.clearChats();
    await chat.close(t);
  });

  testWidgets(
    "swipe and chat menu flip one flag in place on the row, with no snackbar",
    (t) async {
      // Tall enough for the menu to show Ghost Mode outside More.
      t.view.physicalSize = const Size(800, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final ProviderContainer container = await _inbox(t);
      final LoomSession session = container.read(accountProvider).requireValue!;
      final GhostController ghost = container.read(ghostProvider(session));
      await container.read(controlProvider(session)).set("swipe.left", "ghost");
      await t.pumpAndSettle();
      final Finder text = find.text(
        "Here’s the track I meant.",
        findRichText: true,
      );
      // The wash sits outside the swipe so both read as one shape (#425).
      final Finder row = find.ancestor(
        of: text,
        matching: find.byType(GhostRowEffect),
      );
      final String id = t.widget<GhostRowEffect>(row).contact.id;
      Finder effect() =>
          find.descendant(of: row, matching: find.byType(ColorFiltered));
      Finder mark() => find.descendant(
        of: row,
        matching: find.byIcon(Symbols.visibility_off_rounded),
      );
      check(effect()).findsNothing();

      await t.drag(text, const Offset(-140, 0));
      await t.pumpAndSettle();
      check(ghost.isChatActive(id)).isTrue();
      check(find.byType(SnackBar)).findsNothing();
      check(effect()).findsOne();
      check(mark()).findsOne();
      // Only this row fades.
      check(find.byType(ColorFiltered)).findsOne();

      await t.longPress(text);
      await t.pumpAndSettle();
      await t.tap(find.text("Turn off Ghost Mode"));
      await t.pumpAndSettle();
      check(ghost.isChatActive(id)).isFalse();
      check(find.byType(SnackBar)).findsNothing();
      check(effect()).findsNothing();
      check(mark()).findsNothing();

      await t.longPress(text);
      await t.pumpAndSettle();
      await t.tap(find.text("Ghost Mode"));
      await t.pumpAndSettle();
      check(ghost.isChatActive(id)).isTrue();
      await t.drag(text, const Offset(-140, 0));
      await t.pumpAndSettle();
      check(ghost.anyActive).isFalse();
      check(find.byType(SnackBar)).findsNothing();
    },
  );

  testWidgets(
    "the inbox has no Ghost button; the popover lists chats by name",
    (t) async {
      final ProviderContainer container = await _inbox(t);
      final LoomSession session = container.read(accountProvider).requireValue!;
      final GhostController ghost = container.read(ghostProvider(session));
      // Ghost Mode everywhere lives in Settings only (#387).
      check(find.byTooltip("Ghost Mode")).findsNothing();
      await ghost.setGlobal(ghostForever);
      await t.pumpAndSettle();
      check(find.byTooltip("Turn off Ghost Mode")).findsNothing();
      check(find.text("Ghost")).findsNothing();
      await t.tap(find.byTooltip("Search"));
      await t.pumpAndSettle();
      check(find.byTooltip("Turn off Ghost Mode")).findsNothing();
      await t.tap(find.byTooltip("Back"));
      await t.pumpAndSettle();
      await ghost.setGlobal(null);

      final IList<Contact> people = container
          .read(contactsProvider(session))
          .requireValue;
      final Contact a = people.first;
      final Contact b = people[1];
      await ghost.setChat(a.id, ghostForever);
      await ghost.setChat(b.id, ghostForever);
      await t.pumpAndSettle();
      unawaited(showGhostPopover(t.element(find.byTooltip("Search"))));
      await t.pumpAndSettle();
      for (final label in ["15m", "1h", "Tomorrow", "∞", "Clear all"]) {
        check(find.text(label)).findsOne();
      }
      check(find.text("Turn off")).findsNothing();
      // The homeserver still sees a draft change (#465).
      check(find.text("Drafts still sync while you type")).findsOne();
      check(find.text(a.name)).findsAtLeast(1);
      check(find.textContaining(a.routes.first.roomId)).findsNothing();
      await t.tap(find.byTooltip("Turn off Ghost Mode for ${a.name}"));
      await t.pumpAndSettle();
      check(ghost.isChatActive(a.id)).isFalse();
      check(ghost.isChatActive(b.id)).isTrue();
      await t.tap(find.text("1h"));
      await t.pumpAndSettle();
      check(ghost.isGlobalActive).isTrue();
      await t.tap(find.text("Turn off"));
      await t.pumpAndSettle();
      check(ghost.isGlobalActive).isFalse();
      await ghost.clearChats();
      await t.pumpAndSettle();
    },
  );

  testWidgets("expiry turns Ghost Mode off and sets presence back online", (
    t,
  ) async {
    final session = _Session();
    final ghost = GhostController("@me:test", null, session: session);
    addTearDown(ghost.dispose);
    final DateTime end = clock.now().add(const Duration(minutes: 15));
    await ghost.setChat("!room:test", end.millisecondsSinceEpoch);
    check(ghost.anyActive).isTrue();
    check(session.offline).deepEquals([true]);
    await t.pump(const Duration(minutes: 14));
    check(ghost.anyActive).isTrue();
    await t.pump(const Duration(minutes: 2));
    check(ghost.anyActive).isFalse();
    check(ghost.state.chats).isEmpty();
    check(session.offline).deepEquals([true, false]);
  });

  test("a room flag moves to its contact and covers routes offline", () async {
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences store = await SharedPreferences.getInstance();
    final ghost = GhostController("@me:test", store);
    addTearDown(ghost.dispose);
    await ghost.setChat("!a:test", ghostForever);
    check(ghost.isRoomProtected("!b:test")).isFalse();
    ghost.updateTargets({"!a:test": "sam", "!b:test": "sam"});
    check(ghost.isChatActive("sam")).isTrue();
    check(ghost.isRoomProtected("!b:test")).isTrue();
    // A background isolate has no address book, only the saved routes.
    final GhostController background = await GhostController.load("@me:test");
    check(background.isRoomProtected("!b:test")).isTrue();
    check(background.isRoomProtected("!c:test")).isFalse();
  });

  test("a flag follows its contact into the one it is combined with", () async {
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences store = await SharedPreferences.getInstance();
    final ghost = GhostController("@me:test", store);
    addTearDown(ghost.dispose);
    ghost.updateTargets({"!a:test": "sam", "!b:test": "ana"});
    await ghost.setChat("sam", ghostForever);
    ghost.updateTargets({"!a:test": "ana", "!b:test": "ana"});
    check(ghost.isChatActive("ana")).isTrue();
    check(ghost.isChatActive("sam")).isFalse();
    check(ghost.isRoomProtected("!a:test")).isTrue();
    check(ghost.isRoomProtected("!b:test")).isTrue();
    // The flag ends for the combined contact when it is turned off there.
    await ghost.setChat("ana", null);
    check(ghost.anyActive).isFalse();
  });

  test(
    "legacy Ghost rules migrate once and are stripped from Control",
    () async {
      const user = "@me:test";
      final prefix = "loom.controls.${base64Url.encode(utf8.encode(user))}.";
      final DateTime soon = clock.now().add(const Duration(hours: 1));
      SharedPreferences.setMockInitialValues({
        "${prefix}global": jsonEncode({
          "ghost": soon.millisecondsSinceEpoch,
          "boundary": 1,
          "typing": false,
        }),
        "${prefix}room:!a:test": jsonEncode({
          "ghost": ghostForever,
          "suppressed": "event",
          "cleared": 1,
        }),
        "${prefix}swipe:!b:test": jsonEncode({"ghost": ghostForever}),
        "${prefix}account:signal:work": jsonEncode({
          "ghost": 1,
          "name": "Work",
        }),
      });
      final SharedPreferences store = await SharedPreferences.getInstance();
      final control = Control(user, store);
      addTearDown(control.dispose);
      check(store.containsKey("${prefix}swipe:!b:test")).isFalse();
      check(store.containsKey("${prefix}room:!a:test")).isFalse();
      check(jsonDecode(store.getString("${prefix}global")!) as Map)
          .deepEquals({"typing": false});
      check(jsonDecode(store.getString("${prefix}account:signal:work")!) as Map)
          .deepEquals({"name": "Work"});
      check(control.local("ghost", null)).isNull();
      check(control.value("typing", true)).isFalse();

      final GhostController ghost = await GhostController.load(user);
      check(ghost.globalUntil).equals(soon.millisecondsSinceEpoch);
      check(ghost.isChatActive("!a:test")).isTrue();
      check(ghost.isChatActive("!b:test")).isTrue();
      // Once migrated, a later rule in the old shape is ignored.
      await store.setString(
        "${prefix}room:!c:test",
        jsonEncode({"ghost": ghostForever}),
      );
      migrateLegacyGhost(store, user);
      check(store.containsKey("${prefix}room:!c:test")).isTrue();
      check((await GhostController.load(user)).isChatActive("!c:test"))
          .isFalse();
    },
  );

  test("logout purges Ghost Mode with the other settings", () async {
    SharedPreferences.setMockInitialValues({});
    final GhostController ghost = await GhostController.load("@a:test");
    await ghost.setGlobal(ghostForever);
    final GhostController other = await GhostController.load("@b:test");
    await other.setChat("!x:test", ghostForever);
    final SharedPreferences store = await SharedPreferences.getInstance();
    check(store.containsKey(ghostKey("@a:test"))).isTrue();
    await purgeSettings("@a:test");
    check(store.containsKey(ghostKey("@a:test"))).isFalse();
    check(store.containsKey(ghostKey("@b:test"))).isTrue();
    check((await GhostController.load("@a:test")).anyActive).isFalse();
  });
}

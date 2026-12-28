import "dart:async";

import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:flutter_test/flutter_test.dart" hide setUp, test, testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/chat.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/chat_history.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "chat_scope.dart";
import "fixed_clock.dart";

/// One of the chat's rooms on the server: every message it has, how many of
/// the newest are loaded, and how its pages come.
class _Room {
  new(this.name, {required this.every, required this.count, this.ago});
  final String name;
  final Duration every;
  final int count;

  /// How long ago its newest message was.
  final Duration? ago;
  int loaded = 0;
  int asked = 0;
  Completer<void>? held;
  bool broken = false;

  /// Its timeline fails, as an on-device bridge's can; or never comes.
  bool unreadable = false;
  Completer<void>? silent;

  /// Its pages come back with nothing and no end.
  bool stuck = false;
  final changes = StreamController<void>.broadcast();

  String body(int n) => "$name $n";

  /// Message 0 is the newest.
  DateTime at(int n) => start.subtract((ago ?? Duration.zero) + every * n);
}

class _Session extends MockLoom {
  new(this.busy, this.quiet, {this.swapped = false}) : super(now: start) {
    // The preview counts the unread on the chat's first room, two of them from
    // these.
    for (final MapEntry(key: id, value: room) in {
      (swapped ? _quiet : _busy): busy,
      (swapped ? _busy : _quiet): quiet,
    }.entries) {
      receive(id, room.body(0), room.at(0));
    }
  }

  static const _busy = "!ines-chat:example.org";
  static const _quiet = "!ines-discord:example.org";
  final _Room busy;
  final _Room quiet;

  /// The quiet network is the chat's first room, and the unread are there.
  final bool swapped;

  /// The rooms the account was told are read.
  final read = <_Room>{};

  _Room? _of(String id) => switch (id) {
    _busy => swapped ? quiet : busy,
    _quiet => swapped ? busy : quiet,
    _ => null,
  };

  @override
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  }) {
    if (_of(roomId) case final room?) read.add(room);
    return super.markRead(roomId: roomId, private: private, upTo: upTo);
  }

  TimelineEntry _entry(_Room room, int n) => TimelineEntry(
    id: "${room.name}-$n",
    eventId: "\$${room.name}-$n",
    body: room.body(n),
    ts: BigInt.from(room.at(n).millisecondsSinceEpoch),
    sender: "@ines:example.org",
    isOwn: false,
    kind: "text",
    edited: false,
    readBy: const [],
    readReceipts: const [],
    reactions: const {},
    myReactions: const [],
    reactionStates: const {},
    reactionBridge: const {},
    tapbacks: const {},
  );

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) {
    final _Room? room = _of(roomId);
    if (room == null) return super.timeline(roomId: roomId);
    if (room.unreadable) return Stream.error(StateError("no bridge"));
    List<TimelineEntry> now() => [
      for (var n = room.loaded - 1; n >= 0; n--) _entry(room, n),
    ];
    late final StreamController<List<TimelineEntry>> out;
    StreamSubscription<void>? changes;
    out = StreamController(
      onListen: () async {
        if (room.silent case final silent?) await silent.future;
        out.add(now());
        changes = room.changes.stream.listen((_) => out.add(now()));
      },
      onCancel: () => changes?.cancel(),
    );
    return out.stream;
  }

  @override
  Future<bool> paginateBack({
    required String roomId,
    required int count,
  }) async {
    final _Room? room = _of(roomId);
    if (room == null) return true;
    room.asked++;
    if (room.broken) throw StateError("no connection");
    if (room.held case final held?) await held.future;
    if (room.stuck) return false;
    room.loaded = (room.loaded + count).clamp(0, room.count);
    room.changes.add(null);
    return room.loaded == room.count;
  }
}

/// Half an hour between messages: a page covers 15 hours.
_Room _busyRoom({int count = 300}) =>
    _Room("Busy", every: const Duration(minutes: 30), count: count);

/// A week between messages: a page covers seven months.
_Room _quietRoom({Duration ago = const Duration(hours: 1), int count = 100}) =>
    _Room("Quiet", every: const Duration(days: 7), count: count, ago: ago);

/// A message wholly on screen, above the newest.
Finder onScreen(WidgetTester t) {
  final Rect view = t.getRect(
    find.byWidgetPredicate((w) => w is ScrollView && w.reverse),
  );
  return [for (var n = 0; n < 90; n++) find.text("Busy $n", findRichText: true)]
      .firstWhere(
        (f) =>
            f.evaluate().length == 1 &&
            t.getTopLeft(f).dy > view.top + 60 &&
            t.getBottomLeft(f).dy < view.bottom - 120,
      );
}

@Dependencies([shownTimeline, ChatHistory])
void main() {
  Future<void> open(
    WidgetTester t,
    _Session session, {
    List<(String, String)> matches = const [],
    // As from the inbox, which has the rooms before any chat opens.
    bool inbox = false,
  }) async {
    await t.binding.setSurfaceSize(const Size(440, 500));
    addTearDown(() => t.binding.setSurfaceSize(null));
    addTearDown(session.busy.changes.close);
    addTearDown(session.quiet.changes.close);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: Consumer(
            builder: (_, ref, _) =>
                !inbox || ref.watch(unifiedRoomsProvider(session)).hasValue
                ? Conversation(
                    person: session.book.contacts.firstWhere(
                      (p) => p.id == "ines",
                    ),
                    matches: matches,
                  )
                : const SizedBox(),
          ),
        ),
      ),
    );
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  @Dependencies([shownTimeline])
  List<Event> shown(WidgetTester t) =>
      chatContainer(t).read(shownTimelineProvider).events.toList();

  @Dependencies([shownTimeline])
  Iterable<String> bodies(WidgetTester t) => shown(t).map((e) => e.body);

  ScrollController scroll(WidgetTester t) => t
      .widget<ScrollView>(
        find.byWidgetPredicate((w) => w is ScrollView && w.reverse),
      )
      .controller!;

  Future<void> scrollUp(WidgetTester t) async {
    final ScrollController at = scroll(t);
    at.jumpTo(at.position.maxScrollExtent);
    await settle(t);
  }

  /// Nothing the chat shows is older than a message either room has yet to
  /// load.
  @Dependencies([shownTimeline])
  void complete(WidgetTester t, _Session session) {
    final DateTime oldest = shown(t).first.time;
    for (final _Room room in [session.busy, session.quiet]) {
      if (room.loaded == room.count) continue;
      // The next message it has yet to load is older than all that shows.
      check(room.at(room.loaded).isBefore(oldest)).isTrue();
    }
  }

  testWidgets("a merged chat shows only as far back as both networks have", (
    t,
  ) async {
    final session = _Session(
      _busyRoom()..loaded = 30,
      _quietRoom()..loaded = 30,
    );
    await open(t, session);
    await settle(t);
    check(bodies(t)).contains("Busy 29");
    check(bodies(t)).contains("Quiet 0");
    // Months old, with the busy network loaded back 15 hours.
    check(bodies(t)).not((b) => b.contains("Quiet 3"));
    complete(t, session);
  });

  testWidgets("scrolling up asks only the network that is behind", (t) async {
    final session = _Session(
      _busyRoom()..loaded = 30,
      _quietRoom()..loaded = 30,
    );
    await open(t, session);
    await settle(t);
    await scrollUp(t);
    check(session.busy.asked).isGreaterThan(0);
    check(session.quiet.asked).equals(0);
    check(shown(t).length).isGreaterThan(50);
    complete(t, session);
  });

  testWidgets("a quiet network is not asked until history reaches it", (
    t,
  ) async {
    final session = _Session(
      _busyRoom()..loaded = 30,
      _quietRoom(ago: const Duration(days: 3)),
    );
    await open(t, session);
    await settle(t);
    check(session.quiet.asked).equals(0);
    for (var i = 0; i < 8 && session.quiet.asked == 0; i++) {
      await scrollUp(t);
    }
    check(session.quiet.asked).isGreaterThan(0);
    await scrollUp(t);
    check(bodies(t)).contains("Quiet 0");
    complete(t, session);
  });

  testWidgets("what is cached shows at once, waiting on no network", (t) async {
    final Completer<void> slow = Completer();
    final session = _Session(
      _busyRoom()
        ..loaded = 30
        ..held = slow,
      _quietRoom()
        ..loaded = 30
        ..held = slow,
    );
    await open(t, session);
    for (var i = 0; i < 3; i++) {
      await t.pump();
    }
    check(find.text("Busy 0", findRichText: true).evaluate()).isNotEmpty();
    check(find.text("Quiet 0", findRichText: true).evaluate()).isNotEmpty();
    slow.complete();
    await settle(t);
  });

  testWidgets("a chat with nothing loaded shows both networks together", (
    t,
  ) async {
    final Completer<void> slow = Completer();
    final session = _Session(_busyRoom(), _quietRoom()..held = slow);
    await open(t, session);
    await t.pump(const Duration(milliseconds: 500));
    check(bodies(t)).isEmpty();
    slow.complete();
    await settle(t);
    check(bodies(t)).contains("Busy 0");
    check(bodies(t)).contains("Quiet 0");
  });

  testWidgets("a network that never answers doesn't stall the other", (
    t,
  ) async {
    final Completer<void> never = Completer();
    final session = _Session(_busyRoom(count: 80), _quietRoom()..held = never);
    await open(t, session);
    await t.pump(const Duration(seconds: 4));
    await settle(t);
    check(bodies(t)).contains("Busy 0");
    for (var i = 0; i < 4; i++) {
      await scrollUp(t);
    }
    check(shown(t).length).equals(80);
    check(find.text("Still waiting for older messages from Discord").evaluate())
        .isNotEmpty();
    never.complete();
    await settle(t);
  });

  testWidgets("a network that fails is said so, and can be tried again", (
    t,
  ) async {
    final session = _Session(
      _busyRoom(count: 40)..loaded = 30,
      _quietRoom()..broken = true,
    );
    await open(t, session);
    await settle(t);
    await scrollUp(t);
    check(shown(t).length).equals(40);
    final Finder said = find.text("Couldn't load older messages from Discord");
    check(said.evaluate()).isNotEmpty();
    session.quiet.broken = false;
    await scrollUp(t);
    await t.tap(find.text("Try again"));
    await settle(t);
    check(said.evaluate()).isEmpty();
    check(bodies(t)).contains("Quiet 0");
  });

  testWidgets("what is being read holds still as a slow network arrives", (
    t,
  ) async {
    final Completer<void> slow = Completer();
    final session = _Session(
      _busyRoom()..loaded = 90,
      _quietRoom(ago: const Duration(hours: 10))..held = slow,
    );
    await open(t, session);
    await t.pump(const Duration(seconds: 7));
    await settle(t);
    final ScrollController at = scroll(t);
    // Above where the slow network's newest message goes.
    at.jumpTo(at.position.minScrollExtent + 2200);
    await settle(t);
    final Finder reading = onScreen(t);
    final double top = t.getTopLeft(reading).dy;
    slow.complete();
    await settle(t);
    check(session.quiet.loaded).isGreaterThan(0);
    check(t.getTopLeft(reading).dy).equals(top);
  });

  testWidgets("a network still coming doesn't move someone reading", (t) async {
    final Completer<void> slow = Completer();
    final session = _Session(
      _busyRoom()..loaded = 90,
      _quietRoom(ago: const Duration(hours: 10))..held = slow,
    );
    await open(t, session);
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    check(session.quiet.asked).equals(1);
    final ScrollController at = scroll(t);
    at.jumpTo(at.position.minScrollExtent + 2200);
    await t.pump(const Duration(milliseconds: 500));
    final Finder reading = onScreen(t);
    final double top = t.getTopLeft(reading).dy;
    slow.complete();
    await settle(t);
    check(t.getTopLeft(reading).dy).equals(top);
    // Back at the newest message, it is all there.
    at.jumpTo(at.position.minScrollExtent);
    await settle(t);
    check(bodies(t)).contains("Quiet 0");
  });

  testWidgets("a message far back in the quiet network can be jumped to", (
    t,
  ) async {
    final session = _Session(
      _busyRoom(count: 2000)..loaded = 30,
      _quietRoom()..loaded = 30,
    );
    await open(t, session);
    await settle(t);
    unawaited(
      chatContainer(t)
          .read(chatHistoryProvider.notifier)
          .openMessage(room: _Session._quiet, id: r"$Quiet-4"),
    );
    await settle(t);
    await settle(t);
    check(find.text("Quiet 4", findRichText: true).evaluate()).isNotEmpty();
  });

  testWidgets("a search hit not yet loaded is found in its own network", (
    t,
  ) async {
    final session = _Session(
      _busyRoom(count: 2000)..loaded = 30,
      _quietRoom()..loaded = 3,
    );
    await open(t, session, matches: const [(_Session._quiet, r"$Quiet-5")]);
    await settle(t);
    await settle(t);
    check(find.text("Quiet 5", findRichText: true).evaluate()).isNotEmpty();
  });

  testWidgets("a chat of one network at a time shows all it has", (t) async {
    final session = _Session(
      _busyRoom()..loaded = 30,
      _quietRoom()..loaded = 30,
    );
    await open(t, session);
    await settle(t);
    check(clock.now().isAfter(shown(t).first.time)).isTrue();
    complete(t, session);
  });

  const couldNot = "Couldn't load messages from Discord";

  testWidgets("a network whose messages fail to load is said so", (t) async {
    final _Room quiet = _quietRoom()..unreadable = true;
    final session = _Session(_busyRoom()..loaded = 30, quiet);
    await open(t, session);
    await settle(t);
    check(find.text("Busy 0", findRichText: true).evaluate()).isNotEmpty();
    check(find.text(couldNot).evaluate()).length.equals(1);
    // Its latest message is an hour old: history goes on past it.
    await scrollUp(t);
    check(bodies(t)).contains("Busy 40");

    quiet
      ..unreadable = false
      ..loaded = 1;
    await t.tap(find.text("Try again"));
    await settle(t);
    check(find.text(couldNot).evaluate()).isEmpty();
  });

  testWidgets("a network that failed to load is read again by itself", (
    t,
  ) async {
    final _Room quiet = _quietRoom()..unreadable = true;
    final session = _Session(_busyRoom()..loaded = 30, quiet);
    await open(t, session);
    await settle(t);
    quiet
      ..unreadable = false
      ..loaded = 1;
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    check(find.text(couldNot).evaluate()).isEmpty();
    check(bodies(t)).contains("Quiet 0");
  });

  testWidgets("a network slow to load is waited for in words", (t) async {
    final silent = Completer<void>();
    final _Room quiet = _quietRoom()
      ..loaded = 1
      ..silent = silent;
    final session = _Session(_busyRoom()..loaded = 30, quiet);
    await open(t, session);
    await t.pump(const Duration(seconds: 7));
    const waiting = "Still waiting for messages from Discord";
    check(find.text(waiting).evaluate()).length.equals(1);
    await scrollUp(t);
    check(bodies(t)).contains("Busy 40");

    final Finder read = onScreen(t);
    final Offset was = t.getTopLeft(read);
    silent.complete();
    await settle(t);
    check(find.text(waiting).evaluate()).isEmpty();
    check(t.getTopLeft(read)).equals(was);
  });

  testWidgets("pages with nothing in them don't hide the other network", (
    t,
  ) async {
    final _Room quiet = _quietRoom()
      ..loaded = 1
      ..stuck = true;
    final session = _Session(_busyRoom()..loaded = 30, quiet);
    await open(t, session);
    await settle(t);
    await scrollUp(t);
    await scrollUp(t);
    check(bodies(t)).contains("Busy 40");
  });

  testWidgets("a silent network is waited for once, not at every page", (
    t,
  ) async {
    final silent = Completer<void>();
    final _Room quiet = _quietRoom()..silent = silent;
    final session = _Session(_busyRoom()..loaded = 30, quiet);
    await open(t, session);
    await t.pump(const Duration(seconds: 7));
    await settle(t);
    await scrollUp(t);
    final int asked = session.busy.asked;
    final ScrollController at = scroll(t);
    at.jumpTo(at.position.maxScrollExtent);
    // Well under the time a room gets to show what it has.
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    check(session.busy.asked).isGreaterThan(asked);
    silent.complete();
    await settle(t);
  });

  testWidgets("nothing offers to retry what is still on its way", (t) async {
    final silent = Completer<void>();
    final Completer<void> never = Completer();
    final session = _Session(
      _busyRoom(count: 80),
      _quietRoom()..silent = silent,
    );
    await open(t, session);
    await t.pump(const Duration(seconds: 7));
    await settle(t);
    final Finder waiting = find.text("Still waiting for messages from Discord");
    check(waiting.evaluate()).length.equals(1);
    // A button that would do nothing is not one.
    check(
      find.ancestor(of: waiting, matching: find.byType(InkWell)).evaluate(),
    ).isEmpty();
    silent.complete();
    await settle(t);

    session.quiet.held = never;
    for (var i = 0; i < 4; i++) {
      await scrollUp(t);
    }
    await t.pump(const Duration(seconds: 7));
    await settle(t);
    check(
      find.text("Still waiting for older messages from Discord").evaluate(),
    ).isNotEmpty();
    check(find.text("Try again").evaluate()).isEmpty();
    never.complete();
    await settle(t);
  });

  testWidgets("one network's chip says nothing of another's older pages", (
    t,
  ) async {
    final session = _Session(
      _busyRoom(count: 40)..loaded = 30,
      _quietRoom()..broken = true,
    );
    await open(t, session);
    await settle(t);
    await scrollUp(t);
    final Finder said = find.text("Couldn't load older messages from Discord");
    check(said.evaluate()).isNotEmpty();
    final Control prefs = chatContainer(t).read(controlProvider(session));
    await prefs.set("combined", false);
    addTearDown(() => prefs.set("combined", null));
    await settle(t);
    await scrollUp(t);
    check(bodies(t)).not((b) => b.contains("Quiet 0"));
    check(said.evaluate()).isEmpty();
  });

  testWidgets("unread messages held back stay unread until they show", (
    t,
  ) async {
    final session = _Session(
      _busyRoom()..loaded = 30,
      _quietRoom()..loaded = 30,
      swapped: true,
    );
    await open(t, session, inbox: true);
    await settle(t);
    // Unread ones are weeks older than the busy network reaches.
    check(bodies(t)).not((b) => b.contains("Quiet 1"));
    check(session.read).not((r) => r.contains(session.quiet));
    check(session.read).contains(session.busy);

    // The pill leads to it, and having it in the chat reads the room.
    await t.tap(find.textContaining("unread since"));
    for (var i = 0; i < 6; i++) {
      await settle(t);
    }
    check(bodies(t)).contains("Quiet 1");
    final ScrollController at = scroll(t);
    at.jumpTo(at.position.minScrollExtent);
    await settle(t);
    check(session.read).contains(session.quiet);
  });

  testWidgets("a network wholly held back keeps its unread", (t) async {
    final session = _Session(
      _busyRoom()..loaded = 30,
      _quietRoom(ago: const Duration(days: 3))..loaded = 30,
      swapped: true,
    );
    await open(t, session, inbox: true);
    await settle(t);
    check(bodies(t)).not((b) => b.contains("Quiet 0"));
    check(session.read).not((r) => r.contains(session.quiet));
  });
}

import "dart:async";
import "dart:convert";
import "dart:ui" show Tristate;

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart" hide expect;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/composer/presentation/attach_panel.dart";
import "package:loom_ui_shell/src/features/composer/presentation/poll_form.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/poll_card.dart";
import "package:loom_ui_shell/src/features/inbox/data/room_list.dart";
import "package:loom_ui_shell/src/features/networks/chat_adapter.dart";
import "package:loom_ui_shell/src/features/networks/matrix_chat.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/people/application/room_admin.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/data/live_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

import "imessage_fake.dart";

RoomSummary _room({
  String id = "!lunch:example.org",
  bool polls = true,
  bool ends = true,
  bool hides = true,
  bool onDevice = false,
  String network = "matrix",
  int answers = 20,
  int length = 200,
  bool repeats = true,
}) => RoomSummary(
  faces: const [],
  reactions: true,
  id: id,
  name: "Lunch",
  lastRead: false,
  unread: BigInt.zero,
  previewSettled: true,
  encrypted: false,
  network: network,
  dmIdentifiers: const [],
  isDirect: false,
  markedUnread: false,
  invite: false,
  isSpace: false,
  isChannel: false,
  isBridgeBot: false,
  favourite: false,
  lowPriority: false,
  muted: false,
  archived: false,
  localBridge: onDevice,
  polls: polls,
  pollEnds: ends,
  hiddenPolls: hides,
  pollMaxAnswers: answers,
  pollAnswerLength: length,
  pollRepeats: repeats,
);

/// The preview with [row] as its chat with Ines, counting ended polls.
class _Polling extends MockLoom {
  new([this.row = _room]);
  RoomSummary Function({String id}) row;
  final _changed = StreamController<void>.broadcast();

  /// The chat is told to be as [next] says from now on.
  void become(RoomSummary Function({String id}) next) {
    row = next;
    _changed.add(null);
  }

  final ended = <String>[];
  final started = <PollDraft>[];
  bool refuses = false;

  String get _ines =>
      book.contacts.firstWhere((p) => p.id == "ines").routes.first.roomId;

  @override
  Stream<List<RoomSummary>> rooms() {
    final out = StreamController<List<RoomSummary>>();
    var last = const <RoomSummary>[];
    void tell() => out.add([
      for (final r in last)
        if (r.id == _ines) row(id: r.id) else r,
    ]);
    final from = <StreamSubscription<void>>[];
    out
      ..onListen = () {
        from
          ..add(
            super.rooms().listen((rows) {
              last = rows;
              tell();
            }),
          )
          ..add(_changed.stream.listen((_) => tell()));
      }
      ..onCancel = () {
        for (final sub in from) {
          unawaited(sub.cancel());
        }
      };
    return out.stream;
  }

  @override
  Future<void> sendPoll({
    required String roomId,
    required PollDraft poll,
  }) async {
    if (refuses) throw StateError("refused");
    started.add(poll);
    await super.sendPoll(roomId: roomId, poll: poll);
  }

  @override
  Future<void> endPoll({required String roomId, required String itemId}) async {
    ended.add(itemId);
    await super.endPoll(roomId: roomId, itemId: itemId);
  }
}

Event _poll({
  bool own = false,
  bool ended = false,
  bool sent = true,
  String room = "!lunch:example.org",
}) => Event(
  id: "poll",
  roomId: room,
  eventId: sent ? r"$poll" : null,
  body: "Where for lunch?",
  time: DateTime(2026),
  delivery: own ? Delivery.sent : Delivery.received,
  sender: "@noor:example.org",
  kind: "poll",
  poll: Poll(
    question: "Where for lunch?",
    answers: const [PollAnswer(id: "1", text: "Soup", voters: [], mine: false)],
    maxSelections: 1,
    revealed: true,
    ended: ended,
  ),
);

const RoomPowers _moderator = RoomPowers(
  native: true,
  joinRule: "invite",
  joinRuleChoices: [],
  restrictedSpaces: [],
  historyVisibility: "shared",
  canSetHistory: false,
  canSetAlias: false,
  canUnban: false,
  canEdit: true,
  canDeleteOwn: true,
  canDeleteOthers: true,
);

/// Opens the chat with Ines on [session]. [events] stands in for what the
/// room holds, or null for the preview's own timeline.
Future<void> _open(
  WidgetTester t,
  _Polling session, {
  List<Event>? events,
  RoomPowers? powers,
}) async {
  await t.binding.setSurfaceSize(const Size(440, 900));
  addTearDown(() => t.binding.setSurfaceSize(null));
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel("com.llfbandit.record/messages"),
    (_) async => null,
  );
  final Contact person = session.book.contacts.firstWhere(
    (p) => p.id == "ines",
  );
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...previewOverrides(session),
        if (events != null)
          mergedConversationProvider(
            session,
            person.id,
          ).overrideWithValue(AsyncData(events.toIList())),
        if (powers != null)
          roomPowersProvider.overrideWith((ref, key) async => powers),
      ],
      child: MaterialApp(
        home: Conversation(
          person: person,
          initialRoom: person.routes.first.roomId,
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

/// The open attach panel animates for as long as it has no photos, so
/// nothing settles over it.
Future<void> _beat(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

/// Opens the form the way a person does, from the attach panel.
Future<void> _openForm(WidgetTester t) async {
  await t.tap(find.byTooltip("Attachments"));
  await _beat(t);
  await t.tap(find.text("Poll"));
  await _beat(t);
}

Finder _field(String label) => find.widgetWithText(TextField, label);
Finder _button(String label) => find.widgetWithText(FilledButton, label);
bool _enabled(WidgetTester t, String label) =>
    t.widget<FilledButton>(_button(label)).onPressed != null;

Widget _form({
  required Future<bool> Function(PollDraft) onSend,
  bool canHide = true,
  RoomSummary? room,
}) => MaterialApp(
  home: Builder(
    builder: (c) => Scaffold(
      body: TextButton(
        onPressed: () => showPollForm(
          c,
          takes: ValueNotifier((canHide: canHide, limits: pollLimits(room))),
          onSend: onSend,
        ),
        child: const Text("Open"),
      ),
    ),
  ),
);

void main() {
  test("polls are offered only by a Matrix chat whose network has them", () {
    final matrix = MatrixChatAdapter(MockLoom());
    check(matrix.canPoll(_room())).isTrue();
    check(matrix.canPoll(_room(polls: false))).isFalse();
    // Its messages are kept on another device (#146).
    check(matrix.canPoll(_room(onDevice: true))).isFalse();
    check(matrix.canEndPoll(_poll(), _room(onDevice: true))).isFalse();
    // A chat that is not in the list yet: nothing says it takes one.
    check(matrix.canPoll(null)).isFalse();

    // An open poll with an ID, where the network carries its end.
    check(matrix.canEndPoll(_poll(), _room())).isTrue();
    check(matrix.canEndPoll(_poll(ended: true), _room())).isFalse();
    check(matrix.canEndPoll(_poll(sent: false), _room())).isFalse();
    check(matrix.canEndPoll(_poll(), _room(ends: false))).isFalse();
    check(matrix.canEndPoll(_poll(), _room(polls: false))).isFalse();
    check(matrix.canEndPoll(_poll(), null)).isFalse();

    // iMessage and read-only chats have no polls to start or end.
    final network = OpenBubblesNetwork();
    addTearDown(network.dispose);
    final session = MockLoom();
    final prefs = Control(session.userId(), null);
    addTearDown(prefs.dispose);
    final ChatAdapter local = ImessageAdapter(
      session,
      prefs,
      network,
      null,
    ).chat;
    for (final RoomSummary room in [
      appleRoom(robin),
      archiveRoom("!a", "The hike"),
    ]) {
      check(local.canPoll(room)).isFalse();
      check(local.canEndPoll(_poll(), room)).isFalse();
    }
  });

  test("a room list saved before polls could be started still loads", () async {
    const user = "@sam:example.org";
    Map<String, Object?> row(String id, String net) => {
      "id": id,
      "name": id,
      "unread": 0,
      "e2ee": true,
      "net": net,
      "host": "local",
      "dm": true,
    };
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await PrefsStorage(prefs).write(
      roomCacheKey(user),
      jsonEncode([
        row("!plain", "matrix"),
        row("!bridged", "signal"),
        {
          ...row("!told", "signal"),
          "poll": true,
          "pollEnd": true,
          "pollHide": false,
          "pollMax": 10,
          "pollLen": 100,
          "pollRep": true,
        },
      ]),
      offlineCache,
    );
    final session = LiveSession.restoring(user, "phone", () async => null);
    final container = ProviderContainer.test(
      overrides: [
        deviceSettingsProvider.overrideWithValue(prefs),
        accountProvider.overrideWithBuild((_, _) async => session),
      ],
    );
    final ProviderSubscription<AsyncValue<IList<RoomSummary>>> rooms = container
        .listen(roomListProvider(session), (_, _) {});
    await container.pump();
    await pumpEventQueue();
    check([
      for (final r in rooms.read().requireValue)
        (r.id, r.polls, r.pollEnds, r.hiddenPolls, pollLimits(r)),
    ]).deepEquals([
      (
        "!plain",
        true,
        true,
        true,
        (answers: 20, length: 200, repeat: true, network: null),
      ),
      // Offered once the live list says the bridge has them.
      (
        "!bridged",
        false,
        false,
        false,
        (answers: 20, length: 200, repeat: false, network: "Signal"),
      ),
      (
        "!told",
        true,
        true,
        false,
        (answers: 10, length: 100, repeat: true, network: "Signal"),
      ),
    ]);
  });

  for (final scale in [1.0, 1.3, 2.0]) {
    testWidgets("every way to attach fits a narrow phone at $scale text", (
      t,
    ) async {
      await t.binding.setSurfaceSize(const Size(360, 700));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final picked = <String>[];
      await t.pumpWidget(
        MaterialApp(
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                height: 300,
                child: AttachPanel(
                  picks: const [],
                  library: const [],
                  onToggle: (_) {},
                  onBrowse: () {},
                  onAction: picked.add,
                  poll: true,
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      // An overflow would have thrown.
      const all = ["Camera", "File", "Location", "Poll", "Contact"];
      for (final name in all) {
        check(because: name, find.text(name)).findsOne();
        check(t.getSize(find.byTooltip(name))).has((s) => s.height, "height")
          ..isGreaterOrEqual(48)
          ..isLessThan(90);
        await t.tap(find.text(name));
      }
      check(picked).deepEquals(all);
    });
  }

  testWidgets("Send waits for a question and an answer", (t) async {
    final sent = <PollDraft>[];
    await t.pumpWidget(
      _form(
        onSend: (poll) async {
          sent.add(poll);
          return true;
        },
      ),
    );
    await t.tap(find.text("Open"));
    await t.pumpAndSettle();
    check(_enabled(t, "Send")).isFalse();
    await t.enterText(_field("Question"), " Where for lunch? ");
    await t.pump();
    check(_enabled(t, "Send")).isFalse();
    await t.enterText(_field("Answer 1"), "   ");
    await t.pump();
    check(_enabled(t, "Send")).isFalse();
    await t.enterText(_field("Answer 2"), "Soup");
    await t.pump();
    check(_enabled(t, "Send")).isTrue();
    await t.enterText(_field("Question"), "  ");
    await t.pump();
    check(_enabled(t, "Send")).isFalse();
    await t.enterText(_field("Question"), " Where for lunch? ");
    await t.pump();
    await t.tap(_button("Send"));
    await t.pumpAndSettle();
    final PollDraft poll = sent.single;
    check((poll.question, poll.maxSelections, poll.disclosed))
        .equals(("Where for lunch?", 1, true));
    check(poll.answers).deepEquals(["Soup"]);
    check(find.byType(PollForm)).findsNothing();
  });

  testWidgets("answers are added and removed, and both choices go along", (
    t,
  ) async {
    final sent = <PollDraft>[];
    await t.pumpWidget(
      _form(
        onSend: (poll) async {
          sent.add(poll);
          return true;
        },
      ),
    );
    await t.tap(find.text("Open"));
    await t.pumpAndSettle();
    await t.enterText(_field("Question"), "Lunch?");
    await t.enterText(_field("Answer 1"), "Noodles");
    await t.enterText(_field("Answer 2"), "Tacos");
    await t.tap(find.text("Add answer"));
    await t.pumpAndSettle();
    await t.enterText(_field("Answer 3"), "Soup");
    // The one taken out goes, and the rest keep their words.
    await t.tap(find.byTooltip("Remove answer 2"));
    await t.pumpAndSettle();
    check(_field("Answer 3")).findsNothing();
    check(find.text("Soup")).findsOne();
    await t.ensureVisible(find.text("Allow several answers"));
    await t.tap(find.text("Allow several answers"));
    await t.ensureVisible(find.text("Hide results until it ends"));
    await t.tap(find.text("Hide results until it ends"));
    await t.pump();
    await t.tap(_button("Send"));
    await t.pumpAndSettle();
    final PollDraft poll = sent.single;
    check(poll.answers).deepEquals(["Noodles", "Soup"]);
    check((poll.maxSelections, poll.disclosed)).equals((2, false));
  });

  testWidgets("a poll takes no more than 20 answers and keeps one", (t) async {
    await t.pumpWidget(_form(canHide: false, onSend: (_) async => true));
    await t.tap(find.text("Open"));
    await t.pumpAndSettle();
    // Nothing offers what the chat's network leaves out.
    check(find.text("Hide results until it ends")).findsNothing();
    await t.tap(find.byTooltip("Remove answer 1"));
    await t.pumpAndSettle();
    check(find.byTooltip("Remove answer 1")).findsNothing();
    for (var i = 1; i < 20; i++) {
      await t.ensureVisible(find.text("Add answer"));
      await t.pumpAndSettle();
      await t.tap(find.text("Add answer"));
      await t.pumpAndSettle();
    }
    check(_field("Answer 20")).findsOne();
    check(find.text("Add answer")).findsNothing();
    check(find.text("Polls here have up to 20 answers.")).findsOne();
  });

  testWidgets("a poll keeps to what the chat's network takes", (t) async {
    final sent = <PollDraft>[];
    await t.pumpWidget(
      _form(
        room: _room(
          network: "whatsapp",
          answers: 3,
          length: 10,
          repeats: false,
        ),
        onSend: (poll) async {
          sent.add(poll);
          return true;
        },
      ),
    );
    await t.tap(find.text("Open"));
    await t.pumpAndSettle();
    await t.enterText(_field("Question"), "Lunch?");
    await t.enterText(_field("Answer 1"), "Yes");
    await t.enterText(_field("Answer 2"), " Yes ");
    await t.pumpAndSettle();
    const same = "Each answer must be different on WhatsApp.";
    check(find.text(same)).findsOne();
    check(_enabled(t, "Send")).isFalse();

    // Characters, not the UTF-16 units each takes.
    await t.enterText(_field("Answer 2"), "🍜" * 11);
    await t.pumpAndSettle();
    const long = "At most 10 characters on WhatsApp.";
    check(find.text(same)).findsNothing();
    check(find.text(long)).findsOne();
    check(_enabled(t, "Send")).isFalse();
    await t.enterText(_field("Answer 2"), "🍜" * 10);
    await t.pumpAndSettle();
    check(find.text(long)).findsNothing();

    await t.tap(find.text("Add answer"));
    await t.pumpAndSettle();
    check(find.text("Add answer")).findsNothing();
    check(find.text("Polls on WhatsApp have up to 3 answers.")).findsOne();
    await t.enterText(_field("Answer 3"), "yes");
    await t.pumpAndSettle();
    await t.tap(_button("Send"));
    await t.pumpAndSettle();
    check(sent.single.answers).deepEquals(["Yes", "🍜" * 10, "yes"]);
  });

  testWidgets("two answers may read the same where the network lets them", (
    t,
  ) async {
    await t.pumpWidget(_form(onSend: (_) async => true));
    await t.tap(find.text("Open"));
    await t.pumpAndSettle();
    await t.enterText(_field("Question"), "Lunch?");
    await t.enterText(_field("Answer 1"), "Yes");
    await t.enterText(_field("Answer 2"), "Yes");
    await t.pumpAndSettle();
    check(_enabled(t, "Send")).isTrue();
  });

  testWidgets("a poll that was not taken stays written, and leaving asks", (
    t,
  ) async {
    var takes = false;
    await t.pumpWidget(_form(onSend: (_) async => takes));
    await t.tap(find.text("Open"));
    await t.pumpAndSettle();
    await t.enterText(_field("Question"), "Lunch?");
    await t.enterText(_field("Answer 1"), "Soup");
    await t.pump();
    await t.tap(_button("Send"));
    await t.pumpAndSettle();
    check(find.text("Poll not sent. Try again.")).findsOne();
    check(find.text("Soup")).findsOne();

    await t.tap(find.byTooltip("Close"));
    await t.pumpAndSettle();
    check(find.text("Discard this poll?")).findsOne();
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    check(find.text("Soup")).findsOne();

    takes = true;
    await t.tap(_button("Send"));
    await t.pumpAndSettle();
    check(find.byType(PollForm)).findsNothing();

    // Nothing written: nothing to ask about.
    await t.tap(find.text("Open"));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Close"));
    await t.pumpAndSettle();
    check(find.byType(PollForm)).findsNothing();
  });

  testWidgets("the form a chat opens has that chat's limits", (t) async {
    final session = _Polling(
      ({id = ""}) => _room(id: id, network: "whatsapp", answers: 2),
    );
    await _open(t, session);
    await _openForm(t);
    check(find.text("Add answer")).findsNothing();
    check(find.text("Polls on WhatsApp have up to 2 answers.")).findsOne();
  });

  testWidgets("the form follows the chat's limits while it is open", (t) async {
    final session = _Polling();
    await _open(t, session);
    await _openForm(t);
    await t.enterText(_field("Question"), "Lunch?");
    await t.enterText(_field("Answer 1"), "Noodles");
    await t.enterText(_field("Answer 2"), "Noodles");
    await t.tap(find.text("Add answer"));
    await _beat(t);
    await t.enterText(_field("Answer 3"), "Soup");
    check(_enabled(t, "Send")).isTrue();

    // A bridge joins, or says what it takes only now.
    session.become(
      ({id = ""}) => _room(
        id: id,
        network: "whatsapp",
        answers: 2,
        repeats: false,
        hides: false,
      ),
    );
    await _beat(t);
    await _beat(t);
    check(find.text("Polls on WhatsApp have up to 2 answers.")).findsOne();
    check(find.text("Each answer must be different on WhatsApp.")).findsOne();
    check(_enabled(t, "Send")).isFalse();
    await t.enterText(_field("Answer 2"), "Tacos");
    await _beat(t);
    // Still one too many.
    check(_enabled(t, "Send")).isFalse();
    await t.tap(find.byTooltip("Remove answer 1"));
    await _beat(t);
    check(_enabled(t, "Send")).isTrue();
    await t.tap(_button("Send"));
    await _beat(t);
    final PollDraft poll = session.started.single;
    check(poll.answers).deepEquals(["Tacos", "Soup"]);
    check(poll.disclosed).isTrue();
  });

  testWidgets("results that can't be hidden any more are sent open only once "
      "the person knows", (t) async {
    final session = _Polling();
    final Finder choice = find.text("Hide results until it ends");
    final Finder news = find.textContaining(
      "The results can't be hidden on WhatsApp.",
    );
    final Finder again = find.textContaining("Press Send again");
    void hides(bool on) => session.become(
      ({id = ""}) => _room(id: id, network: "whatsapp", hides: on),
    );
    await _open(t, session);
    await _openForm(t);
    await t.enterText(_field("Question"), "Lunch?");
    await t.enterText(_field("Answer 1"), "Noodles");
    await t.enterText(_field("Answer 2"), "Soup");
    // Someone who never hid them is told nothing.
    hides(false);
    await _beat(t);
    await _beat(t);
    check(choice).findsNothing();
    check(news).findsNothing();
    hides(true);
    await _beat(t);
    await _beat(t);
    await t.ensureVisible(choice);
    await _beat(t);
    await t.tap(choice);
    await _beat(t);
    check(news).findsNothing();

    // Said at once, beside the button, and the first press only asks.
    hides(false);
    await _beat(t);
    await _beat(t);
    check(choice).findsNothing();
    check(news.hitTestable()).findsOne();
    check(again).findsNothing();
    await t.tap(_button("Send"));
    await _beat(t);
    check(session.started).isEmpty();
    check(again.hitTestable()).findsOne();

    // They can be hidden after all, as was asked. That it changes once more
    // is news again.
    hides(true);
    await _beat(t);
    await _beat(t);
    check(choice).findsOne();
    check(news).findsNothing();
    hides(false);
    await _beat(t);
    await _beat(t);
    await t.tap(_button("Send"));
    await _beat(t);
    check(session.started).isEmpty();
    await t.tap(_button("Send"));
    await _beat(t);
    check(session.started.single.disclosed).isTrue();
  });

  testWidgets("a poll that failed hidden doesn't go out open unsaid", (
    t,
  ) async {
    final session = _Polling()..refuses = true;
    await _open(t, session);
    await _openForm(t);
    await t.enterText(_field("Question"), "Lunch?");
    await t.enterText(_field("Answer 1"), "Soup");
    await t.ensureVisible(find.text("Hide results until it ends"));
    await _beat(t);
    await t.tap(find.text("Hide results until it ends"));
    await _beat(t);
    await t.tap(_button("Send"));
    await _beat(t);
    check(find.text("Poll not sent. Try again.")).findsOne();
    session
      ..refuses = false
      ..become(({id = ""}) => _room(id: id, hides: false));
    await _beat(t);
    await _beat(t);
    const news = "The results can't be hidden here.";
    check(find.text("Poll not sent. $news")).findsOne();
    await t.tap(_button("Send"));
    await _beat(t);
    check(session.started).isEmpty();
    check(find.text("$news Press Send again to let everyone see them."))
        .findsOne();
    await t.tap(_button("Send"));
    await _beat(t);
    check(session.started.single.disclosed).isTrue();
  });

  testWidgets("a sent poll shows at once in its chat", (t) async {
    final session = _Polling();
    await _open(t, session);
    check(find.byType(PollCard)).findsNothing();
    await _openForm(t);
    await t.enterText(_field("Question"), "Where for lunch?");
    await t.enterText(_field("Answer 1"), "Noodles");
    await t.enterText(_field("Answer 2"), "Soup");
    await t.pump();
    await t.tap(_button("Send"));
    await _beat(t);
    await _beat(t);
    check(session.started.single.answers).deepEquals(["Noodles", "Soup"]);
    check(find.byType(PollForm)).findsNothing();
    check(find.byType(AttachPanel)).findsNothing();
    final Finder card = find.byType(PollCard);
    check(card).findsOne();
    for (final text in ["Where for lunch?", "Noodles", "Soup"]) {
      check(find.descendant(of: card, matching: find.text(text))).findsOne();
    }
  });

  testWidgets("a poll the core refuses is still there to send again", (
    t,
  ) async {
    final session = _Polling()..refuses = true;
    await _open(t, session);
    await _openForm(t);
    await t.enterText(_field("Question"), "Where for lunch?");
    await t.enterText(_field("Answer 1"), "Soup");
    await t.pump();
    await t.tap(_button("Send"));
    await _beat(t);
    check(find.text("Poll not sent. Try again.")).findsOne();
    check(find.byType(PollCard)).findsNothing();
  });

  for (final (what, row, event, powers, offered) in [
    ("one you started", _room, _poll(own: true), null, true),
    ("someone else's", _room, _poll(), null, false),
    ("someone else's, as a moderator", _room, _poll(), _moderator, true),
    ("one that ended", _room, _poll(own: true, ended: true), _moderator, false),
    ("one not sent yet", _room, _poll(own: true, sent: false), null, false),
    (
      "one on a network without polls",
      ({String id = ""}) => _room(id: id, polls: false),
      _poll(own: true),
      null,
      false,
    ),
    (
      "one on a network that cannot end them",
      ({String id = ""}) => _room(id: id, ends: false),
      _poll(own: true),
      null,
      false,
    ),
  ]) {
    testWidgets("the message menu ends a poll: $what is $offered", (t) async {
      final session = _Polling(row);
      await _open(
        t,
        session,
        events: [event.copyWith(roomId: session._ines)],
        powers: powers,
      );
      await t.longPress(find.text("Where for lunch?"));
      await t.pumpAndSettle();
      check(find.text("Copy")).findsOne();
      check(find.text("End poll")).findsExactly(offered ? 1 : 0);
    });
  }

  testWidgets("ending a poll asks first, then its card is final", (t) async {
    final session = _Polling();
    await _open(t, session);
    await session.sendPoll(
      roomId: session._ines,
      poll: (
        question: "Where for lunch?",
        answers: ["Noodles", "Soup"],
        maxSelections: 1,
        disclosed: false,
      ),
    );
    await t.pumpAndSettle();
    check(find.text("Results show when the poll ends")).findsOne();

    Future<void> ask() async {
      await t.longPress(find.text("Where for lunch?"));
      await t.pumpAndSettle();
      await t.tap(find.text("End poll"));
      await t.pumpAndSettle();
      check(find.text("End this poll?")).findsOne();
    }

    await ask();
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    check(session.ended).isEmpty();
    check(find.text("Results show when the poll ends")).findsOne();

    await ask();
    await t.tap(find.text("End poll"));
    await t.pumpAndSettle();
    check(session.ended).length.equals(1);
    check(find.textContaining("Final result")).findsOne();
    check(t.getSemantics(find.bySemanticsLabel("Soup, 0 votes")))
        .has((s) => s.flagsCollection.isEnabled, "enabled")
        .not((it) => it.equals(Tristate.isTrue));
  });
}

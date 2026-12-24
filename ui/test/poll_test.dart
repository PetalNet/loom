import "dart:convert";
import "dart:ui" show CheckedState;

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart" hide expect;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/data/event_cache.dart";
import "package:loom_ui_shell/src/features/conversation/domain/room_events.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/poll_card.dart";
import "package:loom_ui_shell/src/features/people/domain/app_profile.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

const _me = "@me:example.org";

/// A lunch poll (#237). [votes] is who chose each answer, by its ID.
Poll _poll({
  Map<String, List<String>> votes = const {},
  int max = 1,
  bool revealed = true,
  bool ended = false,
  Set<String> mine = const {},
}) => Poll(
  question: "Where for lunch?",
  answers: [
    for (final (id, text) in [
      ("noodles", "Noodles"),
      ("tacos", "Tacos"),
      ("soup", "Soup"),
    ])
      PollAnswer(
        id: id,
        text: text,
        voters: revealed ? votes[id] ?? const [] : const [],
        mine: mine.contains(id) || (votes[id]?.contains(_me) ?? false),
      ),
  ],
  maxSelections: max,
  revealed: revealed,
  ended: ended,
);

/// Counts the votes a chat sends.
class _Voting extends MockLoom {
  final sent = <(String, String, List<String>)>[];
  @override
  Future<void> vote({
    required String roomId,
    required String itemId,
    required List<String> answers,
  }) async {
    sent.add((roomId, itemId, answers));
    await super.vote(roomId: roomId, itemId: itemId, answers: answers);
  }
}

Widget _card(
  Poll poll, {
  ValueChanged<List<String>>? onVote,
  bool still = false,
}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: still),
    child: Scaffold(
      body: Center(
        child: PollCard(
          poll,
          ink: const Color(0xff101010),
          accent: const Color(0xff2040c0),
          onVote: onVote,
        ),
      ),
    ),
  ),
);

/// How much of its row an answer's bar fills.
double _bar(WidgetTester t, String answer) => t
    .widget<FractionallySizedBox>(
      find.descendant(
        of: find.ancestor(
          of: find.text(answer),
          matching: find.byType(ClipRRect),
        ),
        matching: find.byType(FractionallySizedBox),
      ),
    )
    .widthFactor!;

/// Whether a screen reader hears the answer with [label] as chosen.
CheckedState _checked(WidgetTester t, String label) =>
    t.getSemantics(find.bySemanticsLabel(label)).flagsCollection.isChecked;

void main() {
  test("a tap swaps, adds, drops or takes back this account's vote", () {
    // One choice: a tap chooses, another answer replaces it, and the
    // chosen one again takes the vote back.
    check(pollTap(_poll(), "soup")).isNotNull().deepEquals(["soup"]);
    final Poll chosen = _poll(mine: {"soup"});
    check(pollTap(chosen, "tacos")).isNotNull().deepEquals(["tacos"]);
    check(pollTap(chosen, "soup")).isNotNull().isEmpty();
    // Several: a tap adds up to the limit, and drops one already chosen.
    final Poll two = _poll(max: 2, mine: {"soup"});
    check(pollTap(two, "tacos")).isNotNull().deepEquals(["soup", "tacos"]);
    final Poll full = _poll(max: 2, mine: {"soup", "tacos"});
    check(pollTap(full, "noodles")).isNull();
    check(pollTap(full, "soup")).isNotNull().deepEquals(["tacos"]);
    // Nothing to choose once it ended.
    check(pollTap(_poll(ended: true), "soup")).isNull();
  });

  test("the line under a poll says how it stands", () {
    check(pollStatus(_poll())).equals("No votes yet");
    check(
      pollStatus(
        _poll(
          votes: {
            "soup": ["@noor:x"],
          },
        ),
      ),
    ).equals("1 vote");
    // Someone who chose two answers is one voter.
    final Poll several = _poll(
      max: 2,
      votes: {
        "soup": ["@noor:x", "@tavi:x"],
        "tacos": ["@noor:x"],
      },
    );
    check(pollVoters(several)).equals(2);
    check(pollStatus(several)).equals("Choose up to 2 · 2 votes");
    check(pollStatus(_poll(revealed: false)))
        .equals("Results show when the poll ends");
    check(
      pollStatus(
        _poll(
          ended: true,
          votes: {
            "soup": ["@noor:x", "@tavi:x"],
          },
        ),
      ),
    ).equals("Final result · 2 votes");
  });

  test("a poll is a message with its question and answers", () {
    final Poll poll = _poll(
      votes: {
        "soup": ["@noor:x"],
      },
    );
    TimelineEntry entry(Poll poll) => TimelineEntry(
      id: "p",
      sender: "@noor:x",
      senderName: "Noor",
      body: poll.question,
      ts: BigInt.from(1741003200000),
      isOwn: false,
      kind: "poll",
      edited: false,
      eventId: r"$p",
      reactions: {},
      myReactions: [],
      reactionStates: {},
      reactionBridge: {},
      tapbacks: {},
      readBy: [],
      readReceipts: [],
      poll: poll,
    );
    final events = RoomEvents(_me, "!room:x");
    final Event first = events([entry(poll)]).single;
    // Not a system line: it can be replied to and reacted to.
    check(first.delivery).equals(Delivery.received);
    check(first.body).equals("Where for lunch?");
    check(first.poll).isNotNull().identicalTo(poll);
    // The same snapshot again is the same event; a new vote is a new one.
    final Poll again = _poll(
      votes: {
        "soup": ["@noor:x"],
      },
    );
    check(identical(events([entry(again)]).single, first)).isTrue();
    final Poll voted = _poll(
      votes: {
        "soup": ["@noor:x", "@tavi:x"],
      },
    );
    check(events([entry(voted)]).single.poll).isNotNull().identicalTo(voted);

    // Someone saved as a contact sends polls too: their name changes, the
    // poll stays.
    final Event named = Profiles(
      {"@noor:x": (contactId: "c1", name: "Noor from pottery", avatar: null)}
          .lock,
    ).event(first);
    check(named.senderName).equals("Noor from pottery");
    check(named.poll).isNotNull().identicalTo(poll);

    // And the offline cache draws the same card the live chat will: the
    // answers, who chose them and this account's own choice, not a line
    // of text that turns into a card.
    final Poll mine = _poll(
      max: 2,
      ended: true,
      mine: {"tacos"},
      votes: {
        "soup": ["@noor:x"],
      },
    );
    final Event cached = timelineFromCache(
      timelineToCache(events([entry(mine)])),
      roomChanges: false,
    ).single;
    check(cached.kind).equals("poll");
    final Poll kept = cached.poll!;
    check((kept.question, kept.maxSelections, kept.revealed, kept.ended))
        .equals(("Where for lunch?", 2, true, true));
    check([
      for (final a in kept.answers) (a.id, a.text, a.voters.join(), a.mine),
    ]).deepEquals([
      ("noodles", "Noodles", "", false),
      ("tacos", "Tacos", "", true),
      ("soup", "Soup", "@noor:x", false),
    ]);
    // A poll that keeps its results leaves nobody's vote on the device.
    const secret = Poll(
      question: "Who brings cake?",
      answers: [
        PollAnswer(id: "me", text: "Me", voters: ["@noor:x"], mine: true),
      ],
      maxSelections: 1,
      revealed: false,
      ended: false,
    );
    final String hidden = jsonEncode(
      eventToJson(events([entry(secret)]).single),
    );
    check(hidden.contains('"v":[]')).isTrue();
    check(hidden.contains('"m":true')).isTrue();
    // A cache written before polls kept their answers still loads.
    final Map<String, Object?> old = eventToJson(first)..remove("p");
    check(eventFromJson(old).poll).isNull();
  });

  testWidgets("a poll shows its question, answers, counts and own choice", (
    t,
  ) async {
    final votes = <List<String>>[];
    await t.pumpWidget(
      _card(
        _poll(
          votes: {
            "tacos": ["@noor:x"],
            "soup": ["@tavi:x", "@ines:x", _me],
          },
        ),
        onVote: votes.add,
      ),
    );
    await t.pumpAndSettle();
    check(find.text("Where for lunch?")).findsOne();
    for (final answer in ["Noodles", "Tacos", "Soup"]) {
      check(find.text(answer)).findsOne();
    }
    check(find.text("4 votes")).findsOne();
    check(_bar(t, "Noodles")).equals(0);
    check(_bar(t, "Tacos")).equals(.25);
    check(_bar(t, "Soup")).equals(.75);
    check(find.bySemanticsLabel("Soup, 3 votes")).findsOne();
    check(_checked(t, "Soup, 3 votes")).equals(CheckedState.isTrue);
    check(_checked(t, "Tacos, 1 vote")).equals(CheckedState.isFalse);
    // A tap on another answer moves the vote there; on the chosen one it
    // takes the vote back.
    await t.tap(find.text("Tacos"));
    await t.tap(find.text("Soup"));
    check(votes).deepEquals([
      ["tacos"],
      <String>[],
    ]);
  });

  testWidgets("the bars move together to a new result, and nothing jumps", (
    t,
  ) async {
    final Poll before = _poll(
      votes: {
        "tacos": ["@noor:x"],
      },
    );
    final Poll after = _poll(
      votes: {
        "tacos": ["@noor:x"],
        "soup": [_me],
      },
    );
    await t.pumpWidget(_card(before, onVote: (_) {}));
    await t.pumpAndSettle();
    final Size size = t.getSize(find.byType(PollCard));
    final List<Rect> rows = [
      for (final a in ["Noodles", "Tacos", "Soup"]) t.getRect(find.text(a)),
    ];
    check(_bar(t, "Tacos")).equals(1);
    check(_bar(t, "Soup")).equals(0);

    await t.pumpWidget(_card(after, onVote: (_) {}));
    // Part way: both bars are between where they were and where they end.
    await t.pump(const Duration(milliseconds: 60));
    check(_bar(t, "Tacos"))
      ..isLessThan(1)
      ..isGreaterThan(.5);
    check(_bar(t, "Soup"))
      ..isGreaterThan(0)
      ..isLessThan(.5);
    // They share one clock, so their parts always add up to the whole.
    check(_bar(t, "Tacos") + _bar(t, "Soup")).isCloseTo(1, 1e-9);
    // The card and every answer stay where they were while it moves.
    check(t.getSize(find.byType(PollCard))).equals(size);
    check([
      for (final a in ["Noodles", "Tacos", "Soup"]) t.getRect(find.text(a)),
    ]).deepEquals(rows);
    await t.pumpAndSettle();
    check(_bar(t, "Tacos")).equals(.5);
    check(_bar(t, "Soup")).equals(.5);
    check(t.getSize(find.byType(PollCard))).equals(size);
  });

  testWidgets("with motion reduced a new result shows at once", (t) async {
    await t.pumpWidget(_card(_poll(), still: true));
    await t.pumpWidget(
      _card(
        _poll(
          votes: {
            "soup": [_me],
          },
        ),
        still: true,
      ),
    );
    await t.pump();
    check(_bar(t, "Soup")).equals(1);
    check(t.hasRunningAnimations).isFalse();
  });

  testWidgets("a poll that keeps its results shows none until it ends", (
    t,
  ) async {
    final votes = <List<String>>[];
    await t.pumpWidget(
      _card(_poll(revealed: false, mine: {"soup"}), onVote: votes.add),
    );
    await t.pumpAndSettle();
    check(find.text("Results show when the poll ends")).findsOne();
    // No count on any row, and no bar.
    check(find.text("0")).findsNothing();
    check(find.text("1")).findsNothing();
    check(_bar(t, "Soup")).equals(0);
    // This account's own choice still shows, and can still change.
    check(find.bySemanticsLabel("Soup")).findsOne();
    check(_checked(t, "Soup")).equals(CheckedState.isTrue);
    await t.tap(find.text("Noodles"));
    check(votes).deepEquals([
      ["noodles"],
    ]);
  });

  testWidgets("a poll that ended shows its result and takes no votes", (
    t,
  ) async {
    final votes = <List<String>>[];
    await t.pumpWidget(
      _card(
        _poll(
          ended: true,
          votes: {
            "tacos": ["@noor:x"],
            "soup": ["@tavi:x", _me],
          },
        ),
        onVote: votes.add,
      ),
    );
    await t.pumpAndSettle();
    check(find.text("Final result · 3 votes")).findsOne();
    await t.tap(find.text("Tacos"));
    await t.tap(find.text("Soup"));
    check(votes).isEmpty();
    // Nothing left to choose: only this account's own choice keeps a mark.
    check(find.byType(Icon)).findsExactly(2);
    check(t.getSemantics(find.bySemanticsLabel("Tacos, 1 vote")))
        .has((s) => s.flagsCollection.isButton, "button")
        .isFalse();
  });

  testWidgets("where nobody can vote the answers are not buttons", (t) async {
    await t.pumpWidget(_card(_poll()));
    await t.pumpAndSettle();
    check(t.getSemantics(find.bySemanticsLabel("Soup, 0 votes")))
        .has((s) => s.flagsCollection.isButton, "button")
        .isFalse();
  });

  testWidgets("a poll in a chat is drawn in its bubble and takes a vote", (
    t,
  ) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final session = _Voting();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    final String room = person.routes.first.roomId;
    final poll = Event(
      id: "poll",
      roomId: room,
      eventId: "poll",
      body: "Where for lunch?",
      time: DateTime(2026),
      delivery: Delivery.received,
      sender: "@sender:example.org",
      kind: "poll",
      poll: _poll(
        votes: {
          "tacos": ["@sender:example.org"],
        },
      ),
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          mergedConversationProvider(
            session,
            person.id,
          ).overrideWithValue(AsyncData([poll].toIList())),
        ],
        child: MaterialApp(
          home: Conversation(
            session: session,
            person: person,
            initialRoom: room,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    check(find.byType(PollCard)).findsOne();
    check(find.text("Where for lunch?")).findsOne();
    check(find.text("1 vote")).findsOne();
    await t.tap(find.text("Soup"));
    await t.pumpAndSettle();
    final (String votedRoom, String votedItem, List<String> answers) =
        session.sent.single;
    check((votedRoom, votedItem)).equals((room, "poll"));
    check(answers).deepEquals(["soup"]);
  });
}

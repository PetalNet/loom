import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/reaction_people.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/tapback.dart";
import "package:loom_ui_shell/src/features/people/presentation/people_sheet.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

const _number = "@n5550100:example.org";

/// One chat, with a number nobody has saved or named.
class _Numbered extends MockLoom {
  @override
  String? get addressBook => null;

  @override
  Stream<List<RoomSummary>> rooms() => Stream.value([
    RoomSummary(
      faces: const [],
      reactions: true,
      id: "!number:example.org",
      name: "+1 555 0100",
      unread: BigInt.zero,
      previewSettled: true,
      lastRead: false,
      encrypted: true,
      network: "matrix",
      dmIdentifiers: const [],
      dmUser: _number,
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

const _den = "!weekenders-matrix:example.org";
const _fern = "@fern:far.example";
const _joel = "@joel:example.org";

RoomPerson _asks(
  String id,
  String name, {
  String? reason,
  bool accept = true,
  bool decline = true,
  int time = 1,
}) => RoomPerson(
  userId: id,
  name: name,
  membership: "knock",
  role: "member",
  reason: reason,
  roles: const [],
  canKick: false,
  canBan: false,
  canUnban: false,
  canAccept: accept,
  canDecline: decline,
  eventId: "\$asks$time$id",
  me: false,
  onlyAdmin: false,
);

/// A Matrix room two people are in and others ask to join.
class _Door extends MockLoom implements RoomModerator {
  new(this.asking);

  List<RoomPerson> asking;
  final answers = <String>[];
  bool refuse = false;

  /// Whether the server says that nobody asks any more.
  bool over = false;

  /// How often the list of people was read.
  int reads = 0;
  final _changes = StreamController<void>.broadcast();

  /// The room as another client, or the people asking, left it.
  void becomes(List<RoomPerson> now) {
    asking = now;
    _changes.add(null);
  }

  /// Held until completed, for an answer still on its way.
  Completer<void>? held;

  Future<bool> _answer(String said) async {
    await held?.future;
    if (refuse) throw StateError("refused");
    if (over) return false;
    answers.add(said);
    return true;
  }

  @override
  RoomModerator get moderator => this;
  @override
  Stream<void> roomChanges({required String roomId}) async* {
    yield null;
    yield* _changes.stream;
  }

  @override
  Future<RoomPowers> roomPowers({required String roomId}) async =>
      const RoomPowers(
        native: true,
        joinRule: "knock",
        joinRuleChoices: [],
        restrictedSpaces: [],
        historyVisibility: "shared",
        canSetHistory: false,
        canSetAlias: false,
        canEdit: true,
        canDeleteOwn: true,
        canDeleteOthers: false,
        canUnban: false,
      );
  @override
  Future<List<Typer>> mentionCandidates({required String roomId}) async =>
      const [
        Typer(userId: "@ines:example.org", name: "Ines Okafor"),
        Typer(userId: "@teo:example.org", name: "Teo Marsh"),
      ];
  @override
  Future<List<RoomPerson>> moderatedPeople({required String roomId}) async {
    reads++;
    return asking;
  }

  @override
  Future<bool> acceptKnock({required String roomId, required String userId}) =>
      _answer("accept $userId");
  @override
  Future<bool> declineKnock({
    required String roomId,
    required String userId,
    String? reason,
  }) => _answer("decline $userId $reason");
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Opens the people of [session]'s room.
Future<void> _openPeople(WidgetTester t, _Door session) async {
  await t.pumpWidget(
    _host((c) => showRoomPeople(c, room: _den, matrix: true), session: session),
  );
  await t.tap(find.text("View"));
  await t.pumpAndSettle();
}

Widget _host(Future<void> Function(BuildContext c) open, {MockLoom? session}) =>
    ProviderScope(
      overrides: previewOverrides(session ?? MockLoom()),
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) =>
                TextButton(onPressed: () => open(c), child: const Text("View")),
          ),
        ),
      ),
    );

TapbackEntry _entry({required bool mine}) => (
  key: "❤️",
  count: 1,
  first: "@ines:example.org",
  senders: const IListConst(["@ines:example.org"]),
  mine: mine,
  step: null,
);

void main() {
  testWidgets(
    "the reactions list names you like anyone else, has no remove control, "
    "and every row opens that person",
    (t) async {
      final opened = <String>[];
      await t.pumpWidget(
        _host(
          (c) => showReactionPeople(
            c,
            reactions: const {
              "❤️": ["@me:example.org", "@a:example.org", "@b:example.org"],
              "👍": ["@b:example.org", "@b:example.org", ""],
            },
            labelOf: (k) => k,
            initialKey: "❤️",
            known: const {
              "@me:example.org": (name: "Rowan Vale", avatar: null),
              "@a:example.org": (name: "Sam", avatar: null),
              "@b:example.org": (name: "Sam", avatar: null),
            },
            onOpen: (_, id, _) => opened.add(id),
          ),
        ),
      );
      await t.tap(find.text("View"));
      await t.pumpAndSettle();

      check(find.text("Reactions")).findsOne();
      check(find.text("You")).findsNothing();
      check(find.text("Remove")).findsNothing();
      check(find.text("React")).findsNothing();
      check(find.byTooltip("Close")).findsOne();
      // Two different people called Sam are told apart by their IDs.
      check(find.text("Sam")).findsExactly(2);
      check(find.text("@a:example.org")).findsOne();
      check(find.text("@b:example.org")).findsOne();

      await t.tap(find.text("Rowan Vale"));
      await t.tap(find.text("@a:example.org"));
      check(opened).deepEquals(["@me:example.org", "@a:example.org"]);

      // The other emoji's tab lists its one person once.
      await t.tap(find.text("👍"));
      await t.pumpAndSettle();
      check(find.text("Sam")).findsOne();
      check(find.text("Rowan Vale")).findsNothing();
      // "All" marks each row with its emoji.
      await t.tap(find.text("All 4"));
      await t.pumpAndSettle();
      check(find.text("Sam")).findsExactly(3);
    },
  );

  testWidgets("Seen by is the same sheet with another title, and its rows "
      "open people too", (t) async {
    final opened = <String>[];
    await t.pumpWidget(
      _host(
        (c) => showSeenBy(
          c,
          readers: const ["@ines:example.org", "@teo:example.org"],
          readAt: (id) => id.startsWith("@ines") ? "Read 14:02" : null,
          known: const {
            "@ines:example.org": (name: "Ines Okafor", avatar: null),
          },
          onOpen: (_, id, name) => opened.add("$id $name"),
        ),
      ),
    );
    await t.tap(find.text("View"));
    await t.pumpAndSettle();
    check(find.text("Seen by")).findsOne();
    check(find.text("2")).findsOne();
    check(find.text("Read 14:02")).findsOne();
    check(find.byTooltip("Close")).findsOne();
    await t.tap(find.text("Ines Okafor"));
    // No name known: the readable part of the ID, never the raw ID.
    await t.tap(find.text("teo"));
    check(opened)
        .deepEquals(["@ines:example.org Ines Okafor", "@teo:example.org teo"]);
  });

  testWidgets(
    "a person who is not a saved contact still opens a profile, yourself "
    "included",
    (t) async {
      await t.binding.setSurfaceSize(const Size(420, 860));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final session = MockLoom();
      await t.pumpWidget(
        ProviderScope(
          overrides: [...previewOverrides(session)],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (c) => TextButton(
                  onPressed: () => showSeenBy(
                    c,
                    readers: ["@nobody-saved:example.org", session.userId()],
                    known: {
                      "@nobody-saved:example.org": (
                        name: "Ines Okafor",
                        avatar: null,
                      ),
                      session.userId(): (name: "Rowan Vale", avatar: null),
                    },
                  ),
                  child: const Text("View"),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text("View"));
      await t.pumpAndSettle();
      await t.tap(find.text("Ines Okafor"));
      await t.pumpAndSettle();
      // The profile page, over the sheet: their name and their account.
      check(find.text("@nobody-saved:example.org")).findsOne();
      check(find.text("Matrix")).findsAny();
      check(find.text("Seen by").hitTestable()).findsNothing();
      // An account on no card: nothing to call, pin, edit or save (#401).
      check(find.text("Call")).findsNothing();
      check(find.byTooltip("Pin")).findsNothing();
      check(find.text("Link")).findsNothing();
      await t.tap(find.byTooltip("More options"));
      await t.pumpAndSettle();
      check(find.text("Share contact")).findsOne();
      check(find.text("Edit details")).findsNothing();
      check(find.text("Save to Loom")).findsNothing();
      await t.tapAt(const Offset(4, 4));
      await t.pumpAndSettle();

      await t.pageBack();
      await t.pumpAndSettle();
      await t.tap(find.text("Rowan Vale"));
      await t.pumpAndSettle();
      check(find.text(session.userId())).findsOne();
      check(find.text("Call")).findsNothing();
      check(find.byTooltip("Pin")).findsNothing();
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets("a person you only have a chat with opens that chat's contact "
      "page, not a second page about their account", (t) async {
    await t.binding.setSurfaceSize(const Size(420, 860));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final session = _Numbered();
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (c) => TextButton(
                onPressed: () => showSeenBy(
                  c,
                  readers: const [_number],
                  known: const {_number: (name: "+1 555 0100", avatar: null)},
                ),
                child: const Text("View"),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text("View"));
    await t.pumpAndSettle();
    await t.tap(find.text("+1 555 0100"));
    await t.pumpAndSettle();
    // Their card: it has the chat, and can be pinned.
    check(find.text("Seen by").hitTestable()).findsNothing();
    check(
      t.widget<FilledButton>(find.widgetWithText(FilledButton, "Chat")).enabled,
    ).isTrue();
    check(find.byTooltip("Pin")).findsOne();
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets("requests to join are a group of their own, by full ID, and "
      "not counted as people", (t) async {
    await _openPeople(
      t,
      _Door([
        // Whoever asks picks their own name and reason.
        _asks(
          _fern,
          "Fern",
          reason: "I walk \u202ethere\u200b too @ada:example.org",
        ),
        _asks(_joel, "Joel"),
      ]),
    );
    // Two people are here, and the sheet opens on them.
    check(find.text("2")).findsOne();
    check(find.text("Ines Okafor")).findsOne();
    check(find.text("Teo Marsh")).findsOne();
    check(find.text("Fern")).findsNothing();
    check(find.text("All 4")).findsNothing();

    await t.tap(find.text("Requests 2"));
    await t.pumpAndSettle();
    check(find.text("Ines Okafor")).findsNothing();
    check(find.text("Fern")).findsOne();
    // The ID first and whole; the reason can't pass for one.
    check(find.text("$_fern\nReason: I walk there too @ada:example.org"))
        .findsOne();
    check(find.text(_joel)).findsOne();
    // Still the people, not the requests.
    check(find.text("2")).findsOne();
  });

  testWidgets("letting someone in, and declining someone, asks first with "
      "their full ID", (t) async {
    final session = _Door([_asks(_fern, "Fern"), _asks(_joel, "Joel")]);
    await _openPeople(t, session);
    await t.tap(find.text("Requests 2"));
    await t.pumpAndSettle();

    await t.tap(find.byTooltip("Let in").first);
    await t.pumpAndSettle();
    check(find.text("Let Fern in?")).findsOne();
    check(find.widgetWithText(SelectableText, _fern)).findsOne();
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    check(session.answers).isEmpty();

    await t.tap(find.byTooltip("Let in").first);
    await t.pumpAndSettle();
    await t.tap(find.text("Let in"));
    await t.pumpAndSettle();
    check(session.answers).deepEquals(["accept $_fern"]);
    // Said on the row, which can't be answered twice.
    check(find.text("$_fern\nInvited")).findsOne();
    check(find.byTooltip("Let in")).findsOne();

    await t.tap(find.byTooltip("Decline"));
    await t.pumpAndSettle();
    check(find.text("Decline Joel's request?")).findsOne();
    check(find.widgetWithText(SelectableText, _joel)).findsOne();
    await t.enterText(find.byType(TextField), "We are full");
    await t.tap(find.text("Decline"));
    await t.pumpAndSettle();
    check(session.answers.last).equals("decline $_joel We are full");
    check(find.text("$_joel\nDeclined")).findsOne();
    check(find.byTooltip("Decline")).findsNothing();
  });

  testWidgets("each answer is there only with the power for it", (t) async {
    await _openPeople(
      t,
      _Door([
        _asks(_fern, "Fern", decline: false),
        _asks(_joel, "Joel", accept: false),
        _asks("@mara:far.example", "Mara", accept: false, decline: false),
      ]),
    );
    await t.tap(find.text("Requests 3"));
    await t.pumpAndSettle();
    // Nothing greyed out either.
    check(find.byTooltip("Let in")).findsOne();
    check(find.byTooltip("Decline")).findsOne();
    Finder within(String name, String tip) => find.descendant(
      of: find.widgetWithText(ListTile, name),
      matching: find.byTooltip(tip),
    );
    check(within("Fern", "Let in")).findsOne();
    check(within("Joel", "Decline")).findsOne();
  });

  testWidgets("an answer that fails says so on the row and can be tried "
      "again", (t) async {
    final session = _Door([_asks(_fern, "Fern", reason: "Hello")])
      ..refuse = true;
    await _openPeople(t, session);
    await t.tap(find.text("Requests 1"));
    await t.pumpAndSettle();
    for (final (tip, note) in [
      ("Let in", "Not let in. Check your connection."),
      ("Decline", "Not declined. Check your connection."),
    ]) {
      await t.tap(find.byTooltip(tip));
      await t.pumpAndSettle();
      await t.tap(find.text(tip));
      await t.pumpAndSettle();
      check(find.text("$_fern\n$note")).findsOne();
      check(find.byTooltip(tip)).findsOne();
      check(find.byType(SnackBar)).findsNothing();
    }
    session.refuse = false;
    await t.tap(find.byTooltip("Let in"));
    await t.pumpAndSettle();
    await t.tap(find.text("Let in"));
    await t.pumpAndSettle();
    check(find.text("$_fern\nInvited")).findsOne();
  });

  testWidgets("a request that is over is said to be, not blamed on the "
      "connection", (t) async {
    for (final tip in ["Let in", "Decline"]) {
      final session = _Door([_asks(_fern, "Fern")])..over = true;
      await _openPeople(t, session);
      await t.tap(find.text("Requests 1"));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip(tip));
      await t.pumpAndSettle();
      await t.tap(find.text(tip));
      await t.pumpAndSettle();
      check(find.text("$_fern\nNo longer asking")).findsOne();
      check(find.textContaining("connection")).findsNothing();
      check(find.text("$_fern\nInvited")).findsNothing();
      // Nothing is left to answer.
      check(find.byTooltip(tip)).findsNothing();
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets("someone who asks again at once can be answered again", (
    t,
  ) async {
    final session = _Door([_asks(_fern, "Fern")]);
    await _openPeople(t, session);
    await t.tap(find.text("Requests 1"));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Decline"));
    await t.pumpAndSettle();
    await t.tap(find.text("Decline"));
    await t.pumpAndSettle();
    check(find.text("$_fern\nDeclined")).findsOne();
    check(find.byTooltip("Let in")).findsNothing();

    // The list never showed them gone: one sync had both.
    session.becomes([_asks(_fern, "Fern", reason: "Please", time: 2)]);
    await t.pumpAndSettle();
    check(find.text("$_fern\nReason: Please")).findsOne();
    check(find.byTooltip("Let in")).findsOne();
    check(find.byTooltip("Decline")).findsOne();
  });

  testWidgets("a second tap while an answer is sent does nothing, and the "
      "row keeps its shape", (t) async {
    final session = _Door([_asks(_fern, "Fern")])..held = Completer();
    await _openPeople(t, session);
    await t.tap(find.text("Requests 1"));
    await t.pumpAndSettle();
    final Finder row = find.widgetWithText(ListTile, "Fern");
    final Rect before = t.getRect(row);
    final Offset button = t.getCenter(find.byTooltip("Let in"));
    await t.tapAt(button);
    await t.pumpAndSettle();
    await t.tap(find.text("Let in"));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    check(find.byType(CircularProgressIndicator)).findsOne();
    check(t.getRect(row)).equals(before);
    await t.tapAt(button);
    await t.pump(const Duration(seconds: 1));
    check(find.text("Let Fern in?")).findsNothing();
    session.held!.complete();
    await t.pumpAndSettle();
    check(session.answers).deepEquals(["accept $_fern"]);
  });

  testWidgets("requests come and go while the sheet is open, and the last "
      "one leaves the people", (t) async {
    final session = _Door(const []);
    await _openPeople(t, session);
    check(find.textContaining("Requests")).findsNothing();
    // The list is read when something changes, not over and over.
    final int reads = session.reads;
    check(reads).isLessOrEqual(2);
    await t.pump(const Duration(seconds: 5));
    check(session.reads).equals(reads);

    // Someone asks, and the tabs open rather than popping in.
    session.becomes([_asks(_fern, "Fern")]);
    await t.pump();
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    final double partly = t.getSize(find.byType(PeopleSheet)).height;
    await t.pumpAndSettle();
    check(t.getSize(find.byType(PeopleSheet)).height).isGreaterThan(partly);
    await t.tap(find.text("Requests 1"));
    await t.pumpAndSettle();
    check(find.text("Fern")).findsOne();

    // Declined here: asking again later can be answered again.
    await t.tap(find.byTooltip("Decline"));
    await t.pumpAndSettle();
    await t.tap(find.text("Decline"));
    await t.pumpAndSettle();
    session.becomes(const []);
    await t.pumpAndSettle();
    check(find.text("Fern")).findsNothing();
    check(find.textContaining("Requests").hitTestable()).findsNothing();
    check(find.text("Ines Okafor")).findsOne();
    session.becomes([_asks(_fern, "Fern")]);
    await t.pumpAndSettle();
    await t.tap(find.text("Requests 1"));
    await t.pumpAndSettle();
    check(find.text(_fern)).findsOne();
    check(find.byTooltip("Let in")).findsOne();

    // Answered from another client.
    session.becomes(const []);
    await t.pumpAndSettle();
    check(find.text("Fern")).findsNothing();
    check(find.text("Teo Marsh")).findsOne();
  });

  testWidgets("a reaction's pill grows to fit large text", (t) async {
    for (final scale in [1.0, 2.0, 3.0]) {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: Tapbacks(
                entries: [_entry(mine: false)],
                own: false,
                label: (k) => k,
                onToggle: null,
                onInspect: (_) {},
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final Rect pill = t.getRect(find.byType(AnimatedContainer));
      final Rect emoji = t.getRect(find.text("❤️"));
      check(emoji.height).isGreaterThan(15 * scale);
      check(emoji.top).isGreaterThan(pill.top);
      check(emoji.bottom).isLessThan(pill.bottom);
      if (scale == 1) check(pill.height).equals(28);
    }
  });

  testWidgets("a tap on a reaction toggles it; holding it lists who reacted", (
    t,
  ) async {
    final log = <String>[];
    Future<void> render({required bool mine, bool canToggle = true}) =>
        t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: Tapbacks(
                  entries: [_entry(mine: mine)],
                  own: false,
                  label: (k) => k,
                  onToggle: canToggle ? (k) => log.add("toggle $k") : null,
                  onInspect: (k) => log.add("who $k"),
                ),
              ),
            ),
          ),
        );
    await render(mine: false);
    final Finder pill = find.byType(AnimatedContainer);
    final Rect before = t.getRect(pill);
    await t.tap(pill);
    check(log).deepEquals(["toggle ❤️"]);
    await t.longPress(pill);
    check(log).deepEquals(["toggle ❤️", "who ❤️"]);

    // Becoming yours tints the pill in place: same size, same position.
    await render(mine: true);
    await t.pumpAndSettle();
    check(t.getRect(pill)).equals(before);

    // Where you cannot react, a tap does nothing; holding still lists.
    log.clear();
    await render(mine: false, canToggle: false);
    await t.tap(pill);
    check(log).isEmpty();
    await t.longPress(pill);
    check(log).deepEquals(["who ❤️"]);
  });
}

import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_menu.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/reaction_people.dart";
import "package:loom_ui_shell/src/features/people/application/room_admin.dart";
import "package:loom_ui_shell/src/features/people/presentation/room_moderation.dart";
import "package:loom_ui_shell/src/features/people/presentation/room_settings_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

const _room = "!theo-matrix:example.org";
const _theo = "@theo:example.org";
const _wren = "@wren:example.org";

RoomPowers _powers({
  bool native = true,
  List<String> rules = const [],
  bool history = false,
  bool alias = false,
  bool unban = false,
  bool deleteOthers = false,
  bool edit = true,
  bool deleteOwn = true,
  List<RoomSpace> spaces = const [],
  String visibility = "shared",
}) => RoomPowers(
  native: native,
  joinRule: "invite",
  joinRuleChoices: rules,
  restrictedSpaces: spaces,
  historyVisibility: visibility,
  canSetHistory: history,
  canSetAlias: alias,
  canEdit: edit,
  canDeleteOwn: deleteOwn,
  canDeleteOthers: deleteOthers,
  canUnban: unban,
);

RoomPerson _person(
  String id,
  String name, {
  String membership = "join",
  String role = "member",
  String? reason,
  List<String> roles = const [],
  bool kick = false,
  bool ban = false,
  bool unban = false,
  bool me = false,
  bool onlyAdmin = false,
}) => RoomPerson(
  userId: id,
  name: name,
  membership: membership,
  role: role,
  reason: reason,
  roles: roles,
  canKick: kick,
  canBan: ban,
  canUnban: unban,
  canAccept: false,
  canDecline: false,
  me: me,
  onlyAdmin: onlyAdmin,
);

/// A session that can run a room, and remembers what it was asked to do.
class _Runs extends MockLoom implements RoomModerator {
  new(this.powers, [this.people = const []]);

  RoomPowers powers;
  List<RoomPerson> people;
  final calls = <String>[];
  bool refuse = false;

  /// The power levels can't be read, as for a room the server doesn't hold.
  bool unread = false;

  void _did(String call) {
    if (refuse) throw StateError("refused");
    calls.add(call);
  }

  @override
  RoomModerator get moderator => this;
  @override
  Future<RoomPowers> roomPowers({required String roomId}) async =>
      unread ? throw StateError("unread") : powers;
  @override
  Future<void> redact({required String roomId, required String itemId}) async {
    _did("redact $roomId $itemId");
  }

  @override
  Future<List<RoomPerson>> moderatedPeople({required String roomId}) async =>
      people;
  @override
  Future<void> setJoinRule({
    required String roomId,
    required String rule,
    List<String> spaces = const [],
  }) async => _did(["join", rule, ...spaces].join(" "));
  @override
  Future<void> setHistoryVisibility({
    required String roomId,
    required String visibility,
  }) async => _did("history $visibility");
  @override
  Future<String?> setRoomAlias({required String roomId, String? alias}) async {
    _did("alias $alias");
    return alias == null ? null : "#$alias:example.org";
  }

  @override
  Future<void> setRole({
    required String roomId,
    required String userId,
    required String role,
  }) async => _did("role $userId $role");
  @override
  Future<bool> acceptKnock({
    required String roomId,
    required String userId,
  }) async {
    _did("accept $userId");
    return true;
  }

  @override
  Future<bool> declineKnock({
    required String roomId,
    required String userId,
    String? reason,
  }) async {
    _did("decline $userId $reason");
    return true;
  }

  @override
  Future<void> kick({
    required String roomId,
    required String userId,
    String? reason,
  }) async => _did("kick $userId $reason");
  @override
  Future<void> ban({
    required String roomId,
    required String userId,
    String? reason,
  }) async => _did("ban $userId $reason");
  @override
  Future<void> unban({required String roomId, required String userId}) async =>
      _did("unban $userId");
}

Future<void> _settings(WidgetTester t, _Runs session) async {
  await t.pumpWidget(
    ProviderScope(
      key: ObjectKey(session),
      overrides: previewOverrides(session),
      child: const MaterialApp(
        home: RoomSettingsPage(room: _room, name: "Allotment crew"),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _people(
  WidgetTester t,
  _Runs session, {
  bool matrix = true,
}) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: previewOverrides(session),
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () =>
                  unawaited(showRoomPeople(c, room: _room, matrix: matrix)),
              child: const Text("Open"),
            ),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text("Open"));
  await t.pumpAndSettle();
}

const _theirs = "Recorder’s ready.";
const _mine = "On my way over.";

/// Opens the chat with [who] as the app does, with one message from this
/// account after the fixture's own.
Future<void> _chat(WidgetTester t, _Runs session, {String who = "theo"}) async {
  await t.binding.setSurfaceSize(const Size(440, 800));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final Contact person = session.book.contacts.firstWhere((p) => p.id == who);
  await session.sendText(roomId: person.routes.first.roomId, body: _mine);
  await t.pumpWidget(
    ProviderScope(
      overrides: previewOverrides(session),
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

/// Holds the message reading [body] and returns the rows its menu offers.
Future<Set<String>> _held(WidgetTester t, String body) async {
  await t.longPress(find.text(body).last);
  await t.pumpAndSettle();
  check(find.text("Copy")).findsOne();
  return {
    for (final row in [
      "Edit",
      "Delete",
      "Delete for me",
      "Delete for everyone",
    ])
      if (find.text(row).evaluate().isNotEmpty) row,
  };
}

Future<void> _dismiss(WidgetTester t) async {
  Navigator.of(t.element(find.text("Copy"))).pop();
  await t.pumpAndSettle();
}

void main() {
  test("a room has a settings page only where something can be changed", () {
    check(hasRoomSettings(null)).isFalse();
    check(hasRoomSettings(_powers())).isFalse();
    check(hasRoomSettings(_powers(unban: true))).isTrue();
    check(hasRoomSettings(_powers(rules: ["invite", "public"]))).isTrue();
    // A bridged room is run on its own network, whatever the levels say.
    check(
      hasRoomSettings(
        _powers(native: false, rules: ["public"], history: true, unban: true),
      ),
    ).isFalse();
  });

  test("a person's menu holds only what the room allows", () {
    check(moderationItems(_person(_theo, "Theo Ellis"))).isEmpty();
    check(
      moderationItems(_person(_theo, "Theo Ellis", kick: true, ban: true))
          .map((i) => i.label),
    ).deepEquals(["Remove", "Ban"]);
    check(
      moderationItems(
        _person(_theo, "Theo Ellis", roles: ["moderator", "admin"]),
      ).map((i) => i.label),
    ).deepEquals(["Make moderator", "Make admin"]);
    check(
      moderationItems(
        _person(_theo, "Theo Ellis", membership: "invite", kick: true),
      ).map((i) => i.label),
    ).deepEquals(["Cancel invite"]);
  });

  testWidgets("the page shows only the settings this account can change", (
    t,
  ) async {
    await _settings(t, _Runs(_powers(unban: true)));
    check(find.text("Banned people")).findsOne();
    check(find.text("Who can join")).findsNothing();
    check(find.text("Who can read history")).findsNothing();
    check(find.text("Address")).findsNothing();

    await _settings(
      t,
      _Runs(_powers(rules: ["invite", "public"], history: true, alias: true)),
    );
    check(find.text("Who can join")).findsOne();
    check(find.text("Invited people only")).findsOne();
    check(find.text("Who can read history")).findsOne();
    check(find.text("Address")).findsOne();
    check(find.text("Banned people")).findsNothing();
  });

  testWidgets("changing who can join asks first, naming the room's ID", (
    t,
  ) async {
    final session = _Runs(_powers(rules: ["invite", "public", "knock"]));
    await _settings(t, session);
    await t.tap(find.text("Who can join"));
    await t.pumpAndSettle();
    // Only the rules this room can take are offered.
    check(find.text("Members of its space")).findsNothing();
    await t.tap(find.text("Anyone"));
    await t.pumpAndSettle();
    check(find.text("Change who can join?")).findsOne();
    check(find.text(_room)).findsOne();
    check(session.calls).isEmpty();

    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    check(session.calls).isEmpty();
    check(find.text("Invited people only")).findsOne();

    await t.tap(find.text("Who can join"));
    await t.pumpAndSettle();
    await t.tap(find.text("Anyone"));
    await t.pumpAndSettle();
    await t.tap(find.text("Change"));
    await t.pumpAndSettle();
    check(session.calls).deepEquals(["join public"]);
    check(find.text("Anyone")).findsOne();
  });

  testWidgets("a change that fails says so on its row", (t) async {
    final session = _Runs(_powers(history: true))..refuse = true;
    await _settings(t, session);
    await t.tap(find.text("Who can read history"));
    await t.pumpAndSettle();
    await t.tap(find.text("Members, from when they joined"));
    await t.pumpAndSettle();
    check(find.text(_room)).findsOne();
    await t.tap(find.text("Change"));
    await t.pumpAndSettle();
    check(find.text("Not changed. Check your connection.")).findsOne();
    check(find.byType(SnackBar)).findsNothing();
  });

  testWidgets("an address is typed as a name and can be removed", (t) async {
    final session = _Runs(_powers(alias: true));
    await _settings(t, session);
    check(find.text("None")).findsOne();
    await t.tap(find.text("Address"));
    await t.pumpAndSettle();
    // No address yet: nothing to remove, and nothing typed to save.
    check(find.text("Remove address")).findsNothing();
    check(find.text("Save").hitTestable()).findsNothing();
    await t.enterText(find.byType(TextField), "allotment");
    await t.pumpAndSettle();
    await t.tap(find.text("Save"));
    await t.pumpAndSettle();
    check(session.calls).deepEquals(["alias allotment"]);
    check(find.text("#allotment:example.org")).findsOne();

    await t.tap(find.text("Address"));
    await t.pumpAndSettle();
    await t.tap(find.text("Remove address"));
    await t.pumpAndSettle();
    check(session.calls).deepEquals(["alias allotment", "alias null"]);
    check(find.text("None")).findsOne();
  });

  testWidgets("a ban is lifted from the banned list, by full Matrix ID", (
    t,
  ) async {
    final session = _Runs(_powers(unban: true), [
      _person(_theo, "Theo Ellis", role: "moderator"),
      _person(
        _wren,
        "Wren Okafor",
        membership: "ban",
        reason: "spam",
        unban: true,
      ),
    ]);
    await _settings(t, session);
    await t.tap(find.text("Banned people"));
    await t.pumpAndSettle();
    check(find.text("Wren Okafor")).findsOne();
    check(find.text("$_wren · spam")).findsOne();
    // People still in the room are not on this list.
    check(find.text("Theo Ellis")).findsNothing();

    await t.tap(find.byTooltip("Lift ban"));
    await t.pumpAndSettle();
    check(find.text("Lift Wren Okafor's ban?")).findsOne();
    check(find.text(_wren)).findsOne();
    await t.tap(find.text("Lift ban"));
    await t.pumpAndSettle();
    check(session.calls).deepEquals(["unban $_wren"]);
    check(find.text("Ban lifted")).findsOne();
    check(find.byTooltip("Lift ban")).findsNothing();
  });

  testWidgets("a moderator removes someone, with a reason, after confirming", (
    t,
  ) async {
    final session = _Runs(_powers(unban: true), [
      _person(_theo, "Theo Ellis", role: "moderator", kick: true, ban: true),
    ]);
    await _people(t, session);
    check(find.text("Moderator")).findsOne();
    await t.tap(find.byTooltip("More for Theo Ellis"));
    await t.pumpAndSettle();
    check(find.text("Make admin")).findsNothing();
    check(find.text("Ban")).findsOne();
    await t.tap(find.text("Remove"));
    await t.pumpAndSettle();
    check(find.text("Remove Theo Ellis?")).findsOne();
    check(find.text(_theo)).findsOne();
    check(session.calls).isEmpty();
    await t.enterText(find.byType(TextField), " off topic ");
    await t.tap(find.widgetWithText(InkWell, "Remove"));
    await t.pumpAndSettle();
    check(session.calls).deepEquals(["kick $_theo off topic"]);
    check(find.text("Removed")).findsOne();
  });

  testWidgets("a ban and a role change each confirm with the Matrix ID", (
    t,
  ) async {
    final session = _Runs(_powers(), [
      _person(_theo, "Theo Ellis", roles: ["moderator", "admin"], ban: true),
    ]);
    await _people(t, session);
    await t.tap(find.byTooltip("More for Theo Ellis"));
    await t.pumpAndSettle();
    await t.tap(find.text("Make moderator"));
    await t.pumpAndSettle();
    check(find.text("Make Theo Ellis a moderator?")).findsOne();
    check(find.text(_theo)).findsOne();
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    check(session.calls).isEmpty();

    await t.tap(find.byTooltip("More for Theo Ellis"));
    await t.pumpAndSettle();
    await t.tap(find.text("Ban"));
    await t.pumpAndSettle();
    check(find.text("Ban Theo Ellis?")).findsOne();
    check(find.text(_theo)).findsOne();
    await t.tap(find.widgetWithText(InkWell, "Ban"));
    await t.pumpAndSettle();
    check(session.calls).deepEquals(["ban $_theo null"]);
    check(find.text("Banned")).findsOne();
  });

  testWidgets("a refused removal is reported on the person's row", (t) async {
    final session = _Runs(_powers(), [_person(_theo, "Theo Ellis", kick: true)])
      ..refuse = true;
    await _people(t, session);
    await t.tap(find.byTooltip("More for Theo Ellis"));
    await t.pumpAndSettle();
    await t.tap(find.text("Remove"));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(InkWell, "Remove"));
    await t.pumpAndSettle();
    check(find.text("Not removed. Check your connection.")).findsOne();
  });

  testWidgets("without the power, and in a bridged room, nothing is offered", (
    t,
  ) async {
    final member = _Runs(_powers(), [_person(_theo, "Theo Ellis")]);
    await _people(t, member);
    await t.tap(find.byTooltip("More for Theo Ellis"));
    await t.pumpAndSettle();
    check(find.text("Ignore on Matrix")).findsOne();
    check(find.text("Remove")).findsNothing();
    check(find.text("Ban")).findsNothing();
    check(find.text("Make moderator")).findsNothing();
    await t.tapAt(const Offset(4, 4));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Close"));
    await t.pumpAndSettle();

    // A bridged room's rows have no menu at all, whatever the session says.
    final bridged = _Runs(_powers(native: false), [
      _person(_theo, "Theo Ellis", kick: true, ban: true),
    ]);
    await _people(t, bridged, matrix: false);
    check(find.text("Theo Ellis")).findsOne();
    check(find.byTooltip("More for Theo Ellis")).findsNothing();
  });

  testWidgets("a moderator's delete is offered only where asked for", (
    t,
  ) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(MockLoom()),
        child: const MaterialApp(home: Scaffold(body: SizedBox.expand())),
      ),
    );
    Future<void> open({required bool own, required bool deleteOther}) async {
      unawaited(
        showMessageMenu(
          t.element(find.byType(Scaffold)),
          event: Event(
            id: "one",
            roomId: _room,
            eventId: r"$one",
            body: "Seedlings are in.",
            time: DateTime(2026),
            delivery: own ? Delivery.sent : Delivery.received,
            sender: _theo,
          ),
          own: own,
          from: const Rect.fromLTWH(20, 120, 160, 40),
          deleteOther: deleteOther,
        ),
      );
      await t.pumpAndSettle();
    }

    Future<void> close() async {
      Navigator.of(t.element(find.text("Reply"))).pop();
      await t.pumpAndSettle();
    }

    await open(own: false, deleteOther: false);
    check(find.text("Delete for everyone")).findsNothing();
    await close();
    await open(own: true, deleteOther: true);
    check(find.text("Delete for everyone")).findsNothing();
    await close();
    await open(own: false, deleteOther: true);
    check(find.text("Delete for everyone")).findsOne();
    check(find.text("Delete for me")).findsOne();
  });

  testWidgets(
    "a chat offers a moderator's delete only where the room gives the power",
    (t) async {
      final session = _Runs(_powers());
      await _chat(t, session);
      check(await _held(t, _theirs)).deepEquals({"Delete for me"});
      await _dismiss(t);

      // The powers are read again behind each menu, so a role just given
      // shows the next time.
      session.powers = _powers(deleteOthers: true);
      await _held(t, _theirs);
      await _dismiss(t);
      check(await _held(t, _theirs))
          .deepEquals({"Delete for me", "Delete for everyone"});
      await _dismiss(t);
      // Never on this account's own messages: those have Delete.
      check(await _held(t, _mine)).deepEquals({"Edit", "Delete"});
    },
  );

  testWidgets("power levels that can't be read never offer a moderator's "
      "delete", (t) async {
    final session = _Runs(_powers(deleteOthers: true))..unread = true;
    await _chat(t, session);
    check(await _held(t, _theirs)).deepEquals({"Delete for me"});
    await _dismiss(t);
    // What any member has stays.
    check(await _held(t, _mine)).deepEquals({"Edit", "Delete"});
  });

  testWidgets("a bridged chat never offers a moderator's delete", (t) async {
    // What the core answers for a bridge's room: not Matrix's own, and no
    // power over other people's messages.
    final session = _Runs(_powers(native: false));
    await _chat(t, session, who: "milo");
    check(await _held(t, "Found it!")).deepEquals({"Delete for me"});
  });

  testWidgets("a room only its listing calls bridged keeps a moderator's "
      "delete", (t) async {
    // The inbox takes a room's network from more than the core's gate
    // believes, such as a member's own profile. What is offered follows
    // the room's power levels, so nobody takes it away by posing.
    final session = _Runs(_powers(deleteOthers: true));
    await _chat(t, session, who: "milo");
    await _held(t, "Found it!");
    await _dismiss(t);
    check(await _held(t, "Found it!"))
        .deepEquals({"Delete for me", "Delete for everyone"});
  });

  testWidgets("a room that takes away edit or delete leaves each out", (
    t,
  ) async {
    final session = _Runs(_powers(edit: false));
    await _chat(t, session);
    check(await _held(t, _mine)).deepEquals({"Delete"});
    await _dismiss(t);

    session.powers = _powers(deleteOwn: false);
    await _held(t, _mine);
    await _dismiss(t);
    check(await _held(t, _mine)).deepEquals({"Edit"});
    await _dismiss(t);

    session.powers = _powers(edit: false, deleteOwn: false);
    await _held(t, _mine);
    await _dismiss(t);
    check(await _held(t, _mine)).isEmpty();
  });

  testWidgets("deleting someone else's message says whose and that it goes for "
      "everyone, then deletes it", (t) async {
    final session = _Runs(_powers(deleteOthers: true));
    await _chat(t, session);
    await _held(t, _theirs);
    await t.tap(find.text("Delete for everyone"));
    await t.pumpAndSettle();
    // Whose it is, by full Matrix ID.
    check(find.text("Delete $_theo's message?")).findsOne();
    check(find.text("Deleted for everyone in this room. This can't be undone."))
        .findsOne();
    check(session.calls).isEmpty();
    await t.tap(
      find.descendant(of: find.byType(Dialog), matching: find.text("Delete")),
    );
    await t.pumpAndSettle();
    check(session.calls).deepEquals(["redact $_room theo-0"]);
  });

  testWidgets("deleting your own message keeps its own question", (t) async {
    final session = _Runs(_powers(deleteOthers: true));
    await _chat(t, session);
    await _held(t, _mine);
    await t.tap(find.text("Delete"));
    await t.pumpAndSettle();
    check(find.text("Delete this message?")).findsOne();
    check(find.text("Deleted for everyone in this room. This can't be undone."))
        .findsNothing();
  });

  testWidgets("limiting a room to its space names each space by ID first", (
    t,
  ) async {
    final session = _Runs(
      _powers(
        rules: ["invite", "restricted"],
        spaces: const [
          RoomSpace(roomId: "!club:example.org", name: "Garden club"),
          RoomSpace(roomId: "!far:far.example"),
        ],
      ),
    );
    await _settings(t, session);
    await t.tap(find.text("Who can join"));
    await t.pumpAndSettle();
    await t.tap(find.text("Members of its space"));
    await t.pumpAndSettle();
    // Each space on its own lines: the name it gives itself, and its ID.
    check(find.text("Garden club")).findsOne();
    check(find.text("!club:example.org")).findsOne();
    check(find.text("!far:far.example")).findsOne();
    check(find.textContaining("without an invite")).findsOne();
    check(session.calls).isEmpty();
    await t.tap(find.text("Change"));
    await t.pumpAndSettle();
    // Exactly the spaces that were shown.
    check(session.calls)
        .deepEquals(["join restricted !club:example.org !far:far.example"]);
  });

  testWidgets("opening a room to anyone says who can then join and read", (
    t,
  ) async {
    final session = _Runs(_powers(rules: ["invite", "public"]));
    await _settings(t, session);
    await t.tap(find.text("Who can join"));
    await t.pumpAndSettle();
    await t.tap(find.text("Anyone"));
    await t.pumpAndSettle();
    check(find.textContaining("Anyone on Matrix can join without an invite"))
        .findsOne();
    // History is "Members, all of it": whoever joins reads the past too.
    check(find.textContaining("everything already sent")).findsOne();
  });

  testWidgets("opening history to anyone says it is read without joining", (
    t,
  ) async {
    final session = _Runs(_powers(history: true));
    await _settings(t, session);
    await t.tap(find.text("Who can read history"));
    await t.pumpAndSettle();
    await t.tap(find.text("Anyone, without joining"));
    await t.pumpAndSettle();
    check(find.textContaining("without joining or being invited")).findsOne();
    check(find.textContaining("Messages already sent may become readable"))
        .findsOne();
    await t.tap(find.text("Change"));
    await t.pumpAndSettle();
    check(session.calls).deepEquals(["history world_readable"]);
  });

  testWidgets("an address is a plain name on this account's server", (t) async {
    final session = _Runs(_powers(alias: true));
    await _settings(t, session);
    await t.tap(find.text("Address"));
    await t.pumpAndSettle();
    final String server = session.userId().split(":").skip(1).join(":");
    for (final bad in [
      "Allotment",
      "allot ment",
      "allotment:elsewhere.example",
      "all\u043etment",
      "allot\u202ement",
    ]) {
      await t.enterText(find.byType(TextField), bad);
      await t.pumpAndSettle();
      check(because: bad, find.text("Save").hitTestable()).findsNothing();
      check(
        because: bad,
        find.textContaining("lowercase letters, numbers"),
      ).findsOne();
    }
    await t.enterText(find.byType(TextField), "allotment-2:$server");
    await t.pumpAndSettle();
    await t.tap(find.text("Save"));
    await t.pumpAndSettle();
    check(session.calls).deepEquals(["alias allotment-2:$server"]);
  });

  testWidgets("stepping down as the only admin says nobody can undo it", (
    t,
  ) async {
    const me = "@me:example.org";
    final session = _Runs(_powers(), [
      _person(
        me,
        "Me",
        role: "admin",
        roles: ["member", "moderator"],
        me: true,
        onlyAdmin: true,
      ),
    ]);
    check(moderationItems(session.people.single).map((i) => i.label))
        .deepEquals(["Step down to member", "Step down to moderator"]);
    late BuildContext context;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold();
          },
        ),
      ),
    );
    unawaited(
      moderate(
        context,
        moderator: session,
        room: _room,
        person: session.people.single,
        name: "Me",
        action: (kind: ModerationKind.role, role: "member"),
      ),
    );
    await t.pumpAndSettle();
    check(find.text("Step down to member?")).findsOne();
    check(find.text(me)).findsOne();
    check(find.textContaining("No one else in this room")).findsOne();
    check(find.textContaining("can't be undone")).findsOne();
    check(session.calls).isEmpty();
    await t.tap(find.text("Step down"));
    await t.pumpAndSettle();
    check(session.calls).deepEquals(["role $me member"]);
  });

  testWidgets("stepping down with another admin says who can undo it", (
    t,
  ) async {
    final RoomPerson mine = _person(
      "@me:example.org",
      "Me",
      role: "admin",
      roles: ["member"],
      me: true,
    );
    late BuildContext context;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold();
          },
        ),
      ),
    );
    unawaited(
      moderate(
        context,
        moderator: _Runs(_powers()),
        room: _room,
        person: mine,
        name: "Me",
        action: (kind: ModerationKind.role, role: "member"),
      ),
    );
    await t.pumpAndSettle();
    check(find.textContaining("No one else in this room")).findsNothing();
    check(find.textContaining("You can't undo this yourself")).findsOne();
  });

  testWidgets("a name can't rewrite the question it is asked in", (t) async {
    // A right-to-left override, a line break, and far too much of it.
    final name = "\u202eTheo\u202c\nEllis${"!" * 200}";
    final session = _Runs(_powers(), [_person(_theo, name, ban: true)]);
    late BuildContext context;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold();
          },
        ),
      ),
    );
    unawaited(
      moderate(
        context,
        moderator: session,
        room: _room,
        person: session.people.single,
        name: name,
        action: (kind: ModerationKind.ban, role: null),
      ),
    );
    await t.pumpAndSettle();
    check(askedName(name)).equals("Theo Ellis${"!" * 30}…");
    check(find.text("Ban ${askedName(name)}?")).findsOne();
    // Who it is about, on a line of its own.
    check(find.text(_theo)).findsOne();
    check(askedName("  \u2066\u200f ")).equals("this person");
  });

  testWidgets("an ID that hides something says so where someone is banned", (
    t,
  ) async {
    const odd = "@theo\u200b:example.org";
    final session = _Runs(_powers(), [_person(odd, "Theo Ellis", ban: true)]);
    late BuildContext context;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold();
          },
        ),
      ),
    );
    unawaited(
      moderate(
        context,
        moderator: session,
        room: _room,
        person: session.people.single,
        name: "Theo Ellis",
        action: (kind: ModerationKind.ban, role: null),
      ),
    );
    await t.pumpAndSettle();
    check(find.text(r"@theo\u{200b}:example.org")).findsOne();
    await t.tap(find.widgetWithText(InkWell, "Ban"));
    await t.pumpAndSettle();
    // Whom it bans is still the ID itself.
    check(session.calls.single).contains(odd);
  });

  testWidgets("a room only its listing calls bridged keeps its moderation", (
    t,
  ) async {
    final session = _Runs(_powers(), [
      _person(_theo, "Theo Ellis", kick: true, ban: true),
    ]);
    await _people(t, session, matrix: false);
    await t.tap(find.byTooltip("More for Theo Ellis"));
    await t.pumpAndSettle();
    check(find.text("Remove")).findsOne();
    check(find.text("Ban")).findsOne();
    // Matrix's ignore list is for people on Matrix.
    check(find.text("Ignore on Matrix")).findsNothing();
  });
}

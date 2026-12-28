import "dart:async";

import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart"
    show addTearDown, find, group, pumpEventQueue;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/people/application/auto_join.dart";
import "package:loom_ui_shell/src/features/people/domain/agents.dart";
import "package:loom_ui_shell/src/features/people/domain/people_book.dart";
import "package:loom_ui_shell/src/features/people/presentation/agent_join.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

import "fixed_clock.dart";

/// The agents' auto-joiner: whose invites are joined without a tap, and whose
/// never are.
void main() {
  const ada = "@ada-agent:agents.example.org";
  const bo = "@bo-agent:agents.example.org";
  const rule = "@*-agent:agents.example.org";
  const invited = "!new:agents.example.org";

  MockInvite invite(String? by, {String id = invited, bool space = false}) =>
      (roomId: id, name: "Ada", inviter: by, space: space);

  /// A device: a session with [invites] waiting, its book and its joiner.
  Future<(MockLoom, AddressBook)> device({
    List<MockInvite> invites = const [],
    ContactSyncPort? remote,
    MockLoom? session,
  }) async {
    final MockLoom loom = session ?? MockLoom(invites: invites);
    final book = AddressBook(loom, null, noLinks, remote: remote)..ready = true;
    final StreamSubscription<List<RoomSummary>> rooms = loom.rooms().listen(
      book.update,
    );
    final joiner = AutoJoiner(book, loom);
    addTearDown(() async {
      joiner.dispose();
      await rooms.cancel();
      book.dispose();
    });
    await pumpEventQueue();
    return (loom, book);
  }

  Future<void> trust(AddressBook book, [String r = rule]) async {
    await book.addAgentRule(r);
    await book.setRuleJoins(r, on: true);
    await pumpEventQueue();
  }

  List<String> joined(MockLoom loom) => [
    for (final j in loom.autoJoined) j.roomId,
  ];

  test("nothing is joined until a rule says so", () async {
    final (MockLoom loom, AddressBook book) = await device(
      invites: [invite(ada)],
    );
    check(joined(loom)).isEmpty();
    // A rule only makes agents. Joining is a switch of its own, off.
    await book.addAgentRule(rule);
    await pumpEventQueue();
    check(book.ruleJoins(rule)).isFalse();
    check(joined(loom)).isEmpty();
    await book.setRuleJoins(rule, on: true);
    await pumpEventQueue();
    check(joined(loom)).deepEquals([invited]);
  });

  test("direct and group invites from a matching sender are joined", () async {
    final (MockLoom loom, AddressBook book) = await device();
    await trust(book);
    loom
      ..invite(invite(ada))
      ..invite(invite(bo, id: "!team:elsewhere.test"));
    await pumpEventQueue();
    check(joined(loom)).unorderedEquals([invited, "!team:elsewhere.test"]);
    check(loom.autoJoined.first.inviter).equals(ada);
  });

  test("an unreadable inviter, another server or a name never joins", () async {
    final (MockLoom loom, AddressBook book) = await device(
      invites: [
        invite(null, id: "!a:x.test"),
        invite("@ada-agent:evil.test", id: "!b:x.test"),
        invite("@ada-agent:agents.example.org.evil.test", id: "!c:x.test"),
        invite("@petra:agents.example.org", id: "!d:x.test"),
        invite(ada, id: "!space:x.test", space: true),
      ],
    );
    await trust(book);
    check(joined(loom)).isEmpty();
  });

  test("a contact marked not an agent is not joined by a rule", () async {
    final (MockLoom loom, AddressBook book) = await device();
    await book.setAgentAccount(ada, on: false);
    await trust(book);
    loom.invite(invite(ada));
    await pumpEventQueue();
    check(joined(loom)).isEmpty();
  });

  test("a grant to one agent is that account and no other", () async {
    final (MockLoom loom, AddressBook book) = await device();
    await book.setAgentAccount(ada, on: true);
    await book.setJoinsUsers([ada], on: true);
    await pumpEventQueue();
    loom
      ..invite(invite(bo, id: "!bo:x.test"))
      ..invite(invite(ada));
    await pumpEventQueue();
    check(joined(loom)).deepEquals([invited]);
  });

  test("unmarking an agent takes its grant", () async {
    final (MockLoom loom, AddressBook book) = await device();
    await book.setAgentAccount(ada, on: true);
    await book.setJoinsUsers([ada], on: true);
    await book.setAgentAccount(ada, on: false);
    await book.setAgentAccount(ada, on: true);
    check(book.joinUsers).isEmpty();
    loom.invite(invite(ada));
    await pumpEventQueue();
    check(joined(loom)).isEmpty();
  });

  test("a rule removed and added again does not join until asked", () async {
    final (MockLoom loom, AddressBook book) = await device();
    await trust(book);
    await book.removeAgentRule(rule);
    await book.addAgentRule(rule);
    check(book.ruleJoins(rule)).isFalse();
    // An app without the switch removes and adds the rule alone.
    await book.setRuleJoins(rule, on: true);
    book.store
      ..put("agentRule/$rule", false)
      ..put("agentRule/$rule", true);
    await book.commit();
    check(book.ruleJoins(rule)).isFalse();
    loom.invite(invite(ada));
    await pumpEventQueue();
    check(joined(loom)).isEmpty();
  });

  test("a chat this device has been in is not joined again", () async {
    final (MockLoom loom, AddressBook book) = await device();
    await trust(book);
    loom.invite(invite(ada));
    await pumpEventQueue();
    check(joined(loom)).deepEquals([invited]);
    // Removed by the agent and asked back, over and over: it waits for a tap.
    for (var i = 0; i < 3; i++) {
      loom.remove(invited);
      await pumpEventQueue();
      loom.invite(invite(ada));
      await pumpEventQueue();
    }
    check(joined(loom)).deepEquals([invited]);
  });

  test("nor is one joined by hand before, after a restart", () async {
    final (MockLoom loom, AddressBook book) = await device(
      invites: [invite(ada)],
    );
    await loom.acceptInvite(roomId: invited);
    await pumpEventQueue();
    loom.remove(invited);
    await trust(book);
    loom.invite(invite(ada));
    await pumpEventQueue();
    // The joiner of the next run has tried nothing yet.
    final next = AutoJoiner(book, loom);
    addTearDown(next.dispose);
    await pumpEventQueue();
    check(joined(loom)).isEmpty();
  });

  test("a chat left or declined is kept out, on every device", () async {
    final cloud = _Cloud();
    final (MockLoom phone, AddressBook a) = await device(
      remote: cloud.toPort(),
    );
    await a.sync();
    await a.addAgentRule(rule);
    // Turned down in another client, before joining was switched on.
    phone
      ..invite(invite(ada))
      ..declinedElsewhere(invited);
    await pumpEventQueue();
    check(a.blocked(invited)).isTrue();
    await a.setRuleJoins(rule, on: true);
    await a.sync();

    final (MockLoom laptop, AddressBook b) = await device(
      remote: cloud.toPort(),
    );
    await b.sync();
    laptop.invite(invite(ada));
    await pumpEventQueue();
    check(b.blocked(invited)).isTrue();
    check(joined(laptop)).isEmpty();
  });

  test("the book is read again right before joining", () async {
    final cloud = _Cloud();
    final (MockLoom phone, AddressBook a) = await device(
      remote: cloud.toPort(),
    );
    await a.sync();
    await trust(a);
    await a.sync();
    final (MockLoom laptop, AddressBook b) = await device(
      remote: cloud.toPort(),
    );
    await b.sync();
    // The phone declines; the laptop has not been told of it yet.
    phone
      ..invite(invite(ada, id: "!x:x.test"))
      ..declinedElsewhere("!x:x.test");
    await a.block([invited]);
    await a.sync();
    check(b.blocked(invited)).isFalse();
    laptop.invite(invite(ada));
    await pumpEventQueue();
    check(joined(laptop)).isEmpty();
  });

  test("nothing is joined while the contact book can't be read", () async {
    final cloud = _Cloud()..unreadable = true;
    final (MockLoom loom, AddressBook book) = await device(
      remote: cloud.toPort(),
    );
    await trust(book);
    loom.invite(invite(ada));
    await pumpEventQueue();
    check(joined(loom)).isEmpty();
    check(book.joinsSynced).isFalse();
    cloud.unreadable = false;
    await book.sync();
    await pumpEventQueue();
    check(joined(loom)).deepEquals([invited]);
  });

  test("nothing is joined before the rooms are synced", () async {
    final loom = MockLoom(invites: [invite(ada)]);
    final book = AddressBook(loom, null, noLinks);
    addTearDown(book.dispose);
    book.store.put("agentRule/$rule", true);
    book.update(await loom.rooms().first);
    await book.setRuleJoins(rule, on: true);
    final joiner = AutoJoiner(book, loom);
    addTearDown(joiner.dispose);
    await pumpEventQueue();
    check(joined(loom)).isEmpty();
  });

  testWidgets("a join that fails is tried three times, further apart", (
    t,
  ) async {
    final loom = MockLoom(invites: [invite(ada)])..joinsFail = true;
    final book = AddressBook(loom, null, noLinks)..ready = true;
    final StreamSubscription<List<RoomSummary>> rooms = loom.rooms().listen(
      book.update,
    );
    final joiner = AutoJoiner(book, loom);
    await book.addAgentRule(rule);
    await book.setRuleJoins(rule, on: true);
    await t.pump();
    check(loom.joinTries).equals(1);
    await book.commit();
    await t.pump(const Duration(seconds: 1));
    check(loom.joinTries).equals(1);
    await t.pump(const Duration(minutes: 1));
    await t.pump(const Duration(minutes: 5));
    await t.pump(const Duration(hours: 1));
    check(loom.joinTries).equals(3);
    joiner.dispose();
    unawaited(rooms.cancel());
    book.dispose();
  });

  test("a chat just joined counts as one this device has been in", () async {
    final (MockLoom _, AddressBook book) = await device();
    await trust(book);
    // Joined, and removed again before the room list ever said so.
    book
      ..joinedFrom(invited, ada)
      ..update(await MockLoom(invites: [invite(ada)]).rooms().first);
    check(book.joinable).isEmpty();
  });

  test("a chat just joined has 72 hours before it is archived", () async {
    final (MockLoom loom, AddressBook book) = await device();
    await trust(book);
    loom.invite(invite(ada));
    await pumpEventQueue();
    check(joined(loom)).deepEquals([invited]);
    check(book.agentKept.keys).contains(invited);
  });

  // One account, two direct chats: the latest word on the account holds.
  for (final (String first, String second) in [
    ("marquee-discord", "courier-matrix"),
    ("courier-matrix", "marquee-discord"),
  ]) {
    test(
      "unmarked on $second, an agent marked on $first is not joined",
      () async {
        final loom = MockLoom(
          agents: true,
          dmUsers: {"!$first:example.org": ada, "!$second:example.org": ada},
        );
        final (MockLoom _, AddressBook book) = await device(session: loom);
        String card(String room) => book.cards
            .singleWhere(
              (c) => c.routes.any((r) => r.roomId == "!$room:example.org"),
            )
            .id;
        await trust(book);
        await book.setAgent(card(first), on: true);
        await book.setAgent(card(second), on: false);
        check(book.joinsFrom(ada)).isFalse();
        loom.invite(invite(ada));
        await pumpEventQueue();
        check(joined(loom)).isEmpty();
      },
    );
  }

  testWidgets("the contact's switch is on while any of its agents is joined", (
    t,
  ) async {
    final session = MockLoom();
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const MaterialApp(home: Scaffold(body: AgentJoin([ada, bo]))),
      ),
    );
    final AddressBook book = ProviderScope.containerOf(
      t.element(find.byType(AgentJoin)),
    ).read(addressBookProvider(session));
    await book.addAgentRule(rule);
    // One of the two was switched on before they were one contact.
    await book.setJoinsUsers([ada], on: true);
    await t.pumpAndSettle();
    check(t.widget<Switch>(find.byType(Switch)).value).isTrue();
    check(find.text("From $ada")).findsOne();
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    check(book.joinUsers).isEmpty();
  });

  test(
    "a person combined with an agent keeps their chat out of the archive",
    () async {
      final String human = MockLoom().book.contacts
          .singleWhere((p) => p.name == "Remy Diaz")
          .routes
          .first
          .roomId;
      const bot = "!marquee-discord:example.org";
      final loom = MockLoom(
        agents: true,
        dmUsers: {human: "@remy:x.test", bot: ada},
      );
      final (MockLoom _, AddressBook book) = await device(session: loom);
      Contact card(String room) =>
          book.cards.singleWhere((c) => c.routes.any((r) => r.roomId == room));
      await book.setAgent(card(bot).id, on: true);
      check(book.agentChats).contains(bot);
      await book.link(card(bot), card(human));
      check(card(human).agent).isTrue();
      check(book.agentChats).contains(bot);
      check(book.agentChats).not((c) => c.contains(human));
    },
  );

  test("the waiting invites a rule would join are counted", () async {
    final (MockLoom _, AddressBook book) = await device(
      invites: [
        invite(ada),
        invite(bo, id: "!b:x.test"),
        invite("@ada-agent:evil.test", id: "!c:x.test"),
        invite(null, id: "!d:x.test"),
      ],
    );
    check(book.waitingFor((user) => matchesAgentRule(rule, user))).equals(2);
  });

  test("a rule says in words who it lets in", () {
    check(whoMatches("@*:example.org")).equals("any account on example.org");
    check(
      whoMatches(rule),
    ).equals("any account on agents.example.org whose ID looks like @*-agent");
    check(whoMatches(ada)).equals(ada);
    check(broadRuleWarning("@*:example.org")).isNotNull().contains("everyone");
    check(broadRuleWarning(rule)).isNotNull().contains("Anyone who can");
    check(broadRuleWarning(ada)).isNull();
  });

  group("72 hours", () {
    test("is what an agent's read chat waits before it is archived", () {
      final DateTime now = clock.now();
      bool quiet(Duration ago, {int? kept}) => quietSince(
        now.subtract(ago),
        kept: kept,
        before: now.subtract(agentQuiet),
      );
      check(agentQuiet).equals(const Duration(hours: 72));
      check(quiet(const Duration(hours: 71))).isFalse();
      check(quiet(const Duration(hours: 73))).isTrue();
      // Unarchived by hand, it has the 72 hours again.
      check(quiet(const Duration(days: 9), kept: now.millisecondsSinceEpoch))
          .isFalse();
      // A chat with no time to go by stays.
      check(quietSince(DateTime.fromMillisecondsSinceEpoch(0), before: now))
          .isFalse();
    });
  });
}

/// One account's contact book on the server, and a device's way to it.
class _Cloud {
  String? data;
  bool unreadable = false;
  ContactSyncPort toPort() => _Port(this);
}

class _Port implements ContactSyncPort {
  new(this.cloud);
  final _Cloud cloud;

  @override
  Future<void> unlockContacts({required String key}) async {}

  @override
  Future<String?> readContacts() async {
    if (cloud.unreadable) throw StateError("Device verification required");
    return cloud.data;
  }

  @override
  Future<void> writeContacts({required String data}) async => cloud.data = data;

  @override
  Stream<Object?> updates() => const Stream.empty();
}

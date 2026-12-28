import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_contacts/loom_contacts.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/people/domain/agents.dart";
import "package:loom_ui_shell/src/features/people/domain/people_book.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

/// #439 and the Agents tab: who is an agent, and where their chats are listed.
void main() {
  const ada = "@ada-agent:agents.example.org";
  const petra = "@petra:example.org";
  const rule = "@*-agent:agents.example.org";

  AddressBook open([List<RoomSummary> rooms = const []]) {
    final book = AddressBook(MockLoom(), null, noLinks)
      ..ready = true
      ..update(rooms);
    addTearDown(book.dispose);
    return book;
  }

  RoomSummary room(
    String id,
    String name, {
    String? dm,
    List<String>? members = const [],
    bool channel = false,
    bool bot = false,
    bool invite = false,
  }) => RoomSummary(
    id: id,
    name: name,
    unread: BigInt.zero,
    previewSettled: true,
    lastRead: false,
    encrypted: true,
    network: "matrix",
    dmIdentifiers: [?dm],
    dmUser: dm,
    agentMembers: members,
    isDirect: dm != null,
    markedUnread: false,
    invite: invite,
    isSpace: false,
    isChannel: channel,
    isBridgeBot: bot,
    favourite: false,
    lowPriority: false,
    muted: false,
    archived: false,
    faces: const [],
    reactions: true,
  );

  /// Where the chat in [room] is listed, and whether its contact is badged.
  (Kind, bool) at(AddressBook book, String room) {
    final Contact p = book.cards.singleWhere(
      (c) => c.routes.any((r) => r.roomId == room),
    );
    return (p.kind, p.agent);
  }

  const dm = "!ada:example.org";
  const team = "!team:example.org";
  List<RoomSummary> two() => [
    room(dm, "Ada", dm: ada),
    room(team, "Launch", members: [ada]),
  ];

  group("agents kept to mentions", () {
    Future<(MockLoom, AddressBook)> quiet([
      List<RoomSummary> rooms = const [],
    ]) async {
      final session = MockLoom();
      final book = AddressBook(session, null, noLinks)
        ..ready = true
        ..update(rooms);
      addTearDown(book.dispose);
      await book.addAgentRule(rule);
      return (session, book);
    }

    test("a rule is sent as it is, to take in agents that come later", () async {
      final (MockLoom session, AddressBook book) = await quiet(two());
      await book.setAgentQuiet(on: true);
      check(session.quietSenders).deepEquals([rule]);
    });

    test("an account marked by hand is sent by its ID", () async {
      final (MockLoom session, AddressBook book) = await quiet();
      await book.setAgentQuiet(on: true);
      await book.setAgentAccount(petra, on: true);
      check(session.quietSenders).deepEquals([rule, petra]);
    });

    test("a rule with an exception is spelled out without it", () async {
      const bea = "@bea-agent:agents.example.org";
      final (MockLoom session, AddressBook book) = await quiet([
        ...two(),
        room("!bea:example.org", "Bea", dm: bea),
      ]);
      await book.setAgentQuiet(on: true);
      await book.setAgentAccount(bea, on: false);
      check(session.quietSenders).deepEquals([ada]);
    });

    test("switched off, nobody is quiet", () async {
      final (MockLoom session, AddressBook book) = await quiet(two());
      await book.setAgentQuiet(on: true);
      await book.setAgentQuiet(on: false);
      check(session.quietSenders).isEmpty();
    });

    test("an account that never chose has no rules written", () async {
      final (MockLoom session, _) = await quiet(two());
      check(session.quietAsked).equals(0);
    });
  });

  test("a rule is a glob over the localpart and one exact server", () {
    check(validAgentRule(rule)).isTrue();
    check(validAgentRule("@*:agents.example.org")).isTrue();
    for (final bad in [
      "*-agent",
      "@*-agent",
      "@*-agent:*",
      "@*-agent:*.example.org",
      "@ada:example.org extra",
    ]) {
      check(because: bad, validAgentRule(bad)).isFalse();
    }
    check(matchesAgentRule(rule, ada)).isTrue();
    check(matchesAgentRule(rule, "@ada-agent:example.org")).isFalse();
    check(matchesAgentRule(rule, "@ada-agent:agents.example.org.test"))
        .isFalse();
    check(matchesAgentRule("@a.b:example.org", "@aXb:example.org")).isFalse();
  });

  test("with no rules and no marks nothing is an agent", () {
    final AddressBook book = open(two());
    check(at(book, dm)).equals((Kind.chats, false));
    check(at(book, team)).equals((Kind.chats, false));
    check(book.agentsShown).isFalse();
  });

  test(
    "a rule moves the direct chat and the mixed room, not by name",
    () async {
      final AddressBook book = open([
        ...two(),
        room("!x:example.org", "helper-agent", dm: petra),
      ]);
      await book.addAgentRule(rule);
      check(at(book, dm)).equals((Kind.agents, true));
      // A room is not a contact: it moves, and carries no badge.
      check(at(book, team)).equals((Kind.agents, false));
      check(at(book, "!x:example.org")).equals((Kind.chats, false));
      check(book.agentsShown).isTrue();
      await book.removeAgentRule(rule);
      check(at(book, dm)).equals((Kind.chats, false));
      check(book.agentsShown).isFalse();
    },
  );

  test("a mark wins over the rules, both ways", () async {
    final AddressBook book = open(two());
    await book.addAgentRule(rule);
    await book.setAgent(book.cardOf(ada)!.id, on: false);
    check(at(book, dm)).equals((Kind.chats, false));
    check(at(book, team)).equals((Kind.chats, false));
    await book.removeAgentRule(rule);
    await book.setAgent(book.cardOf(ada)!.id, on: true);
    check(at(book, dm)).equals((Kind.agents, true));
    check(at(book, team)).equals((Kind.agents, false));
  });

  test("someone with no chat of their own can be marked", () async {
    final AddressBook book = open([
      room(team, "Launch", members: [ada]),
    ]);
    await book.setAgentAccount(ada, on: true);
    check(book.isAgentUser(ada)).isTrue();
    check(at(book, team).$1).equals(Kind.agents);
  });

  test("a channel stays a channel until moved by hand", () async {
    final AddressBook book = open([
      room(team, "Launch", members: [ada], channel: true),
    ]);
    await book.addAgentRule(rule);
    check(at(book, team).$1).equals(Kind.channels);
    await book.moveAgent(book.cards.single, agents: true);
    check(at(book, team).$1).equals(Kind.agents);
    await book.moveAgent(book.cards.single, agents: false);
    check(at(book, team).$1).equals(Kind.chats);
    await book.setChannel(book.cards.single.id, on: true);
    check(at(book, team).$1).equals(Kind.channels);
  });

  test("a move by hand beats the rules and follows an upgrade", () async {
    const next = "!team2:example.org";
    final List<RoomSummary> rooms = [
      room(team, "Launch", members: [ada]),
      room(next, "Launch", members: [ada]),
    ];
    final AddressBook book = open(rooms);
    await book.addAgentRule(rule);
    final Contact old = book.cards.firstWhere(
      (c) => c.routes.single.roomId == team,
    );
    await book.moveAgent(old, agents: false);
    book.upgraded(team, to: next);
    check(at(book, next).$1).equals(Kind.chats);
  });

  test("an invite and a bridge bot's chat stay where they are", () async {
    final AddressBook book = open([
      room("!inv:example.org", "Ada", dm: ada, members: [ada], invite: true),
      room("!bot:example.org", "Bot", dm: ada, members: [ada], bot: true),
    ]);
    await book.addAgentRule(rule);
    check(at(book, "!inv:example.org")).equals((Kind.chats, false));
    check(at(book, "!bot:example.org")).equals((Kind.chats, false));
  });

  test("a room stays put while its members are not known again", () async {
    final AddressBook book = open(two());
    await book.addAgentRule(rule);
    book.update([room(team, "Launch", members: null)]);
    check(at(book, team).$1).equals(Kind.agents);
    // And when the core does know, its answer counts.
    book.update([room(team, "Launch")]);
    check(at(book, team).$1).equals(Kind.chats);
  });

  test("combining a marked agent keeps the mark", () async {
    const other = "!ada-too:example.org";
    final AddressBook book = open([
      room(dm, "Ada", dm: ada),
      room(other, "Ada K", dm: "@ada:example.org"),
    ]);
    final Contact plain = book.cardOf("@ada:example.org")!;
    await book.setAgent(book.cardOf(ada)!.id, on: true);
    await book.link(plain, book.cardOf(ada)!);
    check(at(book, other)).equals((Kind.agents, true));
    check(at(book, dm)).equals((Kind.agents, true));
  });

  test("an older app is not told to take a marked chat out of Chats", () async {
    final AddressBook book = open(two());
    await book.setAgent(book.cardOf(ada)!.id, on: true);
    check(at(book, dm)).equals((Kind.agents, true));
    // Apps without an Agents tab list nothing whose `agent/<id>` is true.
    check(book.store.ids("agent")).isEmpty();
  });

  test("with nothing to look for, the core is not asked", () {
    final session = MockLoom()
      ..watchedAgents = (rules: const ["untouched"], users: const []);
    final book = AddressBook(session, null, noLinks)
      ..ready = true
      ..update(two());
    addTearDown(book.dispose);
    check(session.watchedAgents.rules).deepEquals(["untouched"]);
  });

  test("this account is never an agent, even marked", () async {
    final AddressBook book = open(two());
    final String me = MockLoom().userId();
    await book.setAgentAccount(me, on: true);
    check(book.isAgentUser(me)).isFalse();
  });

  test("marks, rules and moves travel with the contact book", () async {
    final AddressBook phone = open(two());
    await phone.addAgentRule(rule);
    await phone.setAgent(phone.cardOf(ada)!.id, on: true);
    await phone.moveAgent(
      phone.cards.firstWhere((c) => c.routes.single.roomId == team),
      agents: false,
    );
    final AddressBook laptop = open(two());
    final sent = ContactStore()..merge(phone.store.encode());
    laptop.store.merge(sent.encode());
    laptop.update(two());
    check(laptop.agentRules.toList()).deepEquals([rule]);
    check(at(laptop, dm)).equals((Kind.agents, true));
    check(at(laptop, team).$1).equals(Kind.chats);
  });
}

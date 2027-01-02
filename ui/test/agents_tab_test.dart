import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/components/avatar.dart";
import "package:loom_ui_shell/src/components/network_mark.dart";
import "package:loom_ui_shell/src/components/unread_dot.dart";
import "package:loom_ui_shell/src/features/conversation/domain/agent_quota.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/agent_turn.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/sender_face.dart";
import "package:loom_ui_shell/src/features/media/presentation/link_card.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

/// #439: the Agents tab, the badge, and pinning an agent to Chats.
void main() {
  const name = "Remy Diaz";

  /// The preview as someone with no agents has it.
  MockLoom plain() => MockLoom();

  Future<MockLoom> open(WidgetTester t, MockLoom session) async {
    t.view.physicalSize = const Size(420, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    return session;
  }

  Future<void> window(WidgetTester t, String tab) async {
    await t.tap(find.byTooltip(tab));
    await t.pumpAndSettle();
  }

  Future<void> hold(WidgetTester t, Finder on, {bool more = true}) async {
    await t.ensureVisible(on);
    await t.pumpAndSettle();
    await t.longPress(on);
    await t.pumpAndSettle();
    if (more) {
      await t.tap(find.text("More"));
      await t.pumpAndSettle();
    }
  }

  Future<void> pick(WidgetTester t, String entry) async {
    await t.tap(find.text(entry));
    await t.pumpAndSettle();
  }

  Finder badge() => find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.label == "Agent",
  );

  const quota =
      '{"v":1,"provider":"anthropic","pool_id":"cl_a","label":"Claude Primary","checked_at":1798874400000,"status":"exhausted","windows":[{"label":"Five hours","remaining_pct":0,"resets_at":2100000000000,"window_sec":18000},{"label":"Weekly","remaining_pct":64,"window_sec":604800}],"actions":[{"kind":"switch_pool","key":"switch:backup","target_pool_id":"cl_b","label":"Switch to Backup"}]}';
  test("quota shares pools across trusted senders and moves only the sender that switched", () async {
    final session = _Prompts();
    void report(String sender, int second, String pool) {
      final String data = quota.replaceFirst("cl_a", pool);
      session.receive(
        _room,
        "Limit reached",
        DateTime.utc(2026, 12, 31, 0, 0, second),
        sender: sender,
        agentJson:
            '{"v":1,"state":"waiting","run":"\$request","_loom_pool":$data}',
      );
    }

    const other = "@other:example.org";
    report(_agent, 1, "cl_a");
    report(other, 2, "cl_a");
    report("@stranger:example.org", 3, "cl_bad");
    bool trusted(String sender) => sender == _agent || sender == other;
    final List<UsagePool> first = quotaPools(
      await session.rooms().first,
      trusted,
    );
    check(first.single.agents.length).equals(2);
    report(_agent, 4, "cl_c");
    final List<UsagePool> next = quotaPools(
      await session.rooms().first,
      trusted,
    );
    check(next.length).equals(2);
    check(next.singleWhere((p) => p.quota.id == "cl_a").agents.single)
        .equals(other);
    check(next.singleWhere((p) => p.quota.id == "cl_c").agents.single)
        .equals(_agent);
  });

  testWidgets(
    "quota appears after a trusted report and uses the exact offered switch",
    (t) async {
      final session = _Prompts();
      await open(t, session);
      await window(t, "Agents");
      check(find.byTooltip("Usage")).findsNothing();
      session.receive(
        _room,
        "Limit reached",
        DateTime.utc(2026, 12, 31),
        sender: _agent,
        agentJson:
            '{"v":1,"state":"waiting","run":"\$request","_loom_pool":$quota}',
        agentParts: '{"dev.petalnet.loom.quota":$quota}',
      );
      await t.pumpAndSettle();
      await window(t, "Usage");
      check(find.text("Claude Primary")).findsOne();
      check(find.text("0% left")).findsOne();
      final ColorScheme scheme = Theme.of(t.element(find.text("Weekly")))
          .colorScheme;
      check(t.widget<Text>(find.text("64% left")).style?.color)
          .equals(scheme.primary);
      check(t.widget<Text>(find.text("0% left")).style?.color)
          .equals(scheme.error);
      check(t.getCenter(find.text("Weekly")).dy)
          .isCloseTo(t.getCenter(find.text("64% left")).dy, 1);
      await t.pageBack();
      await t.pumpAndSettle();
      await pick(t, "Marquee");
      await pick(t, "Switch to Backup");
      check(session.answers.single).equals((_room, "in-0", "switch:backup"));
      await t.pump(const Duration(seconds: 31));
      check(find.textContaining("Switch not confirmed")).findsOne();
    },
  );

  test("quota status never invents standby actions or post-reset balances", () {
    final AgentQuota q = AgentQuota.parse({
      "v": 1,
      "provider": "openai",
      "pool_id": "oa_a",
      "label": "Daily",
      "status": "exhausted",
      "checked_at": 1000,
      "windows": [
        {"label": "Window", "remaining_pct": 0, "resets_at": 2000},
      ],
      "actions": [
        {
          "kind": "switch_pool",
          "key": "shell",
          "label": "Switch",
          "target_pool_id": "other",
        },
      ],
    })!;
    check(q.actions).isEmpty();
    check(q.warn(1999)).isTrue();
    check(q.warn(2000)).isFalse();
    check(q.stale(2000)).isTrue();
  });

  testWidgets("agent byline and linked prose share one column", (t) async {
    const room = "!weekenders-matrix:example.org";
    final session = _Prompts();
    await open(t, session);
    await window(t, "Channels");
    await t.tap(find.text("Weekend walks").hitTestable().first);
    await t.pumpAndSettle();
    final at = DateTime.utc(2027);
    session
      ..receive(room, "I found the trail.", at, sender: _agent)
      ..receive(
        room,
        "Map https://example.org/trail",
        at.add(const Duration(seconds: 1)),
        sender: _agent,
      );
    await t.pumpAndSettle();
    final Finder turns = find.byType(AgentTurn);
    check(turns.evaluate().length).equals(2);
    check(find.byType(LinkCard).evaluate()).isEmpty();
    final Finder face = find.byType(SenderFace).last;
    final Finder byline = find
        .textContaining(RegExp("marquee", caseSensitive: false))
        .last;
    check(t.getCenter(face).dy).equals(t.getCenter(byline).dy);
    for (final words in [
      "I found the trail.",
      "Map https://example.org/trail",
    ]) {
      check(t.getTopLeft(find.text(words, findRichText: true).last).dx)
          .equals(t.getTopLeft(byline).dx);
    }
  });

  testWidgets("agent replies lay out code and lists without clipping", (
    t,
  ) async {
    final session = _Prompts();
    await open(t, session);
    await window(t, "Channels");
    await t.tap(find.text("Weekend walks").hitTestable().first);
    await t.pumpAndSettle();
    final String body = [
      "Try `growth`",
      for (var i = 0; i < 22; i++) "- Action $i",
    ].join("\n");
    session.receive(
      "!weekenders-matrix:example.org",
      body,
      DateTime.utc(2027),
      sender: _agent,
    );
    await t.pumpAndSettle();
    final Finder turn = find.byType(AgentTurn);
    check(find.descendant(of: turn, matching: find.text("Show more")))
        .findsNothing();
    check(
      find.descendant(
        of: turn,
        matching: find.text("Action 21", findRichText: true),
      ),
    ).findsOne();
    check(
      find.descendant(
        of: turn,
        matching: find.textContaining("`growth`", findRichText: true),
      ),
    ).findsNothing();
    check(
      find.descendant(
        of: turn,
        matching: find.textContaining("growth", findRichText: true),
      ),
    ).findsAtLeast(1);
  });

  testWidgets("child stop and staged undo use only their advertised targets", (
    t,
  ) async {
    final session = _Prompts();
    await open(t, session);
    await window(t, "Agents");
    await pick(t, "Marquee");
    session.receive(
      _room,
      "Inspecting",
      DateTime.utc(2026, 12, 31),
      sender: _agent,
      agentJson: r'{"v":1,"state":"working","run":"$request"}',
      agentParts: '{"dev.petalnet.loom.run":{"v":1,"subagents":[{"id":"one","title":"Read docs","status":"running","cancel_key":"❎"},{"id":"two","title":"List files","status":"completed"}]}}',
    );
    await t.pumpAndSettle();
    await pick(t, "1 subagent running");
    check(find.text("List files")).findsOne();
    check(find.byTooltip("Stop List files")).findsNothing();
    await window(t, "Stop Read docs");
    check(session.answers).isEmpty();
    await pick(t, "Stop");
    check(session.answers.single.$3).equals("❎");
    session.receive(
      _room,
      "Changed the title",
      DateTime.utc(2026, 12, 31, 0, 1),
      sender: _agent,
      agentJson: r'{"v":1,"state":"done","run":"$request"}',
      agentParts: '{"dev.petalnet.loom.run":{"v":1,"controls":{"revert_supported":true}}}',
    );
    await t.pumpAndSettle();
    await window(t, "Undo options");
    await pick(t, "Undo to here");
    check(session.sent).isEmpty();
    await pick(t, "Stage undo");
    check(session.sent.single.$3)
        .equals('{"v":1,"action":"revert_stage","event_id":"in-1"}');
    await window(t, "Undo options");
    await pick(t, "Clear staged undo");
    await pick(t, "Clear");
    check(session.sent.last.$3)
        .equals('{"v":1,"action":"revert_clear","event_id":"in-1"}');
  });

  testWidgets("Gallery indexes enabled widgets and trusted file changes", (
    t,
  ) async {
    final session = _Prompts();
    await open(t, session);
    await window(t, "Agents");
    final AddressBook book = ProviderScope.containerOf(
      t.element(find.byType(LoomApp)),
      listen: false,
    ).read(addressBookProvider(session));
    const table =
        '{"dev.petalnet.loom.ui":{"v":1,"id":"report","piece":"table","title":"Weekly totals","rev":1,"data":{"columns":["Day","Count"],"rows":[["Monday",45]]}}}';
    session
      ..receive(
        _room,
        "Table fallback",
        DateTime.utc(2026, 12, 31),
        sender: _agent,
        agentParts: table,
      )
      ..receive(
        _room,
        "File fallback",
        DateTime.utc(2026, 12, 31, 1),
        sender: _agent,
        agentParts: r'{"dev.petalnet.loom.run":{"v":1,"diffs":[{"file":"library.dart","status":"modified","patch":"-old\n+new"}]}}',
      );
    await t.pumpAndSettle();
    await window(t, "Gallery");
    check(find.text("Weekly totals")).findsNothing();
    check(find.text("library.dart")).findsOne();
    await book.setPiecesEnabled(_room, on: true);
    await t.pumpAndSettle();
    await window(t, "Sort outputs");
    await pick(t, "By kind");
    await pick(t, "Tables");
    check(find.text("library.dart")).findsNothing();
    await pick(t, "Weekly totals");
    check(find.text("Monday")).findsOne();
    check(session.sent).isEmpty();
  });

  testWidgets("wide Gallery keeps results beside an inspected patch", (
    t,
  ) async {
    final session = _Prompts();
    await open(t, session);
    t.view.physicalSize = const Size(1280, 800);
    await t.pumpAndSettle();
    await window(t, "Agents");
    session.receive(
      _room,
      "File fallback",
      DateTime.utc(2026, 12, 31),
      sender: _agent,
      agentParts: r'{"dev.petalnet.loom.run":{"v":1,"diffs":[{"file":"library.dart","status":"modified","patch":"@@ -1 +1 @@\n-old\n+new"}]}}',
    );
    await t.pumpAndSettle();
    await window(t, "Gallery");
    await pick(t, "library.dart");
    check(t.getCenter(find.byTooltip("List view")).dy).isLessThan(120);
    check(t.getCenter(find.text("library.dart").first).dx)
        .isLessThan(t.getCenter(find.text("Jump to chat")).dx);
    await pick(t, "Jump to chat");
    // The inbox preview is still visible in the left pane.
    check(t.getCenter(find.text("File fallback").last).dx).isGreaterThan(420);
    check(find.text("Jump to chat")).findsNothing();
    check(session.sent).isEmpty();
  });

  testWidgets("Gallery follows trusted revisions and asks without sending", (
    t,
  ) async {
    final session = _Prompts();
    await open(t, session);
    await window(t, "Agents");
    void tag(int rev, String title, String sender) => session.receive(
      _room,
      "Body for $title",
      DateTime.utc(2026, 12, 31, 12, 0, rev),
      sender: sender,
      agentParts:
          '{"dev.petalnet.loom.artifact":{"v":1,"id":"plan","rev":$rev,"kind":"doc","title":"$title"}}',
    );
    tag(1, "Old plan", _agent);
    tag(2, "New plan", _agent);
    tag(3, "Untrusted", "@stranger:example.org");
    await t.pumpAndSettle();
    check(find.byTooltip("Agent views")).findsNothing();
    await window(t, "Gallery");
    check(find.text("New plan")).findsOne();
    check(find.text("Old plan")).findsNothing();
    check(find.text("Untrusted")).findsNothing();
    await pick(t, "New plan");
    await window(t, "Pin");
    await window(t, "Close preview");
    await window(t, "List view");
    check(find.byTooltip("Unpin")).findsOne();
    await t.enterText(find.byType(EditableText).last, "unmatched");
    await t.pumpAndSettle();
    check(find.text("New plan")).findsNothing();
    await pick(t, "Clear filters");
    await t.enterText(find.byType(EditableText).last, "new");
    await t.pumpAndSettle();
    await pick(t, "New plan");
    check(find.text("Body for New plan")).findsOne();
    await pick(t, "Ask about this");
    check(find.text("Body for New plan")).findsExactly(2);
    check(session.sent).isEmpty();
  });

  testWidgets("run status follows the sender mark, not the room", (t) async {
    const room = "!marquee-discord:example.org";
    const sender = "@marquee:example.org";
    const status = r'{"v":1,"run":"$request","state":"working","steps":2}';
    final session = MockLoom(agents: true, dmUsers: const {room: sender});
    await open(t, session);
    await window(t, "Agents");
    await pick(t, "Marquee");
    final at = DateTime.utc(2026, 12, 31);
    session.receive(
      room,
      "First",
      at,
      sender: "@other:example.org",
      agentJson: status,
    );
    await t.pumpAndSettle();
    check(find.text("Running · 2 steps")).findsNothing();
    session.receive(
      room,
      "Second",
      at.add(const Duration(seconds: 1)),
      sender: sender,
      agentJson: status,
    );
    await t.pumpAndSettle();
    check(find.text("Running · 2 steps")).findsOne();
    await ProviderScope.containerOf(
      t.element(find.byType(LoomApp)),
      listen: false,
    ).read(addressBookProvider(session)).setAgentAccount(sender, on: false);
    await t.pumpAndSettle();
    check(find.text("Running · 2 steps")).findsNothing();
  });

  testWidgets("only a marked sender gets an expandable progress row", (
    t,
  ) async {
    final session = _Prompts();
    await open(t, session);
    await window(t, "Agents");
    await pick(t, "Marquee");
    const status =
        r'{"v":1,"run":"$r","state":"working","step":"Checking seats"}';
    final at = DateTime.utc(2026, 12, 31);
    session.receive(
      _room,
      "Waiting on the cinema",
      at,
      sender: "@other:example.org",
      agentJson: status,
    );
    await t.pumpAndSettle();
    check(find.text("Checking seats")).findsNothing();
    session.receive(
      _room,
      "Checking the seating plan",
      at.add(const Duration(seconds: 1)),
      sender: _agent,
      agentJson: status,
    );
    await t.pumpAndSettle();
    check(find.text("Checking seats")).findsOne();
    final Finder progress = find.ancestor(
      of: find.text("Checking seats"),
      matching: find.byType(AgentTurn),
    );
    Finder action(String label) => find
        .descendant(of: progress, matching: find.byTooltip(label))
        .hitTestable();
    check(action("Copy reply")).findsNothing();
    await pick(t, "Checking seats");
    check(action("Copy reply")).findsOne();
    check(action("React to reply")).findsOne();
  });

  testWidgets("Needs you finds a trusted prompt before its chat opens", (
    t,
  ) async {
    final session = _Prompts();
    await open(t, session);
    await window(t, "Agents");
    const waiting = r'{"v":1,"state":"waiting","run":"$request"}';
    final at = DateTime.utc(2026, 12, 31);
    session.receive(
      _room,
      "Hold seats?",
      at,
      sender: _agent,
      agentJson: waiting,
    );
    await t.pumpAndSettle();
    await window(t, "Needs you");
    check(find.text("Needs you 1")).findsOne();
    check(find.text("Marquee")).findsOne();
    check(find.text("Weather")).findsNothing();
    await window(t, "Group by agent");
    check(find.byTooltip("Group by status")).findsOne();
    await ProviderScope.containerOf(
      t.element(find.byType(LoomApp)),
      listen: false,
    ).read(addressBookProvider(session)).setAgentAccount(_agent, on: false);
    await t.pumpAndSettle();
    check(find.text("Needs you 0")).findsOne();
    check(find.text("Hold seats?")).findsNothing();
  });

  testWidgets(
    "permission note replies to the prompt without a second reaction",
    (t) async {
      final session = _Prompts();
      await open(t, session);
      await window(t, "Agents");
      await pick(t, "Marquee");
      session.receive(
        _room,
        "Run staging checks?",
        DateTime.utc(2026, 12, 31),
        sender: _agent,
        agentJson: r'{"v":1,"state":"waiting","run":"$request","choices":[{"key":"❌","label":"Deny"},{"key":"🔁","label":"Always"},{"key":"✅","label":"Once"}]}',
        agentParts: '{"dev.petalnet.loom.prompt":{"v":1,"kind":"permission","command":"npm test","allow_feedback":true}}',
      );
      await t.pumpAndSettle();
      check(find.text("Grant access")).findsOne();
      check(find.text("npm test")).findsOne();
      check(find.text("Always")).findsNothing();
      check(find.byTooltip("Allow options")).findsNothing();
      await window(t, "Denial options");
      await pick(t, "Deny with note…");
      await t.enterText(find.byType(EditableText).last, "Use the local suite");
      await pick(t, "Send denial");
      check(session.answers).isEmpty();
      check(session.target).equals("in-0");
      check(session.sent.single).equals((
        _room,
        "dev.petalnet.loom.prompt_reply",
        '{"v":1,"decision":"reject","key":"❌","message":"Use the local suite"}',
      ));
      check(find.text("Once")).findsNothing();
    },
  );

  testWidgets(
    "waiting questions have a single answer surface in the composer",
    (t) async {
      final session = _Prompts();
      await open(t, session);
      await window(t, "Agents");
      await pick(t, "Marquee");
      final AddressBook book = ProviderScope.containerOf(
        t.element(find.byType(LoomApp)),
        listen: false,
      ).read(addressBookProvider(session));
      await book.setPiecesEnabled(_room, on: true);
      session.receive(
        _room,
        "Screening?",
        DateTime.utc(2026, 12, 31),
        sender: _agent,
        agentJson: r'{"v":1,"state":"waiting","run":"$request"}',
        agentParts: '{"dev.petalnet.loom.ui":{"v":1,"id":"schedule","rev":1,"piece":"questions","data":{"questions":[{"id":"time","question":"When?","options":[{"label":"Noon"},{"label":"Evening"}]}]}}}',
      );
      await t.pumpAndSettle();
      check(find.text("Noon")).findsOne();
      check(
        find.descendant(
          of: find.byType(AgentTurn),
          matching: find.text("Noon"),
        ),
      ).findsNothing();
      await pick(t, "Noon");
      check(session.sent.single.$3).contains('"value":{"time":"Noon"}');
    },
  );

  testWidgets(
    "only opted-in rooms show native questions and send the chosen value",
    (t) async {
      final session = _Prompts();
      await open(t, session);
      await window(t, "Agents");
      await pick(t, "Marquee");
      final AddressBook book = ProviderScope.containerOf(
        t.element(find.byType(LoomApp)),
        listen: false,
      ).read(addressBookProvider(session));
      session.receive(
        _room,
        "Choose a time",
        DateTime.utc(2026, 12, 31),
        sender: _agent,
        agentParts: '{"dev.petalnet.loom.ui":{"v":1,"id":"show","rev":1,"title":"Showtime","piece":"questions","data":{"questions":[{"id":"time","question":"When?","options":[{"label":"Tonight"},{"label":"Tomorrow"}]}]}}}',
      );
      await t.pumpAndSettle();
      check(find.text("Choose a time")).findsOne();
      check(find.text("Tonight")).findsNothing();
      await book.setPiecesEnabled(_room, on: true);
      await t.pumpAndSettle();
      check(find.byTooltip("Generated widgets")).findsOne();
      await window(t, "Generated widgets");
      check(find.text("Jump")).findsOne();
      await pick(t, "Jump");
      await pick(t, "Tonight");
      check(session.sent.single.$2).equals("dev.petalnet.loom.ui_event");
      check(session.sent.single.$3).contains('"value":{"time":"Tonight"}');
      await book.setAgentAccount(_agent, on: false);
      await t.pumpAndSettle();
      check(find.text("Tonight")).findsNothing();
      check(find.text("Choose a time")).findsOne();
    },
  );

  testWidgets(
    "typed form, card action and updated chart share the widget list",
    (t) async {
      final session = _Prompts();
      await open(t, session);
      await window(t, "Agents");
      await pick(t, "Marquee");
      final AddressBook book = ProviderScope.containerOf(
        t.element(find.byType(LoomApp)),
        listen: false,
      ).read(addressBookProvider(session));
      await book.setPiecesEnabled(_room, on: true);
      var seq = 0;
      Future<void> piece(String json) async {
        session.receive(
          _room,
          "Plain fallback",
          DateTime.utc(2026, 12, 31, 0, 0, seq++),
          sender: _agent,
          agentParts: '{"dev.petalnet.loom.ui":$json}',
        );
        await t.pumpAndSettle();
      }

      await piece(
        '{"v":1,"id":"seats","piece":"form","rev":1,"data":{"fields":[{"type":"number","label":"Seats","id":"n","required":true}]}}',
      );
      await pick(t, "Submit");
      check(find.text("Complete Seats.")).findsOne();
      await t.enterText(find.byType(TextFormField), "2");
      await book.setPiecesEnabled(_room, on: false);
      await t.pumpAndSettle();
      check(find.byType(TextFormField)).findsNothing();
      await book.setPiecesEnabled(_room, on: true);
      await t.pumpAndSettle();
      check(find.text("2")).findsOne();
      await pick(t, "Submit");
      check(session.sent.single.$3).contains('"value":{"n":2}');
      await book.setPiecesEnabled(_room, on: false);
      await t.pumpAndSettle();
      await book.setPiecesEnabled(_room, on: true);
      await t.pumpAndSettle();
      check(find.text("Change")).findsOne();
      await piece(
        '{"v":1,"id":"films","piece":"cards","rev":1,"data":{"items":[{"id":"a","title":"Film","actions":[{"id":"reserve","label":"Reserve"}]}]}}',
      );
      await pick(t, "Reserve");
      check(session.sent.last.$3)
          .contains('"value":{"item":"a","action":"reserve"}');
      await piece(
        '{"v":1,"id":"prices","piece":"chart","title":"Seats sold","rev":1,"data":{"kind":"bar","x":"day","series":[{"key":"num"}],"rows":[{"day":"Sun","num":2},{"day":"Mon","num":3}]}}',
      );
      await piece(
        '{"v":1,"id":"prices","piece":"chart","rev":2,"base_rev":1,"patch":[{"op":"replace","path":"/rows/1/num","value":8}]}',
      );
      check(find.text("num 8.0")).findsOne();
      check(find.text("Updated Seats sold · Show")).findsOne();
      await window(t, "Previous version");
      check(find.text("num 3.0")).findsOne();
      await window(t, "More options");
      await pick(t, "Generated widgets");
      check(find.text("Jump").evaluate().length).equals(3);
    },
  );

  testWidgets("review opens beside a wide chat and dedents the narrow patch", (
    t,
  ) async {
    final session = _Prompts();
    await open(t, session);
    await window(t, "Agents");
    await pick(t, "Marquee");
    session.receive(
      _room,
      "Review the edit",
      DateTime.utc(2026, 12, 31),
      sender: _agent,
      agentParts: r'{"dev.petalnet.loom.run":{"v":1,"diffs":[{"file":"app.dart","status":"modified","patch":"@@ -1 +1 @@\n-    old\n+    new"}]}}',
    );
    await t.pumpAndSettle();
    await pick(t, "app.dart");
    check(find.text("+new")).findsOne();
    check(find.text("Review the edit")).findsNothing();
    t.view.physicalSize = const Size(1280, 900);
    await t.pumpAndSettle();
    check(find.text("Review changes")).findsOne();
    check(find.text("Review the edit")).findsOne();
    await window(t, "Close review");
    check(find.text("Review changes")).findsNothing();
  });

  testWidgets("agent controls follow the advertised run and exact model ID", (
    t,
  ) async {
    final session = _Prompts();
    await open(t, session);
    await window(t, "Agents");
    await pick(t, "Marquee");
    session.receive(
      _room,
      "Inspecting",
      DateTime.utc(2026, 12, 31),
      sender: _agent,
      agentJson: r'{"v":1,"state":"working","run":"$request"}',
      agentParts: '''
        {"dev.petalnet.loom.run":{"v":1,
        "tools":[{"name":"Search","status":"running","detail":"Seats"}],
        "todos":[{"content":"Check seats","status":"in_progress"}],
        "controls":{"delivery":["steer","queue"],"cancel_key":"🛑","models":[{"id":"p/a#medium","label":"A · Medium","active":true},
        {"id":"p/b#high","label":"B · High"}],"commands":[{"name":"plan"}]}}}''',
    );
    await t.pumpAndSettle();
    await pick(t, "0/1 steps");
    check(find.textContaining("Check seats")).findsOne();
    await pick(t, "Used Search");
    check(find.textContaining("running · Seats")).findsOne();
    check(find.byTooltip("Change model")).findsNothing();
    await t.tap(find.byType(EditableText).last);
    await t.pumpAndSettle();
    await pick(t, "A · Medium");
    await pick(t, "B · High");
    check(session.sent.single).equals((
      _room,
      "dev.petalnet.loom.control",
      r'{"v":1,"action":"switch_model","model":"p/b#high","run":"$request"}',
    ));
    await t.enterText(find.byType(EditableText).last, "/pl");
    await t.pumpAndSettle();
    await pick(t, "/plan");
    check(
      t.widget<EditableText>(find.byType(EditableText).last).controller.text,
    ).equals("/plan ");
    final TestGesture holdSend = await t.startGesture(
      t.getCenter(find.byTooltip("Send message")),
    );
    await t.pump(const Duration(milliseconds: 700));
    await t.pumpAndSettle();
    await holdSend.moveTo(t.getCenter(find.text("Delivery")));
    await holdSend.up();
    await t.pumpAndSettle();
    await pick(t, "Queue");
    check(session.sent.last)
        .equals((_room, "dev.petalnet.loom.delivery", '"queue"'));
    await t.tap(find.byTooltip("Stop run"));
    await t.tap(find.byTooltip("Stop run"));
    await t.pumpAndSettle();
    check(session.answers.single).equals((_room, "in-0", "🛑"));
  });

  testWidgets("a choice reacts once with the exact key on its own prompt", (
    t,
  ) async {
    final session = _Prompts();
    await open(t, session);
    await window(t, "Agents");
    await pick(t, "Marquee");
    const status =
        r'{"v":1,"run":"$request","state":"waiting","choices":[{"key":"✅","label":"Hold seats"},{"key":"❌","label":"Skip"}]}';
    final at = DateTime.utc(2026, 12, 31);
    session.receive(
      _room,
      "Hold these seats?",
      at,
      sender: _agent,
      agentJson: status,
    );
    await t.pumpAndSettle();
    check(find.text("Hold seats")).findsOne();
    check(find.text(_agent)).findsAtLeast(1);
    check(session.answers).isEmpty();
    await t.tap(find.text("Hold seats"));
    await t.tap(find.text("Hold seats"));
    await t.pumpAndSettle();
    check(session.answers.single).equals((_room, "in-0", "✅"));
    check(find.text("You chose Hold seats")).findsOne();
    check(find.text("Skip")).findsNothing();
    await ProviderScope.containerOf(
      t.element(find.byType(LoomApp)),
      listen: false,
    ).read(addressBookProvider(session)).setAgentAccount(_agent, on: false);
    await t.pumpAndSettle();
    check(find.text("You chose Hold seats")).findsNothing();
  });

  testWidgets("nothing of agents shows until one is marked", (t) async {
    await open(t, plain());
    check(find.byTooltip("Channels")).findsOne();
    check(find.byTooltip("Agents")).findsNothing();
    check(badge()).findsNothing();
    await hold(t, find.text(name));
    check(find.text("Mark as agent")).findsOne();
    check(find.text("Move to Agents")).findsNothing();
  });

  testWidgets("the agent picker resolves a group member without a contact", (
    t,
  ) async {
    final session = _GroupAgent();
    await open(t, session);
    await ProviderScope.containerOf(t.element(find.byType(LoomApp)))
        .read(addressBookProvider(session))
        .setAgentAccount(_GroupAgent.id, on: true);
    final AddressBook book = ProviderScope.containerOf(
      t.element(find.byType(LoomApp)),
    ).read(addressBookProvider(session));
    await book.moveAgent(
      book.cards.singleWhere((p) => p.name == "Weekend walks"),
      agents: true,
    );
    await t.pumpAndSettle();
    await window(t, "Agents");
    await window(t, "Choose agent");
    check(find.text("Garden helper")).findsOne();
    await pick(t, "Garden helper");
    check(find.text("Garden helper")).findsOne();
  });

  testWidgets("a marked contact gets exactly one badge in Agents", (t) async {
    await open(t, plain());
    await hold(t, find.text(name));
    await pick(t, "Mark as agent");
    check(find.text(name), because: "it left Chats").findsNothing();
    await window(t, "Agents");
    check(find.text(name)).findsOne();
    check(badge()).findsOne();

    final Finder face = find.ancestor(
      of: badge(),
      matching: find.byType(Avatar),
    );
    final Finder marks = find.descendant(
      of: face,
      matching: find.byType(MarkWrap),
    );
    check(marks).findsExactly(2);
    final Rect agent = t.getRect(badge());
    final Rect network = t.getRect(
      find.descendant(of: face, matching: find.byType(Mark)),
    );
    check(agent.center.dy).equals(network.center.dy);
    check(agent.center.dx).isLessThan(network.center.dx);
    check(agent.width).equals(network.width);

    // Unmarking the last agent takes the tab away, and Chats is back.
    await hold(t, find.text(name));
    await pick(t, "Unmark as agent");
    check(find.byTooltip("Agents")).findsNothing();
    check(find.text(name)).findsOne();
    check(badge()).findsNothing();
    check(find.byType(Avatar)).findsAtLeast(1);
  });

  testWidgets("an agent's chat moves to Chats and back", (t) async {
    await open(t, plain());
    await hold(t, find.text(name));
    await pick(t, "Mark as agent");
    await window(t, "Agents");
    await hold(t, find.text(name));
    await pick(t, "Move to Chats");
    check(find.text(name), because: "it left Agents").findsNothing();
    await window(t, "Chats");
    check(find.text(name)).findsOne();
    check(badge(), because: "still an agent").findsOne();
    await hold(t, find.text(name));
    await pick(t, "Move to Agents");
    check(find.text(name)).findsNothing();
  });

  testWidgets("someone unmarked is offered the mark, not also the move", (
    t,
  ) async {
    await open(t, plain());
    await hold(t, find.text(name));
    await pick(t, "Mark as agent");
    check(find.byTooltip("Agents")).findsOne();
    await window(t, "Chats");
    await hold(t, find.text("Nora James"));
    check(find.text("Mark as agent")).findsOne();
    check(find.text("Move to Agents")).findsNothing();
  });

  testWidgets("pinned to Chats, an agent is on its board and not in its "
      "list", (t) async {
    await open(t, plain());
    await hold(t, find.text(name));
    await pick(t, "Mark as agent");
    await window(t, "Agents");
    await hold(t, find.text(name), more: false);
    await pick(t, "Pin to Chats");
    check(find.text(name), because: "still listed under Agents").findsOne();
    await window(t, "Chats");
    // It joins the end of the board, past the preview's pins. The board shows
    // a person's first name; the list the whole one.
    await pick(t, "Expand (+1)");
    check(find.text("Remy")).findsOne();
    check(find.text(name)).findsNothing();
    await hold(t, find.text("Remy"), more: false);
    check(find.text("Unpin from Chats")).findsOne();
  });

  testWidgets("an archived agent chat waits at the foot of Agents", (t) async {
    await open(t, plain());
    await hold(t, find.text(name));
    await pick(t, "Mark as agent");
    await window(t, "Agents");
    await hold(t, find.text(name), more: false);
    await pick(t, "Archive");
    check(find.text(name).hitTestable()).findsNothing();
    await pick(t, "Archived");
    check(find.text(name).hitTestable()).findsOne();
  });

  testWidgets("a rule made in Settings brings the tab", (t) async {
    const room = "!remy-chat:example.org";
    final session = MockLoom(
      dmUsers: const {room: "@remy-agent:agents.example.org"},
    );
    check(
      session.book.contacts
          .expand((p) => p.routes)
          .map((r) => r.roomId)
          .toList(),
    ).contains(room);
    await open(t, session);
    check(find.byTooltip("Agents")).findsNothing();
    await t.tap(find.byTooltip("Account and Settings"));
    await t.pumpAndSettle();
    await t.tap(find.text("Chats").last);
    await t.pumpAndSettle();
    await pick(t, "Agents");
    await t.enterText(find.byType(TextField).last, "@*-agent");
    await t.tap(find.byTooltip("Add rule"));
    await t.pumpAndSettle();
    check(find.textContaining("Use @name:server")).findsOne();
    await t.enterText(
      find.byType(TextField).last,
      "@*-agent:agents.example.org",
    );
    await t.tap(find.byTooltip("Add rule"));
    await t.pumpAndSettle();
    check(find.text("@*-agent:agents.example.org")).findsOne();
    check(session.watchedAgents.rules)
        .deepEquals(["@*-agent:agents.example.org"]);
  });

  testWidgets("only the Agents dot says an agent's chat is unread", (t) async {
    final session = MockLoom(agents: true);
    // Read everything but Marquee, an agent with one unread message.
    for (final Contact p in session.book.contacts) {
      if (p.name == "Marquee") continue;
      for (final Endpoint e in p.routes) {
        await session.markRead(roomId: e.roomId);
      }
    }
    await open(t, session);

    Finder dot(String tab) => find.descendant(
      of: find.descendant(
        of: find.byTooltip(tab),
        matching: find.byType(Stack),
      ),
      matching: find.byType(UnreadDot),
    );
    double lit(String tab) => t
        .widget<AnimatedOpacity>(
          find
              .ancestor(of: dot(tab), matching: find.byType(AnimatedOpacity))
              .first,
        )
        .opacity;
    check(lit("Agents")).equals(1);
    check(lit("Channels")).equals(0);
  });

  testWidgets("joining is switched on only after saying whom it lets in", (
    t,
  ) async {
    const rule = "@*:example.org";
    final session = MockLoom(
      invites: const [
        (
          roomId: "!allotment:example.org",
          name: "Allotment rota",
          inviter: "@juno:example.org",
          space: false,
        ),
      ],
    );
    await open(t, session);
    await t.tap(find.byTooltip("Account and Settings"));
    await t.pumpAndSettle();
    await t.tap(find.text("Chats").last);
    await t.pumpAndSettle();
    await pick(t, "Agents");
    await t.enterText(find.byType(TextField).last, rule);
    await t.tap(find.byTooltip("Add rule"));
    await t.pumpAndSettle();
    check(find.textContaining("any account on example.org")).findsOne();
    check(session.autoJoined).isEmpty();

    await pick(t, "Join their invites");
    check(find.textContaining("1 invite waiting now")).findsOne();
    check(find.textContaining("everyone with an account")).findsOne();
    await pick(t, "Cancel");
    check(session.autoJoined).isEmpty();

    await pick(t, "Join their invites");
    await pick(t, "Join");
    check([for (final j in session.autoJoined) j.inviter])
        .deepEquals(["@juno:example.org"]);
  });

  testWidgets("an agent's read chat is archived after 72 quiet hours", (
    t,
  ) async {
    final session = MockLoom();
    await open(t, session);
    await hold(t, find.text(name));
    await pick(t, "Mark as agent");
    await window(t, "Agents");
    check(find.text(name).hitTestable()).findsOne();
    await t.pump(const Duration(days: 4));
    await t.pumpAndSettle();
    check(find.text(name).hitTestable()).findsNothing();
    await pick(t, "Archived");
    check(find.text(name).hitTestable()).findsOne();
    // Unarchived, it stays for another 72 hours.
    await hold(t, find.text(name), more: false);
    await pick(t, "Unarchive");
    check(find.text("Archived")).findsNothing();
    check(find.text(name).hitTestable()).findsOne();
  });

  /// Remy's chat, after four quiet days with the Agents tab open.
  Future<void> quiet(WidgetTester t) async {
    await window(t, "Agents");
    check(find.text(name).hitTestable()).findsOne();
    await t.pump(const Duration(days: 4));
    await t.pumpAndSettle();
  }

  testWidgets("a chat with a person beside the agent is never archived", (
    t,
  ) async {
    const agent = "@ada-agent:agents.example.org";
    final MockLoom probe = plain();
    final List<String> rooms = [
      for (final Contact p in probe.book.contacts)
        if (p.name == name)
          for (final Endpoint e in p.routes) e.roomId,
    ];
    final session = MockLoom(
      roomMembers: {
        for (final room in rooms) room: const [agent],
      },
      // This account, the agent and someone else.
      memberCounts: {for (final room in rooms) room: 3},
    );
    await open(t, session);
    await ProviderScope.containerOf(t.element(find.byType(LoomApp)))
        .read(addressBookProvider(session))
        .addAgentRule("@*-agent:agents.example.org");
    await t.pumpAndSettle();
    await quiet(t);
    check(find.text(name).hitTestable()).findsOne();
    check(find.text("Archived")).findsNothing();
  });

  testWidgets("a person's chat moved to Agents is never archived", (t) async {
    final session = MockLoom(agents: true);
    await open(t, session);
    final AddressBook book = ProviderScope.containerOf(
      t.element(find.byType(LoomApp)),
    ).read(addressBookProvider(session));
    await book.moveAgent(
      book.cards.singleWhere((p) => p.name == name),
      agents: true,
    );
    await t.pumpAndSettle();
    await quiet(t);
    check(find.text(name).hitTestable()).findsOne();
  });
}

const _room = "!marquee-discord:example.org";
const _agent = "@marquee:example.org";

class _Prompts extends MockLoom implements AgentMessages, PieceStorage {
  new() : super(agents: true, dmUsers: const {_room: _agent});
  final local = <String, String>{};
  @override
  Future<String?> pieceState(String fingerprint, {String? update}) async {
    if (update != null) local[fingerprint] = update;
    return local[fingerprint];
  }

  String? target;
  final sent = <(String, String, String)>[];
  @override
  Future<void> sendAgentMessage({
    required String roomId,
    required String body,
    required String field,
    required String data,
    String? replyTo,
  }) async {
    target = replyTo;
    sent.add((roomId, field, data));
  }

  final answers = <(String, String, String)>[];

  @override
  Future<void> react({
    required String roomId,
    required String itemId,
    required String key,
  }) {
    answers.add((roomId, itemId, key));
    return super.react(roomId: roomId, itemId: itemId, key: key);
  }
}

class _GroupAgent extends MockLoom {
  new()
    : super(
        roomMembers: const {
          "!weekenders-matrix:example.org": [id],
        },
        memberCounts: const {"!weekenders-matrix:example.org": 3},
      );
  static const id = "@garden-agent:example.org";
  @override
  Future<List<Typer>> roomPeople({required String roomId}) async => const [
    Typer(userId: id, name: "Garden helper"),
  ];
}

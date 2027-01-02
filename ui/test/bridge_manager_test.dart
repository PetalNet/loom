import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/avatar.dart";
import "package:loom_ui_shell/src/components/knot_loader.dart";
import "package:loom_ui_shell/src/features/composer/application/send.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/data/live_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/features/settings/domain/bridge_commands.dart";
import "package:loom_ui_shell/src/features/settings/presentation/bridge_manager.dart";
import "package:loom_ui_shell/src/features/settings/presentation/settings_page.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

const _bot = "!bot-signal:example.org";
const _botId = "@signalbot:example.org";

/// What a bridgev2 bot answers `help` with.
const _help = """
This is your management room: prefix (`!signal`) is not required.
Parameters in [square brackets] are optional, while parameters in <angle brackets> are required.

#### General
**help** - Show this help message.
**cancel** - Cancel an ongoing action.
**version** - Get the bridge version.
#### Authentication
**login** [_flow ID_] - Log into the bridge
**logout** <_login ID_> - Log out of the bridge
**list-logins** - List your logins
**set-preferred-login** <_login ID_> - Set the preferred login for this chat
#### Chats
**start-chat** [_login ID_] <_identifier_> - Start a chat with someone
**delete-contact** <_identifier_> - Forget a contact
**sudo** <_user ID_> <_command_> - Run a command as someone else
**sync-chat** - Sync the current portal room
**delete-all-portals** - Delete all portals the bridge knows about
**debug-account-data** - Dump account data""";

/// What it answers `list-logins` with.
const _logins = """
* `15550100` (Mina Okafor) - `CONNECTED`
* `15550101` (Work phone) - `BAD_CREDENTIALS`""";

RoomSummary _room(
  String id,
  String name, {
  String? host = "self",
  String? member = _botId,
  bool flagged = true,
  bool encrypted = true,
  String network = "signal",
}) => RoomSummary(
  id: id,
  name: name,
  unread: BigInt.zero,
  faces: const [],
  reactions: true,
  previewSettled: true,
  lastRead: true,
  encrypted: encrypted,
  network: network,
  bridgeHost: host,
  loneMember: member,
  dmIdentifiers: const [],
  isDirect: true,
  markedUnread: false,
  invite: false,
  isSpace: false,
  isChannel: false,
  isBridgeBot: flagged,
  favourite: false,
  lowPriority: false,
  muted: false,
  archived: false,
);

TimelineEntry _said(
  String id,
  String body, {
  bool own = false,
  String sender = _botId,
}) => TimelineEntry(
  id: id,
  sender: own ? "@me:example.org" : sender,
  body: body,
  ts: BigInt.from(1),
  isOwn: own,
  kind: "text",
  edited: false,
  reactions: const {},
  myReactions: const [],
  reactionStates: const {},
  reactionBridge: const {},
  tapbacks: const {},
  readBy: const [],
  readReceipts: const [],
);

/// An account whose chats have yet to arrive.
class _Arriving extends MockLoom {
  final status = StreamController<String>();
  @override
  Stream<List<RoomSummary>> rooms() => Stream.multi((_) {});
  @override
  Stream<String> startSync() => status.stream;
}

/// Says who may join a room, and no more.
class _Rules implements RoomModerator {
  const new(this.joinRule);
  final String joinRule;

  @override
  Future<RoomPowers> roomPowers({required String roomId}) async => RoomPowers(
    native: true,
    joinRule: joinRule,
    joinRuleChoices: const [],
    restrictedSpaces: const [],
    historyVisibility: "shared",
    canSetHistory: false,
    canSetAlias: false,
    canEdit: true,
    canDeleteOwn: true,
    canDeleteOthers: false,
    canUnban: false,
  );

  @override
  Object? noSuchMethod(Invocation _) => throw UnimplementedError();
}

/// The fixture account with one bridge bot's chat added.
class _Bridged extends MockLoom {
  new({
    this.said = const [],
    this.host = "self",
    this.flagged = true,
    this.encrypted = true,
    this.network = "signal",
    this.own = const [],
    this.result = BotCommand.sent,
    this.entries = const [],
    this.twin = false,
    this.joinRule = "invite",
  });

  int checks = 0;

  @override
  Future<List<BridgeDown>> bridgesDown() {
    checks++;
    return super.bridgesDown();
  }

  /// Who may join the chat.
  String joinRule;

  /// Whether there is a second, unencrypted chat with the bot.
  final bool twin;

  /// What the bot has already answered.
  final List<String> said;

  /// Who the core says runs the bridge: null for a member that only calls
  /// itself a bridge bot.
  final String? host;

  /// Who the synced state says is the only other member.
  String? member = _botId;
  final bool flagged;
  final bool encrypted;
  final String network;

  /// Whether the chat exists yet.
  bool started = true;

  /// The bots this account's own bridge state names.
  final List<OwnBridgeBot> own;

  /// What the core says when a command is sent.
  final BotCommand result;
  final List<TimelineEntry> entries;
  final sent = <String>[];

  /// Who each command was for, and whether the chat was shown as encrypted.
  final sentTo = <(String, bool)>[];

  /// The bots a chat was asked for.
  final asked = <String>[];

  /// Whether the server says the bot is alone in the chat.
  bool alone = true;

  /// Holds up every command until it completes.
  Completer<void>? holdUp;
  final _again = StreamController<void>.broadcast();

  void changed() => _again.add(null);

  final _events = StreamController<void>.broadcast();
  final _later = <TimelineEntry>[];

  /// Adds [entry] to the bot's chat.
  void arrives(TimelineEntry entry) {
    _later.add(entry);
    _events.add(null);
  }

  @override
  RoomModerator? get moderator => _Rules(joinRule);

  @override
  Stream<List<RoomSummary>> rooms() => Stream.multi((sink) {
    List<RoomSummary> all = const [];
    void emit() => sink.add([
      ...all,
      if (twin) _room("!twin:example.org", "Signal again", encrypted: false),
      if (started)
        _room(
          _bot,
          "Signal bridge bot",
          host: host,
          member: member,
          flagged: flagged,
          encrypted: encrypted,
          network: network,
        ),
    ]);
    final StreamSubscription<List<RoomSummary>> mock = super.rooms().listen((
      rooms,
    ) {
      all = rooms;
      emit();
    });
    final StreamSubscription<void> again = _again.stream.listen((_) => emit());
    sink.onCancel = () async {
      await mock.cancel();
      await again.cancel();
    };
  });

  @override
  Future<List<OwnBridgeBot>> ownBridgeBots() async => own;

  @override
  Future<bool> onlyBotIn({
    required String roomId,
    required String userId,
  }) async => alone;

  @override
  Future<String> botChat({required String userId}) async {
    asked.add(userId);
    started = true;
    changed();
    return _bot;
  }

  @override
  Future<BotCommand> sendBotCommand({
    required String roomId,
    required String userId,
    required String command,
    required bool encrypted,
  }) async {
    sentTo.add((userId, encrypted));
    await holdUp?.future;
    if (result == BotCommand.sent) {
      await sendText(roomId: roomId, body: command);
    }
    return result;
  }

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) =>
      roomId != _bot
      ? super.timeline(roomId: roomId)
      : Stream.multi((sink) {
          void emit() => sink.add([
            for (final (i, body) in said.indexed) _said("said$i", body),
            ...entries,
            ..._later,
          ]);
          emit();
          final StreamSubscription<void> again = _events.stream.listen(
            (_) => emit(),
          );
          sink.onCancel = again.cancel;
        });

  @override
  Future<void> sendText({required String roomId, required String body}) async =>
      roomId == _bot
      ? sent.add(body)
      : await super.sendText(roomId: roomId, body: body);
}

/// A window tall enough for a whole page.
void _tall(WidgetTester t) {
  t.view.physicalSize = const Size(420, 3200);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Finder _marks() => find.byWidgetPredicate(
  (w) =>
      w is Image &&
      w.image is AssetImage &&
      (w.image as AssetImage).assetName == mautrixMark,
);

Finder _inForm(String text) => find.descendant(
  of: find.byType(Dialog),
  matching: find.textContaining(text),
);

Future<void> _bridges(WidgetTester t, _Bridged session) async {
  await _settings(t, session);
  await t.enterText(find.byType(TextField).first, "Bridge bots");
  await t.pumpAndSettle();
  await t.tap(find.widgetWithText(ListTile, "Bridge bots"));
  await t.pumpAndSettle();
}

Future<void> _page(
  WidgetTester t,
  _Bridged session, {
  String name = "Signal bridge",
}) async {
  await _bridges(t, session);
  await t.tap(find.text(name));
  await t.pumpAndSettle();
}

BridgeMessage _theirs(String body) => (own: false, body: body);
BridgeMessage _me(String body) => (own: true, body: body);

Future<void> _settings(WidgetTester t, _Bridged session) async {
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel("com.llfbandit.record/messages"),
    (_) async => null,
  );
  await t.pumpWidget(
    ProviderScope(
      overrides: previewOverrides(session),
      child: const MaterialApp(home: SettingsPage()),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    "bridge details stop checking while hidden and refresh on return",
    (t) async {
      final session = _Bridged();
      await t.pumpWidget(
        ProviderScope(
          overrides: previewOverrides(session),
          child: const MaterialApp(home: BridgeDownPage()),
        ),
      );
      await t.pumpAndSettle();
      void change(AppLifecycleState state) =>
          t.binding.handleAppLifecycleStateChanged(state);
      change(AppLifecycleState.inactive);
      change(AppLifecycleState.hidden);
      change(AppLifecycleState.paused);
      final int before = session.checks;
      await t.pump(BridgeDownPage.every * 3);
      final int after = session.checks;
      change(AppLifecycleState.hidden);
      change(AppLifecycleState.inactive);
      change(AppLifecycleState.resumed);
      await t.pump();
      check(before).isGreaterThan(0);
      check(after).equals(before);
      check(session.checks).isGreaterThan(after);
    },
  );

  testWidgets("a bridge that is down is signed in to from its own page", (
    t,
  ) async {
    final session = _Bridged()
      ..downBridges = const [
        BridgeDown(
          network: "signal",
          bot: _botId,
          signedOut: true,
          message: "Unlinked from the phone",
        ),
      ];
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: const MaterialApp(home: BridgeDownPage()),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text("Signal is signed out"), findsOneWidget);
    expect(find.text("Unlinked from the phone"), findsOneWidget);
    // Back while the page is open: it says so by itself.
    session.downBridges = const [];
    await t.pump(BridgeDownPage.every);
    await t.pumpAndSettle();
    expect(find.text("Signal is connected again."), findsOneWidget);
    session.downBridges = const [
      BridgeDown(network: "signal", bot: _botId, signedOut: true),
    ];
    await t.pump(BridgeDownPage.every);
    await t.pumpAndSettle();
    await t.tap(find.text("Sign in again"));
    await t.pumpAndSettle();
    expect(session.sent, ["login"]);
    expect(find.byType(Conversation), findsOneWidget);
  });

  test("a bot's help reply becomes the buttons that need nothing typed", () {
    final (
      :List<BridgeAction> actions,
      :List<String> bridged,
      :List<String> typed,
      logins: _,
      more: _,
    ) = helpMenu(
      _help,
    )!;
    check(actions.map((a) => a.command)).deepEquals([
      "help",
      "cancel",
      "version",
      "login",
      "list-logins",
      "start-chat",
      "delete-contact",
      "delete-all-portals",
    ]);
    final Map<String, BridgeAction> by = {
      for (final a in actions) a.command: a,
    };
    // Loom's wording where it has some, else the bot's own.
    check(by["login"]!.title).equals("Log in");
    check(by["start-chat"]!.title).equals("Start a chat with someone");
    check(by["delete-all-portals"]!.confirm).isTrue();
    check(by["login"]!.confirm).isFalse();
    // Logging out needs a login, and the bot has not listed any: its list
    // is the way there, and says so.
    check(by["list-logins"]!.note).isNotNull().contains("Log out");
    // These act on the chat they are sent in, which is never the bot's own.
    check(bridged).deepEquals(["set-preferred-login <login ID>", "sync-chat"]);
    // The rest is named, for the chat: a command that carries another could
    // hide what it does.
    check(typed).deepEquals(["sudo <user ID> <command>", "debug-account-data"]);
  });

  test("what is typed after a command is read from the help line", () {
    final BridgeAction start = helpMenu(_help)!.actions
        .firstWhere((a) => a.command == "start-chat");
    check(start.parameters).deepEquals([
      (name: "login ID", required: false, login: true),
      (name: "identifier", required: true, login: false),
    ]);
    // An underscore inside a name stays; anything unclear is not guessed at.
    check(parametersIn("<_user_id_>"))
        .isNotNull()
        .single
        .has((p) => p.name, "name")
        .equals("user_id");
    check(parametersIn("")).isNotNull().isEmpty();
    check(parametersIn("<a> or <b>")).isNull();
    check(parametersIn("<a> [<b>]")).isNull();
    check(parametersIn("--flag <a>")).isNull();
    check(parametersIn("<a> <b> <c> <d> <e>")).isNull();
  });

  test("a command is put together from what was typed, and nothing else", () {
    final BridgeAction start = helpMenu(_help)!.actions
        .firstWhere((a) => a.command == "start-chat");
    check(commandLine(start, ["", " tomas.01 "]).message)
        .equals("start-chat tomas.01");
    check(commandLine(start, ["15550100", "tomas.01"]).message)
        .equals("start-chat 15550100 tomas.01");
    check(commandLine(start, ["", "+1 555 0100"]).message)
        .equals("start-chat +1 555 0100");
    check(commandLine(start, ["15550100", " "]).problem)
        .equals(BridgeInputProblem.missing);
    // The second word would be taken for the next field.
    check(commandLine(start, ["1555 0100", "tomas"]).problem)
        .equals(BridgeInputProblem.spaces);
    // No second line, however it is written, and nothing that hides.
    for (final gap in ["\n", "\r", "\u0085", "\u2028", "\u2029", "\u202e"]) {
      check(commandLine(start, ["", "tomas${gap}logout 1"])).which(
        (c) => c
          ..has((l) => l.message, "message").isNull()
          ..has((l) => l.problem, "problem").equals(BridgeInputProblem.unseen),
      );
    }
    final BridgeAction two = helpMenu(
      "$_help\n**find** [_name_] [_city_] <_id_> - Find",
    )!.actions.firstWhere((a) => a.command == "find");
    check(commandLine(two, ["", "Oslo", "1"]).problem)
        .equals(BridgeInputProblem.order);
  });

  test("a bot's words can't hide what a button sends", () {
    // A login's ID that would show as something else gets no button.
    check(loginsIn("* `1\u202e2` (Mina) - `CONNECTED`")).isNull();
    check(loginsIn("* `12` (Mi\u202ena\u200b) - `CONNECTED`"))
        .isNotNull()
        .single
        .equals((id: "12", name: "Mina"));
    final BridgeAction odd = helpMenu(
      "$_help\n**nuke** - Log\u202e in\u200b ${"very " * 40}",
    )!.actions.firstWhere((a) => a.command == "nuke");
    check(odd.title.runes.length).isLessOrEqual(80);
    check(odd.title).startsWith("Log in very");
  });

  test("a bot can't freeze its page with long lines", () {
    final clock = Stopwatch()..start();
    // One such line used to take seconds; the bound is far above what any of
    // this takes, on a slow machine too.
    const bound = Duration(seconds: 2);
    final String gap = " " * 2000;
    check(helpMenu("$_help\n**find**$gap")!.actions).isNotEmpty();
    check(clock.elapsed).isLessThan(bound);

    final String wide = " " * 230;
    final String full = [
      for (final line in [
        "**find**$wide-$wide",
        "**find** <${"_" * 440}",
        "**find** ${" -" * 230}",
        "* `1` ${"(a) " * 110}",
        "* `1` (a)$wide-$wide",
        "$wide$wide",
      ])
        for (var i = 0; i < 130; i++) line,
    ].join("\n");
    clock.reset();
    helpMenu("$_help\n$full");
    loginsIn(full);
    bridgeMenu([_theirs(_help), _theirs(full), _me(gap * 30)]);
    check(clock.elapsed).isLessThan(bound);
  });

  test("a long line is passed over, and there are only so many rows", () {
    final String many = [
      for (var i = 0; i < 5000; i++) "**find$i** - Find",
      for (var i = 0; i < 5000; i++) "**debug-$i** - Dump",
    ].join("\n");
    final BridgeMenu menu = helpMenu("$_help\n$many")!;
    check(menu.actions.length + menu.typed.length + menu.bridged.length)
        .isLessOrEqual(100);
    check(menu.actions.map((a) => a.command)).contains("start-chat");
    final List<BridgeLogin> logins = loginsIn(
      [for (var i = 0; i < 5000; i++) "* `$i` (Mina) - `CONNECTED`"].join("\n"),
    )!;
    final BridgeMenu full = helpMenu("$_help\n$many", logins)!;
    check(full.logins).isNotNull().length.equals(20);
    check(full.actions.length).isLessOrEqual(120);

    final String long = "x" * 500;
    check(helpMenu("$_help\n**find** - $long")!.actions.map((a) => a.command))
        .not((c) => c.contains("find"));
    check(loginsIn("* `1` ($long) - `CONNECTED`")).isNull();
  });

  test("what was left out of the list is told", () {
    String finds(int count) =>
        [for (var i = 0; i < count; i++) "**find$i** - Find"].join("\n");
    final int own = _help.split("\n").where((l) => l.startsWith("**")).length;
    check(helpMenu(_help)!.more).isFalse();
    check(helpMenu("$_help\n${finds(80 - own)}")!.more).isFalse();
    check(helpMenu("$_help\n${finds(81 - own)}")!.more).isTrue();
    // A long command is one more; a long remark is not.
    final String long = "x" * 500;
    check(helpMenu("$_help\n**find** - $long")!.more).isTrue();
    check(helpMenu("$_help\n* **find** - $long")!.more).isTrue();
    check(helpMenu("$_help\n$long")!.more).isFalse();
    List<BridgeLogin> logins(int count) => [
      for (var i = 0; i < count; i++) (id: "$i", name: "Mina"),
    ];
    check(helpMenu(_help, logins(20))!.more).isFalse();
    check(helpMenu(_help, logins(21))!.more).isTrue();
  });

  testWidgets("a row leads to the commands that were left out", (t) async {
    _tall(t);
    final long = "**find** - ${"x" * 500}";
    await _page(t, _Bridged(said: [_help]));
    check(find.text("More commands in the chat").evaluate()).isEmpty();
    await t.pumpWidget(const SizedBox());
    await _page(t, _Bridged(said: ["$_help\n$long"]));
    await t.tap(find.text("More commands in the chat"));
    await t.pumpAndSettle();
    check(find.byType(Conversation).evaluate()).length.equals(1);
  });

  testWidgets("a chat people can join without an invite says so", (t) async {
    _tall(t);
    for (final (rule, open) in [
      ("public", true),
      ("restricted", true),
      ("test.new", true),
      ("invite", false),
      ("knock", false),
    ]) {
      await _page(t, _Bridged(joinRule: rule));
      check(
        because: rule,
        find
            .textContaining("People can join this chat without an invite")
            .evaluate(),
      ).length.equals(open ? 1 : 0);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets("a chat opened to others while its page is open says so", (
    t,
  ) async {
    _tall(t);
    final session = _Bridged();
    await _page(t, session);
    final Finder warning = find.textContaining("without an invite");
    check(warning.evaluate()).isEmpty();
    session
      ..joinRule = "public"
      ..arrives(_said("rule", "Anyone can join now"));
    await t.pumpAndSettle();
    check(warning.evaluate()).length.equals(1);
  });

  test("only commands known to be harmless go out on one tap", () {
    BridgeAction action(String command) =>
        helpMenu("$_help\n**$command** - Do it")!.actions
            .firstWhere((a) => a.command == command);
    for (final command in [
      "disconnect",
      "revoke",
      "deactivate",
      "unlink",
      "logout-all",
      "relay",
      "loginx",
      "delete-everything",
    ]) {
      check(because: command, action(command).confirm).isTrue();
    }
    for (final command in ["login", "list-logins", "ping", "version", "help"]) {
      check(because: command, action(command).confirm).isFalse();
    }
  });

  test("a command that takes a login is a button for each login", () {
    final BridgeMenu menu = helpMenu(_help, loginsIn(_logins))!;
    final Map<String, BridgeAction> by = {
      for (final a in menu.actions) a.command: a,
    };
    check(by["logout 15550100"]!.title).equals("Log out of Mina Okafor");
    check(by["logout 15550101"]!.title).equals("Log out of Work phone");
    check(by["logout 15550100"]!.confirm).isTrue();
    check(by["list-logins"]!.note).isNull();
    // Where the bot lists it, between login and list-logins.
    check(menu.actions.map((a) => a.command).toList().sublist(3, 6))
        .deepEquals(["login", "logout 15550100", "logout 15550101"]);
    check(menu.logins).isNotNull().length.equals(2);
    // Logged out everywhere: nothing to log out of, so no button.
    check(helpMenu(_help, const [])!.actions.map((a) => a.command))
        .not((c) => c.any((c) => c.startsWith("logout")));
  });

  test("a bot's logins are read from its list, and from a usage reply", () {
    check(loginsIn(_logins)).isNotNull().deepEquals([
      (id: "15550100", name: "Mina Okafor"),
      (id: "15550101", name: "Work phone"),
    ]);
    check(loginsIn("Usage: `logout <login ID>`\n\nYour logins:\n\n$_logins"))
        .isNotNull()
        .length
        .equals(2);
    check(loginsIn("You're not logged in")).isNotNull().isEmpty();
    check(loginsIn("* a list in `code` (of sorts) - not this")).isNull();
    check(loginsIn(_help)).isNull();
  });

  test("an ordinary message is not a help reply", () {
    check(helpMenu("Scan the code below")).isNull();
    check(helpMenu("**Note** - this is fine")).isNull();
    check(helpMenu("**help** - only this")).isNull();
  });

  test("before any help reply, the commands every bridge has", () {
    // Not logout: a current bridge only answers it with how to use it.
    final BridgeMenu menu = bridgeMenu([_theirs("Hello, I'm a bridge bot.")]);
    check(menu.actions.map((a) => a.command))
        .deepEquals(["login", "cancel", "version", "help"]);
    check(menu.typed).isEmpty();
    // The newest help reply decides, whatever came after it.
    check(
      bridgeMenu([_theirs(_help), _theirs("Logged in")]).actions
          .map((a) => a.command),
    ).contains("list-logins");
  });

  test("the list of logins follows what was sent since", () {
    Iterable<String> offered(List<BridgeMessage> more) =>
        bridgeMenu([_theirs(_help), _theirs(_logins), ...more]).actions
            .map((a) => a.command)
            .where((c) => c.startsWith("logout"));
    check(offered([])).deepEquals(["logout 15550100", "logout 15550101"]);
    // What this account typed is not the bot's word on anything.
    check(offered([_me(_logins.split("\n").first)])).length.equals(2);
    // A login asked to log out is not offered again.
    check(offered([_me("logout 15550100")])).deepEquals(["logout 15550101"]);
    // A new login is not in the old list: the bot is asked again.
    check(offered([_me("login")])).isEmpty();
    check(offered([_me("login"), _theirs(_logins)])).length.equals(2);
  });

  testWidgets("Settings > Bridges lists the bot under the mautrix mark", (
    t,
  ) async {
    await _settings(t, _Bridged());
    await t.enterText(find.byType(TextField).first, "Bridge bots");
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ListTile, "Bridge bots"));
    await t.pumpAndSettle();
    // Named for the network and who runs it is not needed with one bridge.
    check(find.text("Signal bridge").evaluate()).length.equals(1);
    check(find.textContaining("Signal bridge bot").evaluate()).isNotEmpty();
    final Image photo = t.widget<Image>(
      find.descendant(of: find.byType(Avatar), matching: find.byType(Image)),
    );
    check(photo.image)
        .isA<AssetImage>()
        .has((a) => a.assetName, "assetName")
        .equals(mautrixMark);
  });

  testWidgets("without the chats it does not say there are no bridges", (
    t,
  ) async {
    final session = _Arriving();
    addTearDown(session.status.close);
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: const MaterialApp(home: BridgeManager()),
      ),
    );
    await t.pump(const Duration(seconds: 1));
    check(find.textContaining("No bridge bots yet").evaluate()).isEmpty();
    check(find.byType(KnotLoader).evaluate()).length.equals(1);

    session.status.add("error:offline");
    await t.pump();
    await t.pump();
    check(find.textContaining("No bridge bots yet").evaluate()).isEmpty();
    check(find.text("Can't load your chats").evaluate()).length.equals(1);
  });

  testWidgets(
    "a bridge chat without a verified peer remains reachable without commands",
    (t) async {
      final session = _Bridged()..member = null;
      await _bridges(t, session);
      check(find.text("Other bridge chats").evaluate()).length.equals(1);
      check(find.textContaining(_bot).evaluate()).isNotEmpty();
      check(find.textContaining("No bridge bots yet").evaluate()).isEmpty();
      check(find.text("Signal bridge bot").evaluate()).length.equals(1);
      check(find.text("mautrix bot manager").evaluate()).isEmpty();
      check(session.asked).isEmpty();
      check(session.sent).isEmpty();
    },
  );

  // Anyone can write "I am a bridge bot" into their own membership event.
  testWidgets("a member that only calls itself a bridge bot is not managed", (
    t,
  ) async {
    await _bridges(t, _Bridged(host: null));
    check(find.text("Signal bridge").evaluate()).isEmpty();
    check(
      find.textContaining("Commands need a verified private chat").evaluate(),
    ).isNotEmpty();
    // It says how to add one, and there is a way to.
    check(find.textContaining("add its bot here").evaluate()).isNotEmpty();
    check(find.text("Add a bridge bot").evaluate()).length.equals(1);
    check(_marks().evaluate()).isEmpty();
  });

  testWidgets("a self-declared bot's chat does not wear the mautrix mark", (
    t,
  ) async {
    final session = _Bridged(host: null);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    Contact chat(String id) => Contact(
      id: id,
      name: "Signal bridge",
      routes: [Endpoint(roomId: id, network: Network.signal, handle: "")],
      kind: Kind.chats,
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(home: Avatar(chat(_bot))),
      ),
    );
    await t.pumpAndSettle();
    check(find.byType(Image).evaluate()).isEmpty();
  });

  testWidgets("a button sends its command and opens the one chat view", (
    t,
  ) async {
    final session = _Bridged();
    await _page(t, session);
    check(find.text("Open bot chat").evaluate()).length.equals(1);
    // The bot has not said what it can do: nothing it might lack is shown,
    // and nothing that would only be answered with how to use it.
    check(find.text("Show logins").evaluate()).isEmpty();
    check(find.textContaining("Log out").evaluate()).isEmpty();
    await t.tap(find.text("Log in"));
    await t.pumpAndSettle();
    check(session.sent).deepEquals(["login"]);
    check(session.sentTo).deepEquals([(_botId, true)]);
    check(find.byType(Conversation).evaluate()).length.equals(1);
  });

  testWidgets("logging out names a login, and is asked about first", (t) async {
    _tall(t);
    final session = _Bridged(said: [_help, _logins]);
    await _page(t, session);
    await t.tap(find.text("Log out of Mina Okafor"));
    await t.pumpAndSettle();
    check(session.sent).isEmpty();
    check(find.textContaining("logout 15550100").evaluate()).isNotEmpty();
    // The bot may have chosen the chat's name; its ID it can't choose.
    check(find.textContaining("Signal bridge, $_botId.").evaluate()).length
        .equals(1);
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    check(session.sent).isEmpty();
    check(find.byType(Conversation).evaluate()).isEmpty();
    await t.tap(find.text("Log out of Mina Okafor"));
    await t.pumpAndSettle();
    await t.tap(find.text("Send"));
    await t.pumpAndSettle();
    check(session.sent).deepEquals(["logout 15550100"]);
  });

  testWidgets("the bot's help reply fills the list", (t) async {
    _tall(t);
    await _page(t, _Bridged(said: [_help]));
    check(find.text("Show logins").evaluate()).length.equals(1);
    // Logging out needs a login: the row that lists them says it leads
    // there, and what can only be typed is named for the chat.
    check(find.textContaining("gets its own “Log out”").evaluate()).length
        .equals(1);
    check(
      find
          .textContaining(
            "in the bridged chat you mean: "
            "set-preferred-login <login ID>, sync-chat.",
          )
          .evaluate(),
    ).length.equals(1);
    check(find.textContaining("debug-account-data").evaluate()).length
        .equals(1);
    check(find.textContaining("Sends “sync-chat”").evaluate()).isEmpty();
  });

  testWidgets("a command that needs something asks for it, then sends it", (
    t,
  ) async {
    _tall(t);
    final session = _Bridged(said: [_help]);
    await _page(t, session);
    await t.tap(find.text("Start a chat with someone"));
    await t.pumpAndSettle();
    FilledButton send() => t.widget<FilledButton>(find.byType(FilledButton));
    check(send().onPressed).isNull();
    await t.enterText(find.byType(TextField).last, "  ");
    await t.pump();
    check(send().onPressed).isNull();
    await t.enterText(find.byType(TextField).last, "tomas.01");
    await t.pump();
    // What is typed stays in the chat, and here it is encrypted.
    check(find.textContaining("stays in the chat’s history").evaluate()).length
        .equals(1);
    check(_inForm("isn’t encrypted").evaluate()).isEmpty();
    // The whole message is on show before it goes.
    check(find.text("Sends “start-chat tomas.01”.").evaluate()).length
        .equals(1);
    await t.tap(find.byType(FilledButton));
    await t.pumpAndSettle();
    check(session.sent).deepEquals(["start-chat tomas.01"]);
    check(find.byType(Conversation).evaluate()).length.equals(1);
  });

  testWidgets("a login's ID is picked from those the bot listed", (t) async {
    _tall(t);
    final session = _Bridged(said: [_help, _logins]);
    await _page(t, session);
    await t.tap(find.text("Start a chat with someone"));
    await t.pumpAndSettle();
    await t.tap(find.text("Work phone"));
    await t.enterText(find.byType(TextField), "tomas.01");
    await t.pump();
    await t.tap(find.byType(FilledButton));
    await t.pumpAndSettle();
    check(session.sent).deepEquals(["start-chat 15550101 tomas.01"]);
  });

  testWidgets("a risky command with a value is asked about with that value", (
    t,
  ) async {
    _tall(t);
    final session = _Bridged(said: [_help]);
    await _page(t, session);
    await t.tap(find.text("Forget a contact"));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), "tomas.01");
    await t.pump();
    await t.tap(find.byType(FilledButton));
    await t.pumpAndSettle();
    check(session.sent).isEmpty();
    check(find.textContaining("Sends “delete-contact tomas.01” to").evaluate())
        .length
        .equals(1);
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    check(session.sent).isEmpty();
    // What was typed is still there.
    await t.tap(find.byType(FilledButton));
    await t.pumpAndSettle();
    await t.tap(find.text("Send").last);
    await t.pumpAndSettle();
    check(session.sent).deepEquals(["delete-contact tomas.01"]);
  });

  testWidgets("nothing is sent when the core finds someone else there", (
    t,
  ) async {
    final session = _Bridged(result: BotCommand.notAlone);
    await _page(t, session);
    await t.tap(find.text("Log in"));
    await t.pumpAndSettle();
    check(session.sent).isEmpty();
    check(find.textContaining("isn’t a chat with the bot alone").evaluate())
        .length
        .equals(1);
    check(find.byType(Conversation).evaluate()).isEmpty();
  });

  for (final (result, why) in [
    (BotCommand.open, "people outside it"),
    (BotCommand.notChecked, "couldn’t check in time"),
  ]) {
    testWidgets("the page says why nothing was sent: ${result.name}", (
      t,
    ) async {
      final session = _Bridged(result: result, encrypted: false);
      await _page(t, session);
      await t.tap(find.text("Log in"));
      await t.pumpAndSettle();
      check(session.sent).isEmpty();
      check(find.textContaining("Not sent: ").evaluate()).length.equals(1);
      check(find.textContaining(why).evaluate()).length.equals(1);
      check(find.byType(Conversation).evaluate()).isEmpty();
    });
  }

  testWidgets("a command behind another message says that it did not go", (
    t,
  ) async {
    final session = _Bridged();
    await _page(t, session);
    final before = Completer<void>();
    final Future<bool> other = submitText(
      ProviderScope.containerOf(t.element(find.text("Log in"))),
      session,
      _bot,
      "hello",
      via: () => before.future,
    );
    await t.tap(find.text("Log in"));
    await t.pump();
    await t.pump();
    check(session.sentTo).isEmpty();
    check(find.textContaining("Not sent: another message").evaluate()).length
        .equals(1);
    before.complete();
    check(await other).isTrue();
    await t.pumpAndSettle();
    await t.tap(find.text("Log in"));
    await t.pumpAndSettle();
    check(session.sent).deepEquals(["login"]);
  });

  testWidgets("the form stays open while its command is being sent", (t) async {
    _tall(t);
    final session = _Bridged(said: [_help])..holdUp = Completer();
    await _page(t, session);
    await t.tap(find.text("Start a chat with someone"));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, "tomas.01");
    await t.pump();
    await t.tap(find.byType(FilledButton));
    await t.pump();
    // Back, the scrim and the close button.
    await t.binding.handlePopRoute();
    await t.pump(const Duration(seconds: 1));
    await t.tapAt(const Offset(4, 4));
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byTooltip("Close"), warnIfMissed: false);
    await t.pump(const Duration(seconds: 1));
    check(find.text("Sending…").evaluate()).length.equals(1);
    session.holdUp!.complete();
    await t.pumpAndSettle();
    check(session.sent).deepEquals(["start-chat tomas.01"]);
    check(find.byType(Conversation).evaluate()).length.equals(1);
  });

  testWidgets("Enter sends what is in the field, not what was last drawn", (
    t,
  ) async {
    _tall(t);
    final session = _Bridged(said: [_help]);
    await _page(t, session);
    await t.tap(find.text("Start a chat with someone"));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, "tom");
    await t.pump();
    // Pasted and sent before the next frame.
    t.testTextInput.enterText("tomas.01");
    await t.testTextInput.receiveAction(TextInputAction.send);
    await t.pumpAndSettle();
    check(session.sent).deepEquals(["start-chat tomas.01"]);
  });

  testWidgets("a form for an unencrypted chat says so", (t) async {
    _tall(t);
    await _page(t, _Bridged(said: [_help], encrypted: false));
    await t.tap(find.text("Start a chat with someone"));
    await t.pumpAndSettle();
    check(_inForm("isn’t encrypted").evaluate()).length.equals(1);
    check(_inForm("stays in the chat’s history").evaluate()).length.equals(1);
  });

  testWidgets("the page says which chat with the bot it uses", (t) async {
    for (final encrypted in [true, false]) {
      await _page(t, _Bridged(encrypted: encrypted));
      check(
        find
            .textContaining(
              encrypted
                  ? "encrypted chat “Signal bridge bot”"
                  : "unencrypted chat “Signal bridge bot”",
            )
            .evaluate(),
      ).length.equals(1);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets("two chats with one bot are told apart in the list", (t) async {
    await _bridges(t, _Bridged(twin: true));
    check(find.textContaining("$_botId · Encrypted").evaluate()).length
        .equals(1);
    check(find.textContaining("$_botId · Not encrypted").evaluate()).length
        .equals(1);
  });

  testWidgets("a command is given up while the account is still loading", (
    t,
  ) async {
    // The saved account never finishes loading.
    final session = LiveSession.restoring(
      "@mina:example.org",
      "phone",
      () => Completer<Never>().future,
    );
    BotCommand? result;
    unawaited(
      session
          .sendBotCommand(
            roomId: _bot,
            userId: _botId,
            command: "login",
            encrypted: true,
          )
          .then((r) => result = r),
    );
    await t.pump(const Duration(seconds: 11));
    check(result).equals(BotCommand.notChecked);
  });

  testWidgets("only the bot's own words make buttons", (t) async {
    _tall(t);
    await _page(
      t,
      _Bridged(
        entries: [_said("other", _help, sender: "@mallory:example.org")],
      ),
    );
    check(find.text("Forget a contact").evaluate()).isEmpty();
    check(find.text("Log in").evaluate()).length.equals(1);
  });

  testWidgets("a chat that is not encrypted says so", (t) async {
    await _page(t, _Bridged(encrypted: false));
    check(find.textContaining("isn’t encrypted").evaluate()).length.equals(1);
  });

  testWidgets("a bot that never answers in an encrypted chat", (t) async {
    _tall(t);
    await _page(t, _Bridged(entries: [_said("mine", "help", own: true)]));
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    check(find.textContaining("may not support encryption").evaluate()).length
        .equals(1);
  });

  group("a bot added by hand", () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<void> pick(WidgetTester t) async {
      await t.tap(find.text("Add a bridge bot"));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), "signalbot");
      await t.pumpAndSettle();
      await t.tap(find.text(_botId));
      await t.pumpAndSettle();
    }

    // No flag, no bridge state: a bot on someone's own homeserver.
    _Bridged plain() => _Bridged(host: null, flagged: false, network: "matrix");

    testWidgets("is managed once its whole ID was agreed to", (t) async {
      _tall(t);
      final _Bridged session = plain();
      await _bridges(t, session);
      check(_marks().evaluate()).isEmpty();
      await pick(t);
      // Asked first, with the ID in the question.
      check(
        find
            .descendant(of: find.byType(Dialog), matching: find.text(_botId))
            .evaluate(),
      ).length.equals(1);
      await t.tap(find.text("Cancel"));
      await t.pumpAndSettle();
      await t.tap(find.text(_botId));
      await t.pumpAndSettle();
      await t.tap(find.text("Add"));
      await t.pumpAndSettle();

      check(find.textContaining(_botId).evaluate()).length.equals(1);
      check(_marks().evaluate()).length.equals(1);
      await t.tap(find.textContaining(_botId));
      await t.pumpAndSettle();
      await t.tap(find.text("Log in"));
      await t.pumpAndSettle();
      check(session.sent).deepEquals(["login"]);
      check(session.sentTo).deepEquals([(_botId, true)]);
      check(find.byType(Conversation).evaluate()).length.equals(1);
    });

    testWidgets("is found or started by its Matrix ID", (t) async {
      _tall(t);
      final _Bridged session = plain()..started = false;
      await _bridges(t, session);
      await t.tap(find.text("Add a bridge bot"));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), _botId);
      await t.pumpAndSettle();
      check(session.asked).isEmpty();
      await t.tap(find.text(_botId).last);
      await t.pumpAndSettle();
      check(session.asked).isEmpty();
      await t.tap(find.text("Add"));
      await t.pumpAndSettle();
      check(session.asked).deepEquals([_botId]);
      check(_marks().evaluate()).length.equals(1);
    });

    testWidgets("is not offered or added with someone else in the chat", (
      t,
    ) async {
      _tall(t);
      final _Bridged session = plain()..member = null;
      await _bridges(t, session);
      await t.tap(find.text("Add a bridge bot"));
      await t.pumpAndSettle();
      check(find.textContaining("Signal bridge bot").evaluate()).isEmpty();
      // Synced state is behind, and the server knows better.
      session
        ..member = _botId
        ..alone = false
        ..changed();
      await t.pumpAndSettle();
      await t.tap(find.text(_botId));
      await t.pumpAndSettle();
      await t.tap(find.text("Add"));
      await t.pumpAndSettle();
      check(find.textContaining("Someone else is in that chat").evaluate())
          .length
          .equals(1);
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      check(prefs.getKeys().where((k) => k.endsWith("bridge-bots"))).isEmpty();
    });

    testWidgets("loses its buttons and mark when someone joins", (t) async {
      _tall(t);
      final _Bridged session = plain();
      await _bridges(t, session);
      await pick(t);
      await t.tap(find.text("Add"));
      await t.pumpAndSettle();
      await t.tap(find.textContaining(_botId));
      await t.pumpAndSettle();
      check(find.text("Log in").evaluate()).length.equals(1);
      session
        ..member = null
        ..changed();
      await t.pumpAndSettle();
      check(find.text("Log in").evaluate()).isEmpty();
      check(find.textContaining("no longer a chat with the bot").evaluate())
          .length
          .equals(1);
      await t.pageBack();
      await t.pumpAndSettle();
      check(_marks().evaluate()).isEmpty();
      // It can still be removed.
      await t.tap(find.text(_botId));
      await t.pumpAndSettle();
      await t.tap(find.text("Remove"));
      await t.pumpAndSettle();
      check(find.text(_botId).evaluate()).isEmpty();
    });

    testWidgets("can be removed from its page", (t) async {
      _tall(t);
      await _bridges(t, plain());
      await pick(t);
      await t.tap(find.text("Add"));
      await t.pumpAndSettle();
      await t.tap(find.textContaining(_botId));
      await t.pumpAndSettle();
      await t.tap(find.text("Remove from Bridges"));
      await t.pumpAndSettle();
      await t.tap(find.text("Remove"));
      await t.pumpAndSettle();
      check(find.textContaining("No bridge bots yet").evaluate()).length
          .equals(1);
      check(_marks().evaluate()).isEmpty();
    });

    test("is kept for one account, across a restart", () async {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await Control("@mina:example.org", prefs).setAddedBot(_bot, _botId);
      check(Control("@mina:example.org", prefs).addedBots)
          .deepEquals({_bot: _botId});
      check(Control("@tomas:example.org", prefs).addedBots).isEmpty();
      await Control("@mina:example.org", prefs).setAddedBot(_bot, null);
      check(Control("@mina:example.org", prefs).addedBots).isEmpty();
    });

    // #242: a room asked to join holds nothing Loom could send to.
    testWidgets("is never a room this account only asks to join", (t) async {
      _tall(t);
      const asked = "!darkroom:example.org";
      final _Bridged session = plain();
      await session.askToJoin(roomId: asked, via: const []);
      await _bridges(t, session);
      await ProviderScope.containerOf(t.element(find.text("Add a bridge bot")))
          .read(controlProvider(session))
          .setAddedBot(asked, _botId);
      await t.pumpAndSettle();
      check(_marks().evaluate()).isEmpty();
      // Kept from before, by the bot's ID and without buttons.
      await t.tap(find.text(_botId));
      await t.pumpAndSettle();
      check(find.text("Log in").evaluate()).isEmpty();
      await t.tap(find.text("Cancel"));
      await t.pumpAndSettle();
      await t.tap(find.text("Add a bridge bot"));
      await t.pumpAndSettle();
      check(find.text(_botId).evaluate()).length.equals(1);
      await t.enterText(find.byType(TextField), "darkroom");
      await t.pumpAndSettle();
      check(find.textContaining("Darkroom bookings").evaluate()).isEmpty();
      check(find.text(asked).evaluate()).isEmpty();
    });

    test("is that bot and no other", () {
      RoomSummary room({String? member = _botId}) =>
          _room(_bot, "Bot", host: null, member: member);
      check(managedBot(room())).isNull();
      check(managedBot(room(), added: _botId)).equals(_botId);
      check(managedBot(room(member: "@signalbot:far.test"), added: _botId))
          .isNull();
      check(managedBot(room(member: null), added: _botId)).isNull();
      check(managedBot(room(), own: {_botId})).equals(_botId);
    });
  });

  group("a bridge of this account's own without a bot chat", () {
    const own = OwnBridgeBot(userId: _botId, network: "signal", host: "self");

    testWidgets("a possible existing chat warns before starting another", (
      t,
    ) async {
      _tall(t);
      final session = _Bridged(own: [own])..member = null;
      await _bridges(t, session);
      await t.tap(find.textContaining(_botId));
      await t.pumpAndSettle();
      check(session.asked).isEmpty();
      check(find.text("Check existing chats first").evaluate()).length
          .equals(1);
      await t.tap(find.text("Cancel"));
      await t.pumpAndSettle();
      check(session.asked).isEmpty();
    });
    testWidgets("gets one on a tap, and not before", (t) async {
      _tall(t);
      final session = _Bridged(own: [own], flagged: false, host: null)
        ..started = false;
      await _bridges(t, session);
      check(find.text("Signal bridge · Self-hosted").evaluate()).length
          .equals(1);
      final Finder start = find.text("Start bot chat with $_botId");
      check(start.evaluate()).length.equals(1);
      check(session.asked).isEmpty();
      await t.tap(start);
      await t.pumpAndSettle();
      check(session.asked).deepEquals([_botId]);
      check(find.byType(Conversation).evaluate()).length.equals(1);
      check(session.sent).isEmpty();
    });

    testWidgets("is not offered again once there is a chat", (t) async {
      _tall(t);
      for (final encrypted in [true, false]) {
        await _bridges(
          t,
          _Bridged(
            own: [own],
            flagged: false,
            host: null,
            encrypted: encrypted,
          ),
        );
        check(find.textContaining("Start bot chat").evaluate()).isEmpty();
        check(find.textContaining(_botId).evaluate()).length.equals(1);
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets("is not taken from a member's claim", (t) async {
      _tall(t);
      await _bridges(t, _Bridged(host: null));
      check(find.textContaining("Start bot chat").evaluate()).isEmpty();
    });
  });
}

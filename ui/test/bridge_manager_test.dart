import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/avatar.dart";
import "package:loom_ui_shell/src/components/knot_loader.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/domain/bridge_commands.dart";
import "package:loom_ui_shell/src/features/settings/presentation/bridge_manager.dart";
import "package:loom_ui_shell/src/features/settings/presentation/settings_page.dart";
import "package:material_ui/material_ui.dart";

const _bot = "!bot-signal:example.org";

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
**sync-chat** - Sync the current portal room
**delete-all-portals** - Delete all portals the bridge knows about
**debug-account-data** - Dump account data""";

/// What it answers `list-logins` with.
const _logins = """
* `15550100` (Mina Okafor) - `CONNECTED`
* `15550101` (Work phone) - `BAD_CREDENTIALS`""";

RoomSummary _room(String id, String name, {String? host = "self"}) =>
    RoomSummary(
      id: id,
      name: name,
      unread: BigInt.zero,
      faces: const [],
      reactions: true,
      previewSettled: true,
      lastRead: true,
      encrypted: true,
      network: "signal",
      bridgeHost: host,
      dmIdentifiers: const [],
      isDirect: true,
      markedUnread: false,
      invite: false,
      isSpace: false,
      isChannel: false,
      isBridgeBot: true,
      favourite: false,
      lowPriority: false,
      muted: false,
      archived: false,
    );

TimelineEntry _said(String id, String body, {bool own = false}) =>
    TimelineEntry(
      id: id,
      sender: own ? "@me:example.org" : "@signalbot:example.org",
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

/// The fixture account with one bridge bot's chat added.
class _Bridged extends MockLoom {
  new({this.said = const [], this.host = "self"});

  /// What the bot has already answered.
  final List<String> said;

  /// Who the core says runs the bridge: null for a member that only calls
  /// itself a bridge bot.
  final String? host;
  final sent = <String>[];

  @override
  Stream<List<RoomSummary>> rooms() => super.rooms().map(
    (rooms) => [...rooms, _room(_bot, "Signal bridge bot", host: host)],
  );

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) =>
      roomId != _bot
      ? super.timeline(roomId: roomId)
      : Stream.multi(
          (sink) => sink.add([
            for (final (i, body) in said.indexed) _said("said$i", body),
          ]),
        );

  @override
  Future<void> sendText({required String roomId, required String body}) async =>
      roomId == _bot
      ? sent.add(body)
      : await super.sendText(roomId: roomId, body: body);
}

Future<void> _page(WidgetTester t, _Bridged session) async {
  await _settings(t, session);
  await t.tap(find.text("Bridges"));
  await t.pumpAndSettle();
  await t.tap(find.text("Signal bridge"));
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
  test("a bot's help reply becomes the buttons that need nothing typed", () {
    final (:List<BridgeAction> actions, :List<String> typed) = helpMenu(_help)!;
    check(actions.map((a) => a.command)).deepEquals([
      "help",
      "cancel",
      "version",
      "login",
      "list-logins",
      "sync-chat",
      "delete-all-portals",
    ]);
    final Map<String, BridgeAction> by = {
      for (final a in actions) a.command: a,
    };
    // Loom's wording where it has some, else the bot's own.
    check(by["login"]!.title).equals("Log in");
    check(by["sync-chat"]!.title).equals("Sync the current portal room");
    check(by["delete-all-portals"]!.confirm).isTrue();
    check(by["login"]!.confirm).isFalse();
    // Logging out needs a login, and the bot has not listed any: its list
    // is the way there, and says so.
    check(by["list-logins"]!.note).isNotNull().contains("Log out");
    // The rest is named, for the chat.
    check(typed).deepEquals(["set-preferred-login <login ID>"]);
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
    await t.tap(find.text("Bridges"));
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

  // Anyone can write "I am a bridge bot" into their own membership event.
  testWidgets("a member that only calls itself a bridge bot is not managed", (
    t,
  ) async {
    await _settings(t, _Bridged(host: null));
    await t.tap(find.text("Bridges"));
    await t.pumpAndSettle();
    check(find.text("Signal bridge").evaluate()).isEmpty();
    check(find.textContaining("No bridge bots yet").evaluate()).isNotEmpty();
    check(
      find
          .byWidgetPredicate(
            (w) =>
                w is Image &&
                w.image is AssetImage &&
                (w.image as AssetImage).assetName == mautrixMark,
          )
          .evaluate(),
    ).isEmpty();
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
    check(find.byType(Conversation).evaluate()).length.equals(1);
  });

  testWidgets("logging out names a login, and is asked about first", (t) async {
    final session = _Bridged(said: [_help, _logins]);
    await _page(t, session);
    await t.tap(find.text("Log out of Mina Okafor"));
    await t.pumpAndSettle();
    check(session.sent).isEmpty();
    check(find.textContaining("logout 15550100").evaluate()).isNotEmpty();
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
    t.view.physicalSize = const Size(420, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await _page(t, _Bridged(said: [_help]));
    check(find.text("Show logins").evaluate()).length.equals(1);
    // Logging out needs a login: the row that lists them says it leads
    // there, and what can only be typed is named for the chat.
    check(find.textContaining("gets its own “Log out”").evaluate()).length
        .equals(1);
    check(find.textContaining("set-preferred-login <login ID>").evaluate())
        .length
        .equals(1);
  });
}

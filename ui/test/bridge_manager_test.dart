import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/avatar.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/domain/bridge_commands.dart";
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

/// The fixture account with one bridge bot's chat added.
class _Bridged extends MockLoom {
  new({this.help = false});

  /// The bot has already answered `help`.
  final bool help;
  final sent = <String>[];

  @override
  Stream<List<RoomSummary>> rooms() => super.rooms().map(
    (rooms) => [
      ...rooms,
      RoomSummary(
        id: _bot,
        name: "Signal bridge bot",
        unread: BigInt.zero,
        faces: const [],
        reactions: true,
        previewSettled: true,
        lastRead: true,
        encrypted: true,
        network: "signal",
        bridgeHost: "self",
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
      ),
    ],
  );

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) =>
      roomId != _bot
      ? super.timeline(roomId: roomId)
      : Stream.multi(
          (sink) => sink.add([
            if (help)
              TimelineEntry(
                id: "help",
                sender: "@signalbot:example.org",
                body: _help,
                ts: BigInt.from(1),
                isOwn: false,
                kind: "text",
                edited: false,
                reactions: const {},
                myReactions: const [],
                reactionStates: const {},
                reactionBridge: const {},
                tapbacks: const {},
                readBy: const [],
                readReceipts: const [],
              ),
          ]),
        );

  @override
  Future<void> sendText({required String roomId, required String body}) async =>
      roomId == _bot
      ? sent.add(body)
      : await super.sendText(roomId: roomId, body: body);
}

Future<void> _settings(WidgetTester t, _Bridged session) async {
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel("com.llfbandit.record/messages"),
    (_) async => null,
  );
  await t.pumpWidget(
    ProviderScope(
      overrides: previewOverrides(session),
      child: MaterialApp(home: SettingsPage(session: session)),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  test("a bot's help reply becomes the buttons that need nothing typed", () {
    final actions = helpActions(_help)!;
    check(actions.map((a) => a.command)).deepEquals([
      "help",
      "cancel",
      "version",
      "login",
      "list-logins",
      "sync-chat",
      "delete-all-portals",
    ]);
    final by = {for (final a in actions) a.command: a};
    // Loom's wording where it has some, else the bot's own.
    check(by["login"]!.title).equals("Log in");
    check(by["sync-chat"]!.title).equals("Sync the current portal room");
    check(by["delete-all-portals"]!.confirm).isTrue();
    check(by["login"]!.confirm).isFalse();
  });

  test("an ordinary message is not a help reply", () {
    check(helpActions("Scan the code below")).isNull();
    check(helpActions("**Note** - this is fine")).isNull();
    check(helpActions("**help** - only this")).isNull();
  });

  test("before any help reply, the commands every bridge has", () {
    check(bridgeActions(["Hello, I'm a bridge bot."]).map((a) => a.command))
        .deepEquals(["login", "logout", "cancel", "version", "help"]);
    check(
      bridgeActions([]).firstWhere((a) => a.command == "logout").confirm,
    ).isTrue();
    // The newest help reply decides, whatever came after it.
    check(
      bridgeActions([_help, "Logged in"]).map((a) => a.command),
    ).contains("list-logins");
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
    final photo = t.widget<Image>(
      find.descendant(of: find.byType(Avatar), matching: find.byType(Image)),
    );
    check(photo.image)
        .isA<AssetImage>()
        .has((a) => a.assetName, "assetName")
        .equals(mautrixMark);
  });

  testWidgets("a button sends its command and opens the one chat view", (
    t,
  ) async {
    final session = _Bridged();
    await _settings(t, session);
    await t.tap(find.text("Bridges"));
    await t.pumpAndSettle();
    await t.tap(find.text("Signal bridge"));
    await t.pumpAndSettle();
    check(find.text("Open bot chat").evaluate()).length.equals(1);
    // The bot has not said what it can do: nothing it might lack is shown.
    check(find.text("Show logins").evaluate()).isEmpty();
    await t.tap(find.text("Log in"));
    await t.pumpAndSettle();
    check(session.sent).deepEquals(["login"]);
    check(find.byType(Conversation).evaluate()).length.equals(1);
  });

  testWidgets("signing out is asked about first", (t) async {
    final session = _Bridged();
    await _settings(t, session);
    await t.tap(find.text("Bridges"));
    await t.pumpAndSettle();
    await t.tap(find.text("Signal bridge"));
    await t.pumpAndSettle();
    await t.tap(find.text("Log out"));
    await t.pumpAndSettle();
    check(session.sent).isEmpty();
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    check(session.sent).isEmpty();
    check(find.byType(Conversation).evaluate()).isEmpty();
    await t.tap(find.text("Log out"));
    await t.pumpAndSettle();
    await t.tap(find.text("Send"));
    await t.pumpAndSettle();
    check(session.sent).deepEquals(["logout"]);
  });

  testWidgets("the bot's help reply fills the list", (t) async {
    await _settings(t, _Bridged(help: true));
    await t.tap(find.text("Bridges"));
    await t.pumpAndSettle();
    await t.tap(find.text("Signal bridge"));
    await t.pumpAndSettle();
    check(find.text("Show logins").evaluate()).length.equals(1);
    // It needs a login ID, so it is typed in the chat.
    check(find.text("Log out").evaluate()).isEmpty();
  });
}

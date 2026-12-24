/// What Settings > Bridges can ask a bridge's Matrix bot to do (#437).
///
/// Each action is a message to the bot, the same one typed by hand in its
/// chat, so the chat shows everything a button sent.
library;

typedef BridgeAction = ({
  /// The message sent to the bot.
  String command,

  /// What the button says.
  String title,

  /// Signs out or deletes something: asked about first.
  bool confirm,
});

/// Loom's own wording for the commands mautrix bridges share.
const _titles = {
  "login": "Log in",
  "logout": "Log out",
  "list-logins": "Show logins",
  "ping": "Check the connection",
  "reconnect": "Reconnect",
  "sync": "Sync chats",
  "cancel": "Cancel the current step",
  "version": "Show the bridge version",
  "help": "Show all commands",
};

/// Every mautrix bridge answers these, so they are offered before the bot
/// has said what else it can do.
const _everywhere = ["login", "logout", "cancel", "version", "help"];

final _risky = RegExp(
  "^(logout|delete|unset|reset|wipe|clear|remove|leave|purge|drop)",
);

BridgeAction _action(String command, [String? described]) => (
  command: command,
  title: _titles[command] ?? described ?? command,
  confirm: _risky.hasMatch(command),
);

/// A line of a bot's help reply: `**login** [_flow ID_] - Log in`.
final _line = RegExp(
  r"^\s*(?:[-*•]\s+)?\*\*([a-z][a-z0-9-]*)\*\*\s*(.*?)\s+-\s+(.+?)\s*$",
);

/// The actions a bot's help reply offers, or null when [body] is not one.
///
/// Only commands that need nothing typed after them: one with a required
/// `<parameter>` is typed in the chat. A bridge's `debug-` commands stay
/// there too.
List<BridgeAction>? helpActions(String body) {
  final found = <String, BridgeAction>{};
  var help = false;
  for (final line in body.split("\n")) {
    final m = _line.firstMatch(line);
    if (m == null) continue;
    final command = m[1]!;
    help |= command == "help";
    if (m[2]!.contains("<") || command.startsWith("debug-")) continue;
    found[command] ??= _action(command, m[3]);
  }
  // Any message can hold one bold word and a dash; a help reply lists help.
  return help && found.length > 1 ? found.values.toList() : null;
}

/// The actions to offer for a bot whose chat holds [received], the bodies of
/// its messages oldest first. Its newest help reply decides; before it has
/// sent one, the commands every mautrix bridge has.
List<BridgeAction> bridgeActions(Iterable<String> received) {
  List<BridgeAction>? listed;
  for (final body in received) {
    listed = helpActions(body) ?? listed;
  }
  return listed ?? [for (final c in _everywhere) _action(c)];
}

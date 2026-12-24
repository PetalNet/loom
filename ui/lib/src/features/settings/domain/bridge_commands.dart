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

  /// What else sending it leads to, said under the button.
  String? note,
});

/// An account on the other network that the bridge is logged into, as the
/// bot lists it.
typedef BridgeLogin = ({String id, String name});

/// A message in the bot's chat: the bot's, or this account's own.
typedef BridgeMessage = ({bool own, String body});

typedef BridgeMenu = ({
  /// A button each.
  List<BridgeAction> actions,

  /// The bot's commands that need something typed after them, as its help
  /// writes them: sent from the chat.
  List<String> typed,
});

/// Loom's own wording for the commands mautrix bridges share.
const _titles = {
  "login": "Log in",
  "logout": "Log out",
  "relogin": "Log in again",
  "list-logins": "Show logins",
  "ping": "Check the connection",
  "reconnect": "Reconnect",
  "sync": "Sync chats",
  "cancel": "Cancel the current step",
  "version": "Show the bridge version",
  "help": "Show all commands",
};

/// Every mautrix bridge answers these as they stand, so they are offered
/// before the bot has said what else it can do. Not `logout`: a current
/// bridge wants a login named after it, and only its help says which kind
/// of bridge this is.
const _everywhere = ["login", "cancel", "version", "help"];

/// Commands that take one of the bridge's logins, and what their button
/// says for the login called `name`. `set-preferred-login` takes one too,
/// but acts on the chat it is sent in, which is never the bot's own.
final _onLogin = <String, String Function(String name)>{
  "logout": (name) => "Log out of $name",
  "relogin": (name) => "Log in again as $name",
};

final _risky = RegExp(
  "^(logout|delete|unset|reset|wipe|clear|remove|leave|purge|drop)",
);

BridgeAction _action(String command, [String? described]) => (
  command: command,
  title: _titles[command] ?? described ?? command,
  confirm: _risky.hasMatch(command),
  note: null,
);

/// A line of a bot's help reply: `**login** [_flow ID_] - Log in`.
final _line = RegExp(
  r"^\s*(?:[-*•]\s+)?\*\*([a-z][a-z0-9-]*)\*\*\s*(.*?)\s+-\s+(.+?)\s*$",
);

/// A parameter the command cannot go without: `<_login ID_>`.
final _required = RegExp("<([^>]*)>");

/// A line of a bot's list of logins: ``* `1555` (Mina) - `CONNECTED` ``.
final _login = RegExp(
  r"^\s*[-*•]\s+`([^`\s]+)`\s+\((.*)\)\s+-\s+`[A-Z_]+`\s*$",
);

/// The logins [body] lists, or null when it is not a list of them. A bot
/// lists them when asked to, and when a command that needs one came without.
List<BridgeLogin>? loginsIn(String body) {
  if (body.trim() == "You're not logged in") return const [];
  final List<({String id, String name})> found = [
    for (final line in body.split("\n"))
      if (_login.firstMatch(line) case final m?)
        (id: m[1]!, name: m[2]!.trim().isEmpty ? m[1]! : m[2]!.trim()),
  ];
  return found.isEmpty ? null : found;
}

/// What a bot's help reply offers, or null when [body] is not one.
///
/// A command that needs nothing typed after it is a button. One that takes
/// a login ([_onLogin]) is a button for each of [logins]; while those are
/// not known (null), the bot's own list of them is one tap away and says
/// so. Anything else with a required `<parameter>` is typed in the chat. A
/// bridge's `debug-` commands are left to the chat without a word.
BridgeMenu? helpMenu(String body, [List<BridgeLogin>? logins]) {
  final found = <String, BridgeAction>{};
  final typed = <String>[];
  final waiting = <String>[];
  final usage = <String>[];
  var help = false;
  var listed = 0;
  for (final String line in body.split("\n")) {
    final RegExpMatch? m = _line.firstMatch(line);
    if (m == null) continue;
    final String command = m[1]!;
    help |= command == "help";
    if (command.startsWith("debug-")) continue;
    listed++;
    final String parameters = m[2]!.replaceAll("_", "");
    final List<String> required = [
      for (final p in _required.allMatches(parameters))
        p[1]!.trim().toLowerCase(),
    ];
    final String Function(String name)? title = _onLogin[command];
    if (required.isEmpty) {
      found[command] ??= _action(command, m[3]);
    } else if (title != null &&
        required.length == 1 &&
        required.single == "login id") {
      if (logins == null) {
        waiting.add(_titles[command] ?? m[3]!);
        usage.add("$command $parameters");
      }
      for (final BridgeLogin login in logins ?? const <BridgeLogin>[]) {
        final message = "$command ${login.id}";
        found[message] ??= (
          command: message,
          title: title(login.name),
          confirm: _risky.hasMatch(command),
          note: null,
        );
      }
    } else {
      typed.add("$command $parameters");
    }
  }
  // Any message can hold one bold word and a dash; a help reply lists help.
  if (!help || listed < 2) return null;
  if (found["list-logins"] case final list? when waiting.isNotEmpty) {
    found["list-logins"] = (
      command: list.command,
      title: list.title,
      confirm: list.confirm,
      note: "Each login then gets its own “${waiting.join("” and “")}” here.",
    );
  } else {
    // A bot with no way to list its logins: the ID is typed.
    typed.addAll(usage);
  }
  return (actions: found.values.toList(), typed: typed);
}

final _space = RegExp(r"\s+");

/// What to offer for a bot whose chat holds [messages], oldest first. Its
/// newest help reply decides; before it has sent one, the commands every
/// mautrix bridge has. Its newest list of logins says which there are, less
/// any this account has since asked it to log out; once a new login is
/// started the list is no longer known.
BridgeMenu bridgeMenu(Iterable<BridgeMessage> messages) {
  String? help;
  List<BridgeLogin>? logins;
  for (final (:own, :body) in messages) {
    if (own) {
      switch (body.trim().split(_space)) {
        case ["logout", final String id]:
          logins = logins?.where((l) => l.id != id).toList();
        case ["login" || "relogin", ...]:
          logins = null;
      }
      continue;
    }
    if (helpMenu(body) != null) help = body;
    logins = loginsIn(body) ?? logins;
  }
  return help == null
      ? (actions: [for (final c in _everywhere) _action(c)], typed: const [])
      : helpMenu(help, logins)!;
}

/// What Settings > Bridges can ask a bridge's Matrix bot to do (#437).
///
/// Each action is a message to the bot, the same one typed by hand in its
/// chat, so the chat shows everything a button sent.
library;

/// Something typed after a command, as the bot's help names it.
typedef BridgeParameter = ({
  String name,

  /// The command cannot go without it.
  bool required,

  /// It is the ID of one of the bridge's logins.
  bool login,
});

typedef BridgeAction = ({
  /// The message sent to the bot, before what is typed after it.
  String command,

  /// What is asked for first, in order. Empty for a command sent as it is.
  List<BridgeParameter> parameters,

  /// What the button says.
  String title,

  /// Asked about first: Loom does not know it to be harmless.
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

  /// Commands that act on the chat they are sent in, so they belong in a
  /// bridged chat and never in the bot's own.
  List<String> bridged,

  /// The bot's other commands, as its help writes them: typed in the chat.
  List<String> typed,

  /// The bridge's logins, or null while the bot has not listed them.
  List<BridgeLogin>? logins,

  /// The bot listed more than is offered or named here.
  bool more,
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
/// says for the login called `name`.
final _onLogin = <String, String Function(String name)>{
  "logout": (name) => "Log out of $name",
  "relogin": (name) => "Log in again as $name",
};

/// Commands that act on the bridged chat they are sent in.
const _onChat = {
  "sync-chat",
  "sync-portal",
  "set-preferred-login",
  "set-relay",
  "unset-relay",
  "delete-portal",
  "delete-chat",
  "bridge",
  "unbridge",
  "create-group",
};

/// Commands that carry out another command given to them, as someone else or
/// in another chat. A button could not tell what it would really do.
const _wrappers = {"sudo", "doin"};

/// Commands known to end, delete or hand over nothing, so one tap sends them.
/// Whatever else a bot offers is asked about first, by any name.
const _harmless = {
  "login",
  "relogin",
  "list-logins",
  "ping",
  "reconnect",
  "sync",
  "cancel",
  "version",
  "help",
  "start-chat",
  "resolve-identifier",
  "search",
};

BridgeAction _action(
  String command, {
  String? described,
  List<BridgeParameter> parameters = const [],
  String? note,
}) => (
  command: command,
  parameters: parameters,
  title: _titles[command] ?? described ?? command,
  confirm: !_harmless.contains(command),
  note: note,
);

/// What a bot calls something, as plain text to draw: one short line without
/// the characters that hide or reorder others.
String _plain(String text) {
  final String line = text
      .replaceAll(_unseen, "")
      .replaceAll("`", "")
      .replaceAll(_space, " ")
      .trim();
  return line.runes.length <= 80
      ? line
      : "${String.fromCharCodes(line.runes.take(79))}…";
}

final _unseen = RegExp(r"[\p{Cc}\p{Cf}\p{Co}]", unicode: true);

/// The longest line of a bot's message that is read, and the most commands
/// and logins taken from one. A bridge's own stay far below; a hostile bot
/// must not be able to hold up the page it is removed from.
const _maxLine = 500;
const _maxCommands = 80;
const _maxLogins = 20;

final _command = RegExp(r"^[a-z][a-z0-9-]*$");
final _bullet = RegExp(r"[-*•]\s");
final _dash = RegExp(r"\s-\s");

/// [text] without its bullet, when it begins as a command in a bot's help
/// reply does.
String? _bold(String text) {
  String line = text.trim();
  if (line.startsWith(_bullet)) line = line.substring(1).trimLeft();
  return line.startsWith("**") ? line : null;
}

/// A line of a bot's help reply, `**login** [_flow ID_] - Log in`, as [_bold]
/// gives it. Null when it is not one. Each part is looked for once, so the
/// time it takes grows only with the line.
({String command, String usage, String described})? _helpLine(String line) {
  final int end = line.indexOf("**", 2);
  if (end < 0) return null;
  final String command = line.substring(2, end);
  final String rest = line.substring(end + 2);
  final RegExpMatch? dash = _dash.firstMatch(rest);
  if (dash == null || !_command.hasMatch(command)) return null;
  return (
    command: command,
    usage: rest.substring(0, dash.start).trim(),
    described: rest.substring(dash.end).trim(),
  );
}

/// A parameter: `<_login ID_>`, or `[_login ID_]` when it may be left out.
final _parameter = RegExp(r"\s*(?:<([^<>\[\]]+)>|\[([^<>\[\]]+)\])");

/// More than a form should ask for.
const _maxParameters = 4;

/// What [text], the part of a help line between the command and the dash,
/// says is typed after the command. Null when it says it in any other way:
/// what Loom cannot read it does not guess at.
List<BridgeParameter>? parametersIn(String text) {
  final found = <BridgeParameter>[];
  var at = 0;
  while (text.substring(at).trim().isNotEmpty) {
    final Match? m = _parameter.matchAsPrefix(text, at);
    if (m == null || found.length == _maxParameters) return null;
    final String name = _plain((m[1] ?? m[2])!.replaceAll(_emphasis, ""));
    if (name.isEmpty) return null;
    found.add((
      name: name,
      required: m[1] != null,
      login: name.toLowerCase() == "login id",
    ));
    at = m.end;
  }
  return found;
}

/// The underscores that put a parameter in italics, not those in its name.
final _emphasis = RegExp(r"^\s*_+|_+\s*$");

/// What stands in the way of sending what was typed for a command.
enum BridgeInputProblem {
  /// A field that is needed is empty.
  missing,

  /// A line break, or a character that does not show.
  unseen,

  /// Spaces in a field that is not the last: the bot would take the second
  /// word for the next field.
  spaces,

  /// A field was filled in after one that was left empty: the bot would take
  /// it for the empty one.
  order,
}

/// The message that sends [action] with [values], one for each of its
/// parameters, or what is wrong with them.
({String? message, BridgeInputProblem? problem}) commandLine(
  BridgeAction action,
  List<String> values,
) {
  ({String? message, BridgeInputProblem? problem}) no(BridgeInputProblem p) =>
      (message: null, problem: p);
  final line = StringBuffer(action.command);
  var skipped = false;
  final List<String> typed = [for (final v in values) v.trim()];
  for (final (i, p) in action.parameters.indexed) {
    final String value = typed[i];
    if (value.isEmpty) {
      if (p.required) return no(BridgeInputProblem.missing);
      skipped = true;
      continue;
    }
    if (_unseen.hasMatch(value) || value.contains(_breaks)) {
      return no(BridgeInputProblem.unseen);
    }
    if (skipped && !p.required) return no(BridgeInputProblem.order);
    if (value.contains(_space) && typed.skip(i + 1).any((v) => v.isNotEmpty)) {
      return no(BridgeInputProblem.spaces);
    }
    line.write(" $value");
  }
  return (message: line.toString(), problem: null);
}

final _breaks = RegExp("[\u2028\u2029]");

/// A line of a bot's list of logins: ``* `1555` (Mina) - `CONNECTED` ``.
final _login = RegExp(
  // An ID that can hide or reorder characters is not offered on a button.
  r"^\s*[-*•]\s+`([!-_a-~]{1,255})`\s+\((.*)\)\s+-\s+`[A-Z_]+`\s*$",
);

/// The logins [body] lists, or null when it is not a list of them. A bot
/// lists them when asked to, and when a command that needs one came without.
List<BridgeLogin>? loginsIn(String body) {
  if (body.trim() == "You're not logged in") return const [];
  final List<({String id, String name})> found = [
    for (final line in body.split("\n"))
      if (line.length <= _maxLine)
        if (_login.firstMatch(line) case final m?)
          (id: m[1]!, name: _plain(m[2]!).isEmpty ? m[1]! : _plain(m[2]!)),
  ];
  return found.isEmpty ? null : found;
}

/// What a bot's help reply offers, or null when [body] is not one.
///
/// A command that needs nothing typed after it is a button. One that takes
/// only a login ([_onLogin]) is a button for each of its logins, [all]; while those
/// are not known (null), the bot's own list of them is one tap away and says
/// so. Any other command with a required parameter is a button that asks for
/// it first. Commands for a bridged chat ([_onChat]) are named apart, and the
/// rest, a bridge's `debug-` commands among them, are typed in the chat.
BridgeMenu? helpMenu(String body, [List<BridgeLogin>? all]) {
  final List<BridgeLogin>? logins = all?.take(_maxLogins).toList();
  bool more = all != null && all.length > _maxLogins;
  final found = <String, BridgeAction>{};
  final bridged = <String>[];
  final typed = <String>[];
  final waiting = <BridgeAction>[];
  var help = false;
  var listed = 0;
  for (final String line in body.split("\n")) {
    final String? bold = _bold(line);
    if (bold == null) continue;
    if (bold.length > _maxLine) {
      more = true;
      continue;
    }
    final ({String command, String described, String usage})? read = _helpLine(
      bold,
    );
    if (read == null) continue;
    if (listed == _maxCommands) {
      more = true;
      break;
    }
    final String command = read.command;
    help |= command == "help";
    listed++;
    final String usage = _plain("$command ${read.usage.replaceAll("_", "")}");
    if (_onChat.contains(command)) {
      bridged.add(usage);
      continue;
    }
    final List<BridgeParameter>? parameters = parametersIn(read.usage);
    if (parameters == null ||
        command.length > 40 ||
        command.startsWith("debug-") ||
        _wrappers.contains(command)) {
      typed.add(usage);
      continue;
    }
    final String described = _plain(read.described);
    final String Function(String name)? title = _onLogin[command];
    if (!parameters.any((p) => p.required)) {
      found[command] ??= _action(
        command,
        described: described,
        note: parameters.isEmpty
            ? null
            : "In the chat it can also be typed with "
                  "${parameters.map((p) => p.name).join(" and ")}.",
      );
    } else if (title != null &&
        parameters.length == 1 &&
        parameters.single.login) {
      if (logins == null) {
        waiting.add(
          _action(command, described: described, parameters: parameters),
        );
      }
      for (final BridgeLogin login in logins ?? const <BridgeLogin>[]) {
        final message = "$command ${login.id}";
        found[message] ??= (
          command: message,
          parameters: const [],
          title: title(login.name),
          confirm: !_harmless.contains(command),
          note: null,
        );
      }
    } else {
      found[command] ??= _action(
        command,
        described: described,
        parameters: parameters,
      );
    }
  }
  // Any message can hold one bold word and a dash; a help reply lists help.
  if (!help || listed < 2) return null;
  if (found["list-logins"] case final list? when waiting.isNotEmpty) {
    found["list-logins"] = (
      command: list.command,
      parameters: list.parameters,
      title: list.title,
      confirm: list.confirm,
      note:
          "Each login then gets its own "
          "“${waiting.map((a) => a.title).join("” and “")}” here.",
    );
  } else {
    // A bot with no way to list its logins: the ID is asked for.
    for (final action in waiting) {
      found[action.command] ??= action;
    }
  }
  return (
    actions: found.values.toList(),
    bridged: bridged,
    typed: typed,
    logins: logins,
    more: more,
  );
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
      ? (
          actions: [for (final c in _everywhere) _action(c)],
          bridged: const [],
          typed: const [],
          logins: logins,
          more: false,
        )
      : helpMenu(help, logins)!;
}

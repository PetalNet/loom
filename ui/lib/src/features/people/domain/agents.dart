/// Which accounts are agents by the rules the user set.
///
/// A rule is `@<glob>:<server>`, such as `@*-agent:agents.example.org`. It is
/// held to the whole Matrix ID: `*` stands for any run of the localpart, and
/// the server has to be that one exactly, so a name that ends in `-agent`
/// says nothing anywhere else. Display names play no part.
library;

final RegExp _rule = RegExp(
  // The localpart: what a Matrix ID may hold, and the star.
  r"^@[a-z0-9._=\-/+*]+:"
  // A DNS name or IPv4 address, or a bracketed IPv6 address, with a port.
  r"(?:[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*|\[[0-9A-Fa-f:.]+\])"
  r"(?::[0-9]{1,5})?$",
);

/// Whether [rule] is one Loom takes.
bool validAgentRule(String rule) => rule.length <= 255 && _rule.hasMatch(rule);

/// Whether the account [userId] matches [rule]. The core narrows a room's
/// members by the same test (`core/src/agents.rs`).
bool matchesAgentRule(String rule, String userId) {
  if (!validAgentRule(rule)) return false;
  final int colon = userId.indexOf(":");
  final int split = rule.indexOf(":");
  if (!userId.startsWith("@") ||
      colon < 0 ||
      userId.substring(colon) != rule.substring(split)) {
    return false;
  }
  final String glob = rule.substring(1, split);
  return RegExp("^${glob.split("*").map(RegExp.escape).join(".*")}\$")
      .hasMatch(userId.substring(1, colon));
}

/// How long an agent's read chat is quiet before it is archived.
const agentQuiet = Duration(hours: 72);

/// Who [rule] lets in, in words.
String whoMatches(String rule) {
  if (!validAgentRule(rule)) return rule;
  final int split = rule.indexOf(":");
  final String glob = rule.substring(1, split);
  if (!glob.contains("*")) return rule;
  final String server = rule.substring(split + 1);
  return glob.replaceAll("*", "").isEmpty
      ? "any account on $server"
      : "any account on $server whose ID looks like @$glob";
}

/// What to warn of before joining everyone [rule] covers, if anything.
String? broadRuleWarning(String rule) {
  final int split = rule.indexOf(":");
  if (!validAgentRule(rule) || !rule.substring(0, split).contains("*")) {
    return null;
  }
  final String server = rule.substring(split + 1);
  return rule.substring(1, split).replaceAll("*", "").isEmpty
      ? "That is everyone with an account on $server, people as well as "
            "agents, so anyone there can put you in a chat."
      : "Anyone who can make an account on $server can pick such an ID and "
            "put you in a chat.";
}

/// Whether a chat last heard from at [last] has been quiet since [before].
/// [kept] is when the user last took it out of the archive, in milliseconds.
/// A chat with no time to go by is not called quiet.
bool quietSince(DateTime last, {required DateTime before, int? kept}) =>
    last.millisecondsSinceEpoch > 0 &&
    last.isBefore(before) &&
    (kept == null || kept < before.millisecondsSinceEpoch);

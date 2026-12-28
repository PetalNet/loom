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

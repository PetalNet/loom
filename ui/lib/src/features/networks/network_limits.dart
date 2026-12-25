import "../session/domain/session.dart";

/// What none of [rooms] can carry, as their bridge reports it (#402), in the
/// words the chat uses for each. Loom leaves these out of such a chat, so
/// this is the one place that says why. Empty for plain Matrix.
List<String> missingFeatures(Iterable<RoomSummary> rooms) {
  if (rooms.isEmpty) return const [];
  bool none(bool Function(RoomSummary) has) => !rooms.any(has);
  return [
    if (none((r) => r.formatting)) "formatting",
    if (none((r) => r.replies)) "replies",
    if (none((r) => r.edits)) "edits",
    if (none((r) => r.deletes)) "unsend",
    if (none((r) => r.reactions)) "reactions",
    if (none((r) => r.locations)) "locations",
    // iMessage has polls of its own: it is Loom that cannot start them.
    if (none((r) => r.polls || r.network == "imessage")) "polls",
  ];
}

/// One sentence naming what [network] cannot carry, or null when it carries
/// everything Loom offers.
String? limitsNotice(String network, Iterable<RoomSummary> rooms) {
  final List<String> missing = missingFeatures(rooms);
  if (missing.isEmpty) return null;
  final String list = missing.length == 1
      ? missing.single
      : "${missing.take(missing.length - 1).join(", ")} or ${missing.last}";
  return [
    "$network cannot carry $list, so Loom leaves them out here.",
    if (missing.contains("formatting")) "Text goes out exactly as typed.",
  ].join(" ");
}

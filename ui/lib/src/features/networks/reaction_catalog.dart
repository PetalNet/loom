import "../session/domain/session.dart";

/// A constrained service uses the same vocabulary on any transport.
const tapbacks = {
  "heart": "❤️",
  "like": "👍",
  "dislike": "👎",
  "laugh": "😂",
  "emphasize": "‼️",
  "question": "❓",
};

Map<String, String>? reactionCatalog(Network? service) => switch (service) {
  Network.imessage => tapbacks,
  _ => null,
};

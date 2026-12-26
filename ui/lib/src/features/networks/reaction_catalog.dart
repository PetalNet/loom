import "dart:convert";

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

/// The six quick reactions saved as [value], or null when it doesn't hold six
/// that [service] can send.
List<String>? savedShortcuts(Object? value, {Network? service}) {
  if (value is! String) return null;
  final Map<String, String>? supported = reactionCatalog(service);
  try {
    final Set<String> result = (jsonDecode(value) as List<Object?>)
        .whereType<String>()
        .toSet();
    if (result.length == 6 &&
        result.every(
          (s) =>
              s.isNotEmpty && (supported == null || supported.containsValue(s)),
        )) {
      return result.toList();
    }
  } on Object {
    // Ignore damaged or older settings.
  }
  return null;
}

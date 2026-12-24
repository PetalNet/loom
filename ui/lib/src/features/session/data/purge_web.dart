import "dart:convert";

import "package:web/web.dart" as web;

Future<void> purgeStore(String user) async {
  final web.Storage storage = web.window.localStorage;
  const key = "loom/session.json";
  final String? raw = storage.getItem(key);
  if (raw == null) return;
  final record = jsonDecode(raw) as Map<String, Object?>;
  final Object? prefix = record["store"];
  if (record["user_id"] != user ||
      prefix is! String ||
      !RegExp(r"^loom-[0-9]+$").hasMatch(prefix)) {
    throw StateError("Session changed");
  }
  storage.removeItem(key);
  // Deletion waits for outstanding SDK handles. Reload after clearing local
  // preferences to release the current tab's connections.
  for (final suffix in [
    "",
    "::matrix-sdk-state",
    "::matrix-sdk-crypto",
    "::matrix-sdk-crypto-meta",
    "::event_cache",
    "::media",
  ]) {
    web.window.indexedDB.deleteDatabase("$prefix$suffix");
  }
}

void finishLogout() => web.window.location.reload();

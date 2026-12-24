import "dart:convert";
import "dart:js_interop";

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
  final Set<String> names = {
    for (final suffix in [
      "",
      "::matrix-sdk-state",
      "::matrix-sdk-crypto",
      "::matrix-sdk-crypto-meta",
      "::event_cache",
      "::media",
    ])
      "$prefix$suffix",
    // And those of sign-ins that never finished, or were replaced: no
    // record names any of them now.
    ...await _stores(),
  };
  // A browser's own function can't be torn off.
  // ignore: prefer_foreach
  for (final name in names) {
    web.window.indexedDB.deleteDatabase(name);
  }
}

/// Every database a sign-in opened here (`OpenStore` in the core). None
/// where the browser can't list them: Firefox before version 126.
Future<List<String>> _stores() async {
  final name = RegExp(r"^loom-[0-9]+(::.*)?$");
  try {
    final List<web.IDBDatabaseInfo> all =
        (await web.window.indexedDB.databases().toDart).toDart;
    return [
      for (final info in all)
        if (name.hasMatch(info.name)) info.name,
    ];
  } on Object {
    return const [];
  }
}

void finishLogout() => web.window.location.reload();

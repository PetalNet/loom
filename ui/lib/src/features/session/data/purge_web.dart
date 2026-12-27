import "dart:js_interop";

import "package:clock/clock.dart";
// The generated FRB binding lives in the sibling package, as in
// live_session.dart.
// ignore: implementation_imports
import "package:loom_spike/src/rust/api/loom.dart" as rust;
import "package:web/web.dart" as web;

import "record_owner.dart";

/// Removes the session [own], which has ended, from this browser: its record
/// and every database. If the saved record is another sign-in's, that and its
/// databases stay, and only [own]'s go.
Future<void> purgeStore(rust.SavedAs own) async {
  final web.Storage storage = web.window.localStorage;
  const key = "loom/session.json";
  final List<String> present = await _stores();
  // From here to the deletions nothing is waited for, so that no other tab's
  // sign-in can come between.
  final String? saved = storage.getItem(key);
  final Set<String> names = databasesToDelete(
    own: own,
    saved: saved,
    present: present,
    now: clock.now(),
  );
  if (saved != null && recordOwner(saved) == own) storage.removeItem(key);
  // Deletion waits for outstanding SDK handles. Reload after clearing local
  // preferences to release the current tab's connections.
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

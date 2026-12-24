import "dart:convert";
import "dart:js_interop";

import "package:web/web.dart" as web;

import "record_owner.dart";

Future<bool> hasSavedSession(String dir) async {
  try {
    return web.window.localStorage.getItem("$dir/session.json") != null;
  } on Object {
    return true; // Let the core handle unavailable storage.
  }
}

@JS("loomCache")
external JSPromise<_Seal?>? get _loomCache;

/// The AES-GCM key index.html loads for the offline caches (#13).
extension type _Seal._(JSObject _) implements JSObject {
  external JSPromise<JSString> seal(String name, String plain);
  external JSPromise<JSString> open(String name, String sealed);
}

Future<_Seal?> _seal() async {
  try {
    return await _loomCache?.toDart;
  } on Object {
    return null;
  }
}

/// The record's secrets: the access token, and an OAuth session's refresh
/// token (#255).
const _secrets = ["access_token", "refresh_token"];

/// The record the core returned from a login, which [writeSessionRecord]
/// saved, with its tokens unsealed; null when there is none.
Future<String?> readSessionRecord(String dir) async {
  final key = "$dir/session.json";
  final String? raw = web.window.localStorage.getItem(key);
  if (raw == null) return null;
  final record = jsonDecode(raw) as Map<String, Object?>;
  final Object? token = record["access_token"];
  if (token is! String) return raw;
  final _Seal? seal = await _seal();
  if (token.startsWith("e1:")) {
    if (seal == null) throw StateError("The saved session can't be unsealed");
    for (final String name in _secrets) {
      if (record[name] case final String sealed when sealed.startsWith("e1:")) {
        record[name] = (await seal.open(key, sealed).toDart).toDart;
      }
    }
    return jsonEncode(record);
  }
  // An older build saved the token in plaintext: seal it in place, unless
  // another tab changed the record meanwhile.
  if (seal != null) {
    final String sealed = await _sealToken(seal, key, raw);
    if (web.window.localStorage.getItem(key) == raw) {
      web.window.localStorage.setItem(key, sealed);
    }
  }
  return raw;
}

/// Keeps a sign-in's record, whatever is there, with its tokens sealed under the page's
/// non-extractable key. index.html reads this key before Dart starts, and
/// other tabs watch it, so the rest of the record stays as it was. Without
/// a key (no IndexedDB or WebCrypto) the tokens are not stored at all: the
/// session lasts until the tab closes.
Future<void> writeSessionRecord(String dir, String record) async {
  final key = "$dir/session.json";
  final _Seal? seal = await _seal();
  if (seal == null) return;
  web.window.localStorage.setItem(key, await _sealToken(seal, key, record));
}

/// Keeps a renewed record, unless the one saved is another sign-in's by now, or
/// the account is signed out and there is none.
Future<void> renewSessionRecord(String dir, String record) async {
  final key = "$dir/session.json";
  final _Seal? seal = await _seal();
  if (seal == null) return;
  final String sealed = await _sealToken(seal, key, record);
  // Looked at only now: sealing took a moment, and from here to the write
  // nothing is waited for.
  if (!renews(web.window.localStorage.getItem(key), record)) return;
  web.window.localStorage.setItem(key, sealed);
}

Future<String> _sealToken(_Seal seal, String key, String record) async {
  final map = jsonDecode(record) as Map<String, Object?>;
  for (final String name in _secrets) {
    if (map[name] case final String token) {
      // The record's own key is bound in, as for the caches.
      map[name] = (await seal.seal(key, token).toDart).toDart;
    }
  }
  return jsonEncode(map);
}

/// Calls [saved] with the unsealed record each time another tab saves it:
/// that tab renewed an OAuth session's tokens, and this tab's are now
/// spent. (A tab does not hear its own writes.)
void Function() onSessionRecordSaved(
  String dir,
  void Function(String record) saved,
) {
  final JSExportedDartFunction<Null Function(web.StorageEvent event)> listener =
      ((web.StorageEvent event) {
        if (event.key != "$dir/session.json" || event.newValue == null) return;
        readSessionRecord(dir).then((record) {
          if (record != null) saved(record);
        }).ignore();
      }).toJS;
  web.window.addEventListener("storage", listener);
  return () => web.window.removeEventListener("storage", listener);
}

Map<String, Object?>? _saved() {
  try {
    final String? raw = web.window.localStorage.getItem("loom/session.json");
    return raw == null ? null : jsonDecode(raw) as Map<String, Object?>;
  } on Object {
    return null;
  }
}

Future<({String user, String device})?> readSavedIdentity(String dir) async {
  if (_saved()
      case {"user_id": final String user, "device_id": final String device}
      when user.isNotEmpty && device.isNotEmpty) {
    return (user: user, device: device);
  }
  return null;
}

void Function() onPageExit(void Function() save) {
  final JSExportedDartFunction<void Function(web.Event _)> hide = ((
    web.Event _,
  ) => save()).toJS;
  final JSExportedDartFunction<Null Function(web.Event _)> visibility =
      ((web.Event _) {
        if (web.document.hidden) save();
      }).toJS;
  web.window.addEventListener("pagehide", hide);
  web.document.addEventListener("visibilitychange", visibility);
  return () {
    web.window.removeEventListener("pagehide", hide);
    web.document.removeEventListener("visibilitychange", visibility);
  };
}

/// Starts the page over, from the record saved now.
void openAgain() => web.window.location.reload();

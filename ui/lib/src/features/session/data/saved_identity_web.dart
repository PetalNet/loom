import "dart:convert";
import "dart:js_interop";

import "package:web/web.dart" as web;

Future<bool> hasSavedSession(String dir) async {
  try {
    return web.window.localStorage.getItem("$dir/session.json") != null;
  } on Object {
    return true; // Let the core handle unavailable storage.
  }
}

Map<String, Object?>? _saved() {
  try {
    final raw = web.window.localStorage.getItem("loom/session.json");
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
  final hide = ((web.Event _) => save()).toJS;
  final visibility = ((web.Event _) {
    if (web.document.hidden) save();
  }).toJS;
  web.window.addEventListener("pagehide", hide);
  web.document.addEventListener("visibilitychange", visibility);
  return () {
    web.window.removeEventListener("pagehide", hide);
    web.document.removeEventListener("visibilitychange", visibility);
  };
}

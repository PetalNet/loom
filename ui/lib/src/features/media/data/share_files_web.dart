import "dart:js_interop";
import "dart:js_interop_unsafe";

import "package:web/web.dart" as web;

/// Whether the browser can share files. Desktop Firefox has no Web Share API,
/// and some browsers share only links and text.
final bool canShareFiles = () {
  final web.Navigator navigator = web.window.navigator;
  if (!navigator.has("canShare")) return false;
  final probe = web.File(
    <JSAny>[].toJS,
    "photo.png",
    web.FilePropertyBag(type: "image/png"),
  );
  return navigator.canShare(web.ShareData(files: [probe].toJS));
}();

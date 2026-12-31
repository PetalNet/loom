import "dart:js_interop";

import "package:flutter/foundation.dart";
import "package:web/web.dart" as web;

/// Listens for the browser's `online` event so a woken or reconnected tab
/// probes `/sync` immediately instead of waiting out a dead long-poll or backoff.
VoidCallback watchNetworkChanges(
  void Function({required bool kick}) onChange,
) {
  final JSFunction listener = ((web.Event _) {
    onChange(kick: true);
  }).toJS;
  web.window.addEventListener("online", listener);
  return () => web.window.removeEventListener("online", listener);
}

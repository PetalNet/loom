import "dart:math";

import "package:web/web.dart" as web;

/// What this browser's tabs tell each other of signing out. It is in the
/// page's storage itself, which every tab reads as it is now: the settings
/// are a copy that each tab has of its own.
class SignOuts {
  const new();
  static const _key = "loom/signed-out";

  /// Names the last one, or null if there was none. It says nothing of whose
  /// it was.
  String? last() {
    try {
      return web.window.localStorage.getItem(_key);
    } on Object {
      return null;
    }
  }

  void note() {
    try {
      web.window.localStorage.setItem(
        _key,
        "${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(1 << 32)}",
      );
    } on Object {
      // Without storage there is no draft for another tab to write back.
    }
  }
}

SignOuts signOuts = const SignOuts();

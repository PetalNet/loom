import "dart:math";

import "package:clock/clock.dart";
import "package:web/web.dart" as web;

import "../../session/data/record_owner.dart";

/// What this browser's tabs tell each other of signing out. It is in the
/// page's storage itself, which every tab reads as it is now: the settings
/// are a copy that each tab has of its own.
class SignOuts {
  const new();
  static String _key(String? login) => "loom/signed-out/${login ?? ""}";

  /// Names the login that is saved now, or null if there is none. It is the
  /// name of its store, which every sign-in has one of, and which says
  /// nothing of who it is.
  String? login() {
    try {
      return switch (web.window.localStorage.getItem("loom/session.json")) {
        final String record => recordOwner(record).store,
        null => null,
      };
    } on Object {
      return null;
    }
  }

  /// Names the last sign-out of [login], or null if there was none. A tab
  /// left open on an earlier login can sign that one out after a newer one
  /// began, which goes on.
  String? last(String? login) {
    try {
      return web.window.localStorage.getItem(_key(login));
    } on Object {
      return null;
    }
  }

  void note(String? login) {
    try {
      web.window.localStorage.setItem(
        _key(login),
        "${clock.now().millisecondsSinceEpoch}-${Random().nextInt(1 << 32)}",
      );
    } on Object {
      // Without storage there is no draft for another tab to write back.
    }
  }
}

SignOuts signOuts = const SignOuts();

import "dart:async";

import "package:hooks_riverpod/hooks_riverpod.dart";

import "../../networks/registry.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";

final typingPreferenceProvider = NotifierProvider<TypingPreference, bool>(
  TypingPreference.new,
);

class TypingPreference extends Notifier<bool> {
  @override
  bool build() {
    final LoomSession? session = ref.watch(accountProvider).value;
    if (session == null) return true;
    return ref.watch(
      controlProvider(session).select((prefs) => prefs.value("typing", true)),
    );
  }

  Future<void> change({required bool enabled}) async {
    final LoomSession? session = ref.read(accountProvider).value;
    if (session != null) {
      await ref.read(controlProvider(session)).set("typing", enabled);
    }
  }
}

/// One active destination per composer. Don't queue keystrokes while offline.
/// SDK typing_notice throttles renewals. Keep a local cooldown too, so the
/// Dart/Rust bridge isn't crossed for each keystroke.
class OutgoingTyping {
  ({NetworkAdapter adapter, String room})? _active;
  Timer? _idle;
  Timer? _cooldown;

  void input(NetworkAdapter adapter, String room) {
    final ({NetworkAdapter adapter, String room}) target = (
      adapter: adapter,
      room: room,
    );
    if (_active != target) {
      stop();
      _active = target;
    }
    _idle?.cancel();
    _idle = Timer(const Duration(seconds: 4), stop);
    if (_cooldown?.isActive ?? false) return;
    _cooldown = Timer(const Duration(seconds: 2), () {});
    unawaited(_notify(adapter, room, typing: true));
  }

  void stop() {
    _idle?.cancel();
    _cooldown?.cancel();
    final ({NetworkAdapter adapter, String room})? target = _active;
    _active = null;
    if (target != null) {
      unawaited(_notify(target.adapter, target.room, typing: false));
    }
  }

  Future<void> _notify(
    NetworkAdapter adapter,
    String room, {
    required bool typing,
  }) async {
    try {
      await adapter.sendTyping(room, typing);
    } on Object {
      // Ephemeral. Neither retry nor surface a message-send failure.
    }
  }
}

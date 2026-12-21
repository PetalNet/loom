import "dart:async";

import "package:hooks_riverpod/hooks_riverpod.dart";

import "../../../shared/storage.dart";
import "../../session/domain/session.dart";

final typingPreferenceProvider = NotifierProvider<TypingPreference, bool>(
  TypingPreference.new,
);

class TypingPreference extends Notifier<bool> {
  static const _key = "privacy.sendTyping";

  @override
  bool build() => ref.watch(deviceSettingsProvider)?.getBool(_key) ?? true;

  Future<void> change({required bool enabled}) async {
    state = enabled;
    await ref.read(deviceSettingsProvider)?.setBool(_key, enabled);
  }
}

/// One active destination per composer. Don't queue keystrokes while offline.
/// SDK typing_notice throttles renewals. Keep a local cooldown too, so the
/// Dart/Rust bridge isn't crossed for each keystroke.
class OutgoingTyping {
  ({LoomSession session, String room})? _active;
  Timer? _idle;
  Timer? _cooldown;

  void input(LoomSession session, String room) {
    final target = (session: session, room: room);
    if (_active != target) {
      stop();
      _active = target;
    }
    _idle?.cancel();
    _idle = Timer(const Duration(seconds: 4), stop);
    if (_cooldown?.isActive ?? false) return;
    _cooldown = Timer(const Duration(seconds: 2), () {});
    unawaited(_notify(session, room, typing: true));
  }

  void stop() {
    _idle?.cancel();
    _cooldown?.cancel();
    final target = _active;
    _active = null;
    if (target != null) {
      unawaited(_notify(target.session, target.room, typing: false));
    }
  }

  Future<void> _notify(
    LoomSession session,
    String room, {
    required bool typing,
  }) async {
    try {
      await session.sendTyping(roomId: room, typing: typing);
    } on Object {
      // Ephemeral. Neither retry nor surface a message-send failure.
    }
  }
}

import "dart:async";
import "dart:ui";

import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../networks/chat_adapter.dart";
import "../../networks/registry.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";

part "offline.g.dart";

/// A network's connection. It is `offline` only once it has failed twice in a
/// row or for 10 s straight, until its first success: a single failed request,
/// such as one cut off by the app pausing, recovers on the next and shouldn't
/// flash "Offline". It is `failing` from the first failure, and `reconnecting`
/// while a try to get it back is under way, once that has taken half a second:
/// with no network at all a try fails at once, and would only flicker.
typedef NetworkConnection = ({bool failing, bool offline, bool reconnecting});

/// One per network for as long as the session is open, so every chat opens
/// knowing whether it is offline.
@riverpod
class Connection extends _$Connection {
  Timer? _lasting;
  Timer? _trying;

  @override
  NetworkConnection build(LoomSession session, NetworkAdapter adapter) {
    ref.retainSession(session);
    NetworkConnection now = (
      failing: false,
      offline: false,
      reconnecting: false,
    );
    var built = false;
    void set({
      required bool failing,
      required bool offline,
      bool reconnecting = false,
    }) {
      now = (failing: failing, offline: offline, reconnecting: reconnecting);
      // The current status is reported before build returns.
      if (built) state = now;
    }

    void fail() {
      set(failing: true, offline: false);
      _lasting = Timer(
        const Duration(seconds: 10),
        () => set(failing: true, offline: true, reconnecting: now.reconnecting),
      );
    }

    final VoidCallback stop = adapter.chat.listenConnection(ref, (link) {
      _trying?.cancel();
      switch (link) {
        case Link.connected:
          _lasting?.cancel();
          set(failing: false, offline: false);
        case Link.offline when now.failing:
          _lasting?.cancel();
          set(failing: true, offline: true);
        case Link.offline:
          fail();
        case Link.reconnecting:
          if (!now.failing) fail();
          _trying = Timer(
            const Duration(milliseconds: 500),
            () => set(failing: true, offline: now.offline, reconnecting: true),
          );
      }
    });
    ref.onDispose(() {
      _lasting?.cancel();
      _trying?.cancel();
      stop();
    });
    built = true;
    return now;
  }
}

import "dart:async";
import "dart:ui";

import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../networks/registry.dart";
import "../../session/domain/session.dart";

part "offline.g.dart";

/// A room's connection. It is `offline` only once sync has failed twice in a
/// row or for 10 s straight, until its first success: a single failed request,
/// such as one cut off by the app pausing, recovers on the next and shouldn't
/// flash "Offline · reconnecting". It is `failing` from the first failure.
typedef RoomConnection = ({bool failing, bool offline});

@riverpod
class Connection extends _$Connection {
  Timer? _soon;

  @override
  RoomConnection build(LoomSession session, String roomId) {
    ({bool failing, bool offline}) now = (failing: false, offline: false);
    var built = false;
    void set(RoomConnection next) {
      // The current status is reported before build returns.
      if (built) state = next;
      now = next;
    }

    final VoidCallback stop = ref
        .watch(networkRegistryProvider(session))
        .forRoom(roomId)
        .chat
        .listenConnection(ref, (connected) {
          if (connected) {
            _soon?.cancel();
            _soon = null;
            set((failing: false, offline: false));
          } else if (now.failing) {
            _soon?.cancel();
            set((failing: true, offline: true));
          } else {
            set((failing: true, offline: false));
            _soon = Timer(
              const Duration(seconds: 10),
              () => set((failing: true, offline: true)),
            );
          }
        });
    ref.onDispose(() {
      _soon?.cancel();
      stop();
    });
    built = true;
    return now;
  }
}

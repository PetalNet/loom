import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/widgets.dart"
    show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../openbubbles/application/network.dart";
import "../session/application/sync.dart";
import "../session/domain/session.dart";

part "down_networks.g.dart";

/// The networks that are down while Loom itself is connected, or null while
/// that is not known. A bridge says so in this account's own bridge state, and
/// iMessage on this phone by its connection.
///
/// One that only lost its connection gets [grace] to find it again. One that
/// has to be signed in to again does not come back by itself.
@riverpod
class DownNetworks extends _$DownNetworks {
  static const every = Duration(seconds: 30);
  static const grace = Duration(minutes: 3);

  /// How often while something is down: someone who just signed in again waits
  /// for it to come loose.
  static const soon = Duration(seconds: 3);

  /// How many times in a row each was away.
  final _missed = <Network, int>{};
  bool _asking = false;

  @override
  IList<Network>? build(LoomSession session) {
    Timer? timer;
    Timer? again;
    void pause() {
      timer?.cancel();
      again?.cancel();
      timer = again = null;
    }

    void retry(IList<Network>? down) {
      if (timer == null || down == null || down.isEmpty) {
        again?.cancel();
        again = null;
      } else {
        again ??= Timer.periodic(soon, (_) => unawaited(_look(counts: false)));
      }
    }

    void resume() {
      timer ??= Timer.periodic(every, (_) => unawaited(_look()));
      retry(stateOrNull);
    }

    final lifecycle = AppLifecycleListener(
      onHide: pause,
      onResume: () {
        resume();
        unawaited(_look(counts: false));
      },
    );
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.hidden &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused) {
      resume();
    }
    ref
      ..onDispose(pause)
      ..onDispose(lifecycle.dispose)
      ..onDispose(listenSelf((_, next) => retry(next)))
      ..listen(syncStatusProvider(session), (_, status) {
        if (status.value == "synced" && stateOrNull == null) unawaited(_look());
      }, fireImmediately: true);
    return stateOrNull;
  }

  /// Only a look that [counts] adds to how long a network was away.
  Future<void> _look({bool counts = true}) async {
    // Without a connection of its own Loom hears nothing of the others.
    if (_asking ||
        ref.read(syncStatusProvider(session)).value != "synced" ||
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) !=
            AppLifecycleState.resumed) {
      return;
    }
    _asking = true;
    try {
      final List<BridgeDown> bridges = await session.bridgeBots.bridgesDown();
      if (!ref.mounted) return;
      final lost = <Network>{};
      final away = <Network>{};
      for (final b in bridges) {
        (b.signedOut ? lost : away).add(networkOf(b.network));
      }
      if (ref.read(localIMessageProvider)) {
        final OpenBubblesNetwork apple = ref.read(openBubblesProvider);
        if (apple.needsAttention) {
          lost.add(Network.imessage);
        } else if (apple.renewing ||
            apple.stage == "registered" && !apple.connected) {
          away.add(Network.imessage);
        }
      }
      _missed.removeWhere((n, _) => !away.contains(n));
      for (final n in away) {
        _missed.update(n, (t) => counts ? t + 1 : t, ifAbsent: () => 0);
      }
      final IList<Network> found = [
        for (final n in Network.values)
          if (lost.contains(n) ||
              (_missed[n] ?? -1) * every.inSeconds >= grace.inSeconds)
            n,
      ].lock;
      if (found != state) state = found;
    } on Object {
      // Not asked: what was known stays.
    } finally {
      _asking = false;
    }
  }
}

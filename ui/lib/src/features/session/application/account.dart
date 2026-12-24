import "dart:async";

import "package:hooks_riverpod/misc.dart" show KeepAliveLink;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../shared/debug.dart";
import "../../../shared/provider_utils.dart";
import "../../push/application/push.dart";
import "../data/live_session.dart";
import "../domain/session.dart";

part "account.g.dart";

@Riverpod(keepAlive: true, retry: noRetry)
class Account extends _$Account {
  final _leases = <void Function()>{};
  @override
  Future<LoomSession?> build() async {
    final LiveSession? s;
    try {
      s = await LiveSession.restoreForUi();
    } on Object catch (e) {
      trace("restore failed: $e");
      rethrow;
    }
    if (s != null) {
      unawaited(
        s.ready.then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            if (ref.mounted && identical(state.value, s)) {
              state = AsyncError(error, stack);
            }
          },
        ),
      );
      unawaited(startPush().catchError((Object _) => false));
    }
    return s;
  }

  void signedOut(LoomSession session) {
    if (!identical(state.value, session)) return;
    for (final void Function() close in _leases.toList()) {
      close();
    }
    _leases.clear();
    state = const AsyncData(null);
  }

  void replace(LoomSession next) {
    if (next.receivesPushes) {
      unawaited(startPush().catchError((Object _) => false));
    }
    if (identical(next, state.value)) return;
    for (final void Function() close in _leases.toList()) {
      close();
    }
    _leases.clear();
    state = AsyncData(next);
  }
}

/// The signed-in account's session, for every screen shown while one is open.
///
/// Signing out empties the account a moment before its last screens fade out,
/// so until then this keeps the session they were showing.
@riverpod
class CurrentSession extends _$CurrentSession {
  @override
  LoomSession build() =>
      ref.watch(accountProvider).value ??
      stateOrNull ??
      (throw StateError("No account is signed in"));
}

/// Whether the app runs the offline preview: the fixture account with every
/// network to explore. Only `previewOverrides` sets it; screens read it to
/// label the preview, never to ask what kind of session they hold.
@Riverpod(keepAlive: true)
bool offlinePreview(Ref ref) => false;

extension RetainSession on Ref {
  // Keep the cache and its native subscription warm across navigation.
  // Release them when this account is
  // replaced.
  void retainSession(LoomSession session) {
    if (!identical(read(accountProvider).value, session)) return;
    final Set<void Function()> leases = read(accountProvider.notifier)._leases;
    final void Function() close = keepAlive().close;
    leases.add(close);
    onDispose(() => leases.remove(close));
  }

  /// Like [retainSession], but also lets go [grace] after the last listener
  /// leaves: for per-chat streams the core cancels, which would otherwise stay
  /// subscribed for every chat opened until the account is replaced.
  void retainSessionFor(LoomSession session, Duration grace) {
    if (!identical(read(accountProvider).value, session)) return;
    final Set<void Function()> leases = read(accountProvider.notifier)._leases;
    final KeepAliveLink link = keepAlive();
    Timer? timer;
    leases.add(link.close);
    onCancel(() => timer = Timer(grace, link.close));
    onResume(() => timer?.cancel());
    onDispose(() {
      timer?.cancel();
      leases.remove(link.close);
    });
  }
}

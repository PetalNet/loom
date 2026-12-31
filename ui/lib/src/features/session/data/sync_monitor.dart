import "dart:async";

import "package:clock/clock.dart";
import "package:flutter/widgets.dart";

import "../domain/session.dart";
import "network_watch.dart"
    if (dart.library.js_interop) "network_watch_web.dart";

/// How long the app must be backgrounded before resuming kicks `/sync` to
/// recover from a wedged mobile socket or Doze sleep.
const resumeKickThreshold = Duration(seconds: 15);

/// The Rust account owns /sync and network retries. This monitor owns the UI
/// subscription (which can disappear independently on engine restart, bridge
/// error or stale stream) and notifies Rust on OS network changes and resumes
/// after long background periods so idle long-polls on dead sockets break fast.
Stream<String> monitorSync({
  required Stream<String> Function() subscribe,
  required Future<void> Function() refresh,
  Future<void> Function()? kickSync,
  VoidCallback Function(void Function({required bool kick}) onChange)
      watchNetwork =
      watchNetworkChanges,
}) {
  StreamSubscription<String>? stream;
  Timer? retry;
  Timer? heartbeat;
  AppLifecycleListener? lifecycle;
  VoidCallback? stopNetworkWatch;
  DateTime? backgroundedAt;
  String? lastStatus;
  var closed = false;
  var refreshing = false;
  var generation = 0;
  var delay = 1;
  late final StreamController<String> output;

  Future<void> refreshOnce() async {
    if (closed || refreshing) return;
    refreshing = true;
    try {
      await refresh();
    } on Object {
      // The sync stream remains authoritative for network health.
    } finally {
      refreshing = false;
    }
  }

  Future<void> kickOnce() async {
    if (closed || kickSync == null) return;
    if (lastStatus case final status? when syncEnded(status)) return;
    try {
      await kickSync();
    } on Object {
      // The sync stream remains authoritative for network health.
    }
  }

  late final VoidCallback connect;
  void lost(int attempt) {
    if (closed || generation != attempt) return;
    generation++;
    heartbeat?.cancel();
    final old = stream;
    stream = null;
    unawaited(old?.cancel().catchError((Object _) {}));
    output.add("error: lost the sync status");
    retry = Timer(Duration(seconds: delay), connect);
    delay = (delay * 2).clamp(1, 30);
  }

  connect = () {
    if (closed || stream != null) return;
    retry?.cancel();
    final int attempt = ++generation;
    void observe(String status) {
      if (closed || attempt != generation) return;
      lastStatus = status;
      if (status == "synced") delay = 1;
      output.add(status);
      heartbeat?.cancel();
      // Sync ended on purpose and says nothing more: silence is not a lost
      // connection, and reconnecting would only hide why it stopped.
      if (syncEnded(status)) return;
      // Allow the native 90s request deadline and a full 30s backoff.
      heartbeat = Timer(const Duration(seconds: 130), () => lost(attempt));
    }

    try {
      stream = subscribe().listen(
        observe,
        onError: (Object _) => lost(attempt),
        onDone: () => lost(attempt),
      );
      heartbeat = Timer(const Duration(seconds: 130), () => lost(attempt));
    } on Object {
      lost(attempt);
    }
  };

  void markBackgrounded() {
    backgroundedAt ??= clock.now();
  }

  output = StreamController<String>(
    onListen: () {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.hidden ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) {
        backgroundedAt = clock.now();
      }
      lifecycle = AppLifecycleListener(
        onHide: markBackgrounded,
        onPause: markBackgrounded,
        onResume: () {
          final awaySince = backgroundedAt;
          backgroundedAt = null;
          final bool longAway =
              awaySince != null &&
              clock.now().difference(awaySince) > resumeKickThreshold;
          connect();
          if (longAway) unawaited(kickOnce());
          unawaited(refreshOnce());
        },
      );
      stopNetworkWatch = watchNetwork(({required kick}) {
        if (closed) return;
        if (lastStatus case final status? when syncEnded(status)) return;
        connect();
        if (kick) unawaited(kickOnce());
      });
      connect();
    },
    onCancel: () async {
      closed = true;
      lifecycle?.dispose();
      stopNetworkWatch?.call();
      retry?.cancel();
      heartbeat?.cancel();
      await stream?.cancel();
    },
  );
  return output.stream;
}

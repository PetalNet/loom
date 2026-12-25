import "dart:async";

import "package:flutter/widgets.dart";

import "../domain/session.dart";

/// The Rust account owns /sync and network retries. This monitor owns only
/// the UI subscription, which can disappear independently (engine restart,
/// bridge error or stale stream). It never polls, sends or replays messages.
Stream<String> monitorSync({
  required Stream<String> Function() subscribe,
  required Future<void> Function() refresh,
}) {
  StreamSubscription<String>? stream;
  Timer? retry;
  Timer? heartbeat;
  AppLifecycleListener? lifecycle;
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

  output = StreamController<String>(
    onListen: () {
      lifecycle = AppLifecycleListener(
        onResume: () {
          connect();
          unawaited(refreshOnce());
        },
      );
      connect();
    },
    onCancel: () async {
      closed = true;
      lifecycle?.dispose();
      retry?.cancel();
      heartbeat?.cancel();
      await stream?.cancel();
    },
  );
  return output.stream;
}

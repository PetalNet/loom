import "dart:async";

/// One open subscription to an incremental edit stream from the core.
typedef EditSubscription<E> = ({
  Stream<E> stream,
  Future<void> Function() cancel,
});

/// Whether [error] means the core itself is gone and retrying the same
/// subscription cannot recover until a new session or reload starts.
bool _isFatalStreamError(Object error) {
  final message = error.toString();
  return message.contains("CoreWorkerCrashed") ||
      message.contains("Saved account changed during restore");
}

/// Subscribes to an incremental edit stream from the core, applies each edit
/// to a local list, and recovers from unexpected stream termination (`onDone`)
/// or transient errors with bounded exponential backoff.
///
/// Core room and timeline streams are open-ended: they are only meant to stop
/// when the consumer cancels. If the underlying stream terminates early or
/// errors transiently, this cancels the old handle, waits with bounded
/// backoff, resets the local list buffer so the next subscription's fresh
/// snapshot applies cleanly, and resubscribes.
///
/// Fatal errors (such as a crashed web core worker) or more than
/// [maxConsecutiveErrors] consecutive errors are forwarded to the consumer so
/// higher-level providers can enter an error state and retry when sync
/// reconnects.
Stream<List<T>> resilientEditedStream<T, E>({
  required Future<EditSubscription<E>> Function() subscribe,
  required List<T> Function(List<T> current, E edit) apply,
  int maxConsecutiveErrors = 3,
}) {
  StreamSubscription<E>? current;
  Future<void> Function()? cancelCore;
  Timer? retry;
  var closed = false;
  var generation = 0;
  var delaySeconds = 1;
  var consecutiveErrors = 0;
  late final StreamController<List<T>> output;

  Future<void> releaseCurrent({bool alreadyDone = false}) async {
    final sub = current;
    final cancel = cancelCore;
    current = null;
    cancelCore = null;
    if (cancel != null) {
      await cancel().catchError((Object _) {});
    }
    if (!alreadyDone && sub != null) {
      await sub.cancel().catchError((Object _) {});
    }
  }

  late final void Function() connect;

  void scheduleReconnect(int attempt, {bool alreadyDone = false}) {
    if (closed || attempt != generation) return;
    generation++;
    unawaited(releaseCurrent(alreadyDone: alreadyDone));
    final wait = Duration(seconds: delaySeconds);
    delaySeconds = (delaySeconds * 2).clamp(1, 30);
    retry?.cancel();
    retry = Timer(wait, connect);
  }

  void fail(int attempt, Object error, StackTrace stack) {
    if (closed || attempt != generation) return;
    generation++;
    retry?.cancel();
    unawaited(releaseCurrent());
    if (!output.isClosed) {
      output.addError(error, stack);
      unawaited(output.close());
    }
  }

  void handleError(int attempt, Object error, StackTrace stack) {
    if (closed || attempt != generation) return;
    if (_isFatalStreamError(error) ||
        ++consecutiveErrors > maxConsecutiveErrors) {
      fail(attempt, error, stack);
      return;
    }
    scheduleReconnect(attempt);
  }

  connect = () {
    if (closed) return;
    retry?.cancel();
    final int attempt = ++generation;
    unawaited(() async {
      final EditSubscription<E> opened;
      try {
        opened = await subscribe();
      } on Object catch (error, stack) {
        handleError(attempt, error, stack);
        return;
      }
      if (closed || attempt != generation) {
        await opened.cancel().catchError((Object _) {});
        return;
      }
      cancelCore = opened.cancel;
      // Reset the local list for every fresh subscription so its initial
      // snapshot replaces prior state cleanly rather than applying onto
      // stale indices.
      var items = <T>[];
      current = opened.stream.listen(
        (edit) {
          if (closed || attempt != generation) return;
          try {
            items = apply(items, edit);
          } on FormatException catch (error, stack) {
            handleError(attempt, error, stack);
            return;
          }
          delaySeconds = 1;
          consecutiveErrors = 0;
          output.add(items);
        },
        onError: (Object error, StackTrace stack) =>
            handleError(attempt, error, stack),
        onDone: () => scheduleReconnect(attempt, alreadyDone: true),
        cancelOnError: true,
      );
    }());
  };

  output = StreamController<List<T>>(
    onListen: connect,
    onCancel: () async {
      closed = true;
      generation++;
      retry?.cancel();
      final cancel = cancelCore;
      cancelCore = null;
      if (cancel != null) {
        await cancel().catchError((Object _) {});
      }
      await current?.cancel().catchError((Object _) {});
      current = null;
    },
  );
  return output.stream;
}
